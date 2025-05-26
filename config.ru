require './bot'
# Disable only the HostAuthorization check from Rack::Protection
Sinatra::Application.set :protection, except: :host_authorization
run Sinatra::Application