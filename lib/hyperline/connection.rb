# frozen_string_literal: true

require 'faraday'
require 'faraday/retry'
require 'time'

module Hyperline
  # @api private
  module Connection
    # Hyperline counts its limits over 10 seconds; the rest is room for jitter and clock drift.
    # When the API asks for a longer wait, the error is raised instead.
    MAX_RETRY_WAIT = 15

    def self.build(config)
      Faraday.new(url: config.base_url) do |f|
        f.request :json
        # Both stay outside the retry. An error raised any earlier, by the status or by a body that
        # isn't JSON, skips it and nothing is retried.
        f.response :json, content_type: /\bjson$/
        f.response :raise_error
        f.request :retry, retry_options(config)

        f.headers['Authorization'] = "Bearer #{config.api_key}"
        f.headers['User-Agent']    = "hyperline-ruby/#{Hyperline::VERSION}"
        f.headers['Accept']        = 'application/json'

        f.options.timeout      = config.timeout
        f.options.open_timeout = config.open_timeout

        f.adapter Faraday.default_adapter
      end
    end

    def self.retry_options(config)
      {
        max: config.max_retries,
        interval: 0.5,
        max_interval: MAX_RETRY_WAIT,
        interval_randomness: 0.5,
        backoff_factor: 2,
        retry_statuses: [429, 500, 502, 503, 504],
        methods: %i[get head options],
        rate_limit_reset_header: 'x-ratelimit-reset',
        header_parser_block: method(:seconds_to_wait)
      }
    end
    private_class_method :retry_options

    # Retry-After is in seconds or an HTTP date, and x-ratelimit-reset is an ISO 8601 time. The jitter
    # keeps callers that wait for the same reset from all coming back at once.
    def self.seconds_to_wait(header)
      return if header.nil?

      seconds = Float(header, exception: false) || (Time.parse(header) - Time.now)
      seconds + rand
    rescue ArgumentError
      nil
    end
    private_class_method :seconds_to_wait
  end
end
