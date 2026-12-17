require "rails"
require "action_controller/railtie"
require "active_record"
require "rack/mock"
require "tmpdir"

class Demo < Rails::Application
  config.load_defaults 8.1
  config.eager_load = false
  config.root = Dir.mktmpdir
  config.logger = Logger.new(IO::NULL)
  config.secret_key_base = SecureRandom.hex(64)
  config.hosts.clear
  config.session_store :cookie_store, key: "_billing_session"
end
root = Demo.config.root
at_exit { FileUtils.remove_entry(root) }
Demo.initialize!
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:accounts) { |t| t.string :name; t.string :session_token }
  create_table(:items) { |t| t.integer :account_id; t.text :body }
end
class Account < ActiveRecord::Base
  has_many :items
end
class Item < ActiveRecord::Base
end
Account.create!(name: "Alpha")
Item.create!(account_id: 1, body: "x"*6000)
puts "Rails #{Rails.version} default=#{Demo.config.action_dispatch.cookies_serializer}"
def round_trip(value, serializer)
  finished = false
  read = nil
  endpoint = lambda do |env|
    session = ActionDispatch::Request.new(env).session
    if env["PATH_INFO"] == "/write"
      session[:current_account] = value
      finished = true
    else
      read = session[:current_account]
    end
    [200, {}, ["ok"]]
  end
  app = ActionDispatch::Cookies.new(ActionDispatch::Session::CookieStore.new(endpoint, key: "_billing_session"))
  env = Demo.env_config.merge("action_dispatch.cookies_serializer" => serializer)
  _, headers, = app.call(Rack::MockRequest.env_for("/write").merge(env))
  pair = headers.fetch("set-cookie").split(";").first
  name, encoded = pair.split("=",2)
  size = name.bytesize + Rack::Utils.unescape(encoded).bytesize
  app.call(Rack::MockRequest.env_for("/read").merge(env).merge("HTTP_COOKIE" => pair))
  [size, read]
rescue ActionDispatch::Cookies::CookieOverflow => error
  raise unless finished
  [error.message, nil]
end
ActiveRecord::Marshalling.format_version = 7.1
[:json, :hybrid, :marshal].each do |format|
  account = Account.first
  plain_size = round_trip(account,format).first
  %w[plain loaded explicit].each do |label|
    account.items.load if label == "loaded"
    value = label == "explicit" ? account.as_json(include: :items) : account
    size, read = round_trip(value, format)
    if label == "explicit" || (label == "loaded" && format == :marshal)
      raise unless size.to_s.include?("overflowed")
    elsif format == :marshal
      raise unless read.is_a?(Account)
    else
      raise unless read == Account.first.attributes
      raise unless size == plain_size
    end
    puts "#{format} #{label} #{size} #{read.class}"
  end
  dirty = Account.first
  dirty.name = "Bravo"
  size, read = round_trip(dirty, format)
  if format == :marshal
    raise unless read.name == "Bravo" && read.changes.empty?
  else
    raise unless read == dirty.attributes
  end
  puts "#{format} dirty #{size} #{read.is_a?(Hash) ? read.inspect : [read.name,read.changes].inspect}"
end

# Check the actual Rails guard with synthetic post-encryption values.
request = ActionDispatch::Request.new(Rack::MockRequest.env_for("/").merge(Demo.env_config))
jar = request.cookie_jar.encrypted
key = "_billing_session"
[4096,4097].each do |total|
  begin
    jar.send(:check_for_overflow!, key, {value: "a" * (total-key.bytesize)})
    raise unless total == 4096
    puts "#{total} accepted"
  rescue ActionDispatch::Cookies::CookieOverflow
    raise unless total == 4097
    puts "#{total} rejected"
  end
end

session = {}
match = Account.find_by(session_token: session[:user_token])
raise unless match&.id == 1
puts "absent token matched nullable account id=#{match.id}"
def lookup(token)
  return if token.blank?
  Account.find_by(session_token: token)
end
raise if lookup(nil) || lookup("")
token = SecureRandom.urlsafe_base64
Account.first.update!(session_token: token)
raise unless lookup(token)&.id == 1
Account.first.update!(session_token: SecureRandom.urlsafe_base64)
raise if lookup(token)
puts "guarded lookup and token rotation passed"
