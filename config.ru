require './bot'
# Disable all Rack::Protection middleware (HostAuthorization, etc.) since Apache secures it
Sinatra::Application.disable :protection
run Sinatra::Application