require "rails"
require "action_controller/railtie"
require "active_record"
require "rack/mock"
require "tmpdir"

class Demo < Rails::Application
  config.load_defaults 8.1
  config.eager_load = false
  config.logger = Logger.new(IO::NULL)
  config.secret_key_base = SecureRandom.hex(64)
  config.root = Dir.mktmpdir
end

root = Demo.config.root
at_exit { FileUtils.remove_entry(root) }
Demo.initialize!
ActiveRecord::Marshalling.format_version = 7.1
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:accounts) { |t| t.string :name; t.string :session_token }
  create_table(:items) { |t| t.integer :account_id; t.text :body }
end

class Account < ActiveRecord::Base
  has_many :items
end
class Item < ActiveRecord::Base; end

Account.create!(name: "Alpha")
Item.create!(account_id: 1, body: "x" * 6000)

def round_trip(value, format)
  result = nil
  endpoint = lambda do |env|
    session = ActionDispatch::Request.new(env).session
    if env["PATH_INFO"] == "/write"
      session[:current_account] = value
    else
      result = session[:current_account]
    end
    [200, {}, ["ok"]]
  end

  store = ActionDispatch::Session::CookieStore.new(endpoint, key: "_billing_session")
  app = ActionDispatch::Cookies.new(store)
  env = Demo.env_config.merge("action_dispatch.cookies_serializer" => format)
  _, headers, = app.call(Rack::MockRequest.env_for("/write").merge(env))
  pair = headers.fetch("set-cookie").split(";").first
  name, encoded = pair.split("=", 2)
  size = name.bytesize + Rack::Utils.unescape(encoded).bytesize
  request = Rack::MockRequest.env_for("/read").merge(env)
  app.call(request.merge("HTTP_COOKIE" => pair))
  [size, result]
rescue ActionDispatch::Cookies::CookieOverflow => error
  [error.message, nil]
end

[:json, :hybrid, :marshal].each do |format|
  account = Account.first
  account.name = "Bravo"
  _, copy = round_trip(account, format)
  p [format, copy.class, copy["name"], Account.first.name]
  p copy.changes if copy.is_a?(Account)

  account = Account.first
  p round_trip(account, format).first
  account.items.load
  p round_trip(account, format).first
  p round_trip(account.as_json(include: :items), format).first
end
