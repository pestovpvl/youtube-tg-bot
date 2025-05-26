require './bot'
# Disable host header checks so proxied Telegram webhook requests are accepted
Sinatra::Application.set :protection, except: :host_authorization
run Sinatra::Application