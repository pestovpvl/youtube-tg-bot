require 'uri'

module SourceUrlSanitizer
  module_function

  def sanitize(url)
    return url if url.nil? || url.empty?

    uri = URI.parse(url)
    return url unless uri.is_a?(URI::HTTP)

    uri.fragment = nil
    uri.query = sanitized_query(uri)
    uri.to_s
  rescue URI::InvalidURIError, ArgumentError
    url
  end

  def sanitized_query(uri)
    params = URI.decode_www_form(uri.query.to_s)
    allowed =
      case uri.host&.downcase
      when 'youtube.com', 'www.youtube.com', 'm.youtube.com'
        %w[v list]
      when 'youtu.be'
        %w[list]
      else
        []
      end

    filtered = params.select { |key, _value| allowed.include?(key) }
    return nil if filtered.empty?

    URI.encode_www_form(filtered)
  end
end
