# frozen_string_literal: true

# Run from the directory of a host, with its bundle:
#
#   cd raiha && bundle exec ruby ../test/run.rb
#
# The tests of the middleware run with either bundle; those of the servers
# start the server.rb of that host.

require "minitest/autorun"
require "rack/mock_request"
require "tmpdir"
require_relative "../shared/app"

module QuicDemo
  # A connection's handle as the implementations give it in the Rack env.
  class FakeConnection
    attr_reader :key, :flushes
    attr_accessor :qlog_path, :info

    def initialize(qlog_path: nil, info: {alpn: "h3", quic_version: 1, cipher_suite: "TLS_AES_128_GCM_SHA256", remote_address: "203.0.113.5:54321"})
      @key = SecureRandom.hex(16)
      @qlog_path = qlog_path
      @info = info
      @flushes = 0
    end

    def flush_qlog
      @flushes += 1
      nil
    end
  end

  module TestHelpers
    NAVIGATION = {"HTTP_SEC_FETCH_MODE" => "navigate", "HTTP_SEC_FETCH_DEST" => "document", "HTTP_SEC_FETCH_SITE" => "none"}.freeze

    def env_for(path, connection:, token: nil, navigation: false, env_key: "raiha.connection", method: "GET")
      env = {env_key => connection, :method => method}
      env["HTTP_COOKIE"] = "#{QlogAccess::COOKIE}=#{token}" if token
      env.merge!(NAVIGATION) if navigation
      Rack::MockRequest.env_for("https://example.test#{path}", env)
    end

    # The token a response sets, nil when it sets none.
    def set_token(headers)
      headers["set-cookie"]&.then { it[/\A#{QlogAccess::COOKIE}=([^;]+);/o, 1] }
    end

    def body_of(body)
      out = +""
      body.each { out << it }
      out
    ensure
      body.close if body.respond_to?(:close)
    end

    # A qlog file in `dir` of records, the last one cut short unless
    # `complete`.
    def write_qlog(dir, name, records: 2, complete: true)
      path = File.join(dir, name)
      File.write(path, Array.new(records) { |i| "\x1e{\"n\":#{i}}\n" }.join + (complete ? "" : "\x1e{\"cut"))
      path
    end
  end
end
