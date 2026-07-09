require 'uri'

module SourceUrlSanitizer
  module_function

  def sanitize(url)
    return url if url.nil? || url.empty?

    uri = URI.parse(url)
    return nil unless uri.is_a?(URI::HTTP)

    uri.fragment = nil
    uri.query = sanitized_query(uri)
    uri.to_s
  rescue URI::InvalidURIError, ArgumentError
    conservative_fallback(url)
  end

  def sanitized_query(uri)
    params = URI.decode_www_form(uri.query.to_s)
    allowed =
      case uri.host&.downcase
      when 'youtube.com', 'www.youtube.com', 'm.youtube.com'
        %w[v list]
      when 'youtu.be'
        %w[list]
      when 'vk.com', 'www.vk.com', 'm.vk.com', 'vkvideo.ru', 'www.vkvideo.ru', 'rutube.ru', 'www.rutube.ru', 'm.rutube.ru'
        params.map(&:first).uniq
      else
        []
      end

    filtered = params.select { |key, _value| allowed.include?(key) }
    return nil if filtered.empty?

    URI.encode_www_form(filtered)
  end

  def conservative_fallback(url)
    match = url.match(/\A(https?:\/\/[^\/?#\s]+(?:\/[^?#\s]*)?)/)
    return nil unless match

    candidate = match[1]
    host = candidate[%r{\Ahttps?://([^/]+)}, 1]
    return nil unless valid_fallback_host?(host)

    candidate
  end

  def valid_fallback_host?(host)
    return false if host.nil? || host.empty?
    return false if host.include?(' ')

    host.include?('.') || host == 'localhost'
  end
end
