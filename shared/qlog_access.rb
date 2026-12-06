# frozen_string_literal: true

require "securerandom"
require_relative "view"

module QuicDemo
  # Ties the connections of a browser to a token in a cookie, and gives a
  # browser the qlog of its own connections at /qlog.
  #
  # A page without the cookie gets a new token, to which the connection it
  # came on is tied; a request with the token ties its connection to it,
  # unless the connection already has one. A connection is tied to one
  # token at most, so no one can tie another's connection to their token:
  # they cannot send a request on it. The table of tokens is in the memory
  # of the process only.
  #
  # The connection is the handle of the implementation in the Rack env,
  # env["raiha.connection"] or env["http3.connection"]: `key`,
  # `flush_qlog`, `qlog_path` and `info`.
  class QlogAccess
    COOKIE = "__Host-demo_qlog"
    TOKEN_FORMAT = /\A[A-Za-z0-9_-]{22}\z/
    CONNECTION_KEYS = %w[raiha.connection http3.connection].freeze
    # As many as raiha keeps qlog files.
    MAX_TOKENS = 4096
    # A connection whose qlog was written this recently is shown active.
    ACTIVE_WITHIN = 30
    CHUNK_SIZE = 64 * 1024
    QLOG_PATH = %r{\A/qlog(?:/([1-9][0-9]{0,8}))?\z}

    FORBIDDEN_BODY = <<~TEXT
      Open /qlog from the link on the top page.

      With curl, pass the token of your cookie and the headers a browser sends:

      curl --http3-only -OJ -H 'Cookie: #{COOKIE}=<token>' -H 'Sec-Fetch-Mode: navigate' -H 'Sec-Fetch-Dest: document' -H 'Sec-Fetch-Site: none' https://%<host>s/qlog
    TEXT

    # A connection tied to a token: `number` counts from 1 in the order
    # they were tied, and stays when an earlier one is gone. `path` is the
    # last qlog_path the connection gave, as a handle may stop giving it
    # once the connection has closed.
    class BoundConnection
      attr_reader :number, :connection, :bound_at
      attr_accessor :path

      def initialize(number:, connection:, bound_at:, path:)
        @number = number
        @connection = connection
        @bound_at = bound_at
        @path = path
      end

      # The qlog file as the handle names it now, or as it did last.
      def current_path = connection.qlog_path || path
    end

    # What the list of /qlog shows of a connection.
    Entry = Data.define(:number, :filename, :bound_at, :active, :size)

    # The tokens and the connections tied to each, safe across the threads
    # of http3-ruby's workers. Nothing in it waits on I/O but a stat of a
    # qlog file, so the fibers of raiha do not wait on its lock for long.
    class Table
      def initialize(max_tokens: MAX_TOKENS, clock: -> { Time.now.utc })
        @max_tokens = max_tokens
        @clock = clock
        @lock = Thread::Mutex.new
        # Token => Array of BoundConnection, oldest first. A token is moved
        # to the end when a connection is tied to it, so the first is the
        # one tied to least recently.
        @tokens = {}
        # Token => the number of its next BoundConnection.
        @next_numbers = {}
        # Connection key => [token, BoundConnection].
        @connections = {}
      end

      # Ties `connection` to a token, given `cookie`, the token the
      # request came with (nil without one). Returns the token to set in the
      # cookie, nil when the request's is to stay.
      def resolve(cookie, connection)
        @lock.synchronize do
          known = cookie && live(cookie)
          token, bound = @connections[connection.key]
          if bound
            bound.path = bound.current_path
            known ? nil : token
          elsif known
            bind(cookie, connection)
            nil
          else
            token = issue
            bind(token, connection)
            token
          end
        end
      end

      # The connections tied to `token` whose qlog files are there, oldest
      # first; nil when there are none. A token none of whose files are
      # left is forgotten; a connection that has named no file yet stays,
      # but is not among them.
      def bounds(token)
        @lock.synchronize do
          next nil unless live(token)
          bounds = @tokens.fetch(token).select(&:path)
          bounds unless bounds.empty?
        end
      end

      def size = @lock.synchronize { @tokens.size }

      # Whether `token` is in the table, its bounds whose files are gone
      # taken out; a token with none left is forgotten. Under the lock.
      private def live(token)
        bounds = @tokens[token] or return false
        bounds.reject! do |bound|
          path = bound.path = bound.current_path
          gone = path && !File.file?(path)
          @connections.delete(bound.connection.key) if gone
          gone
        end
        return true unless bounds.empty?
        forget(token)
        false
      end

      private def issue
        forget(@tokens.each_key.first) while @tokens.size >= @max_tokens
        token = SecureRandom.urlsafe_base64(16)
        @tokens[token] = []
        @next_numbers[token] = 1
        token
      end

      private def bind(token, connection)
        number = @next_numbers.fetch(token)
        @next_numbers[token] = number + 1
        bound = BoundConnection.new(number:, connection:, bound_at: @clock.call, path: connection.qlog_path)
        bounds = @tokens.delete(token)
        @tokens[token] = bounds << bound
        @connections[connection.key] = [token, bound]
      end

      private def forget(token)
        @tokens.delete(token)&.each { |bound| @connections.delete(bound.connection.key) }
        @next_numbers.delete(token)
      end
    end

    # The body of a qlog: the file up to the end of its last record when it
    # was opened, as a record being written may be cut short there.
    class FileBody
      def initialize(io, length)
        @io = io
        @length = length
      end

      def each
        left = @length
        while left.positive? && (chunk = @io.read([CHUNK_SIZE, left].min))
          left -= chunk.bytesize
          yield chunk
        end
      end

      def close = @io.close

      # The length of the file up to and including its last "\n".
      def self.complete_length(io)
        size = io.size
        position = size
        while position.positive?
          start = [position - CHUNK_SIZE, 0].max
          io.seek(start)
          newline = io.read(position - start).rindex("\n")
          return start + newline + 1 if newline
          position = start
        end
        0
      ensure
        io.rewind
      end
    end

    attr_reader :table

    def initialize(app, host:, table: Table.new)
      @app = app
      @host = host
      @table = table
    end

    def call(env)
      connection = CONNECTION_KEYS.filter_map { env[it] }.first
      return @app.call(env) unless connection

      cookie = cookie_token(env)
      set = @table.resolve(cookie, connection)
      status, headers, body = (match = QLOG_PATH.match(env["PATH_INFO"])) ? qlog(env, cookie, match[1]) : @app.call(env)
      headers["set-cookie"] = "#{COOKIE}=#{set}; Path=/; Secure; HttpOnly; SameSite=Strict" if set
      [status, headers, body]
    end

    private def cookie_token(env)
      cookies = env["HTTP_COOKIE"] or return nil
      token = cookies.split(/;\s*/).filter_map { |pair| pair.split("=", 2) in [COOKIE, value] and value }.first
      token if token&.match?(TOKEN_FORMAT)
    end

    # /qlog and /qlog/<number>: only to a navigation of the browser itself,
    # not to a script of this origin fetching it.
    private def qlog(env, token, number)
      return method_not_allowed unless %w[GET HEAD].include?(env["REQUEST_METHOD"])
      return forbidden unless navigation?(env)

      bounds = token && @table.bounds(token)
      return not_found unless bounds
      return list(bounds) if number.nil? && bounds.size > 1

      bound = number ? bounds.find { it.number == Integer(number) } : bounds.first
      return not_found unless bound
      download(bound, bounds)
    end

    private def navigation?(env)
      env["HTTP_SEC_FETCH_MODE"] == "navigate" && env["HTTP_SEC_FETCH_DEST"] == "document" &&
        %w[same-origin none].include?(env["HTTP_SEC_FETCH_SITE"])
    end

    private def list(bounds)
      entries = bounds.reverse.filter_map do |bound|
        stat = File.stat(bound.current_path || next)
        Entry.new(number: bound.number, filename: filename(bound, bounds), bound_at: bound.bound_at,
          active: Time.now - stat.mtime <= ACTIVE_WITHIN, size: stat.size)
      rescue Errno::ENOENT
        nil
      end
      return not_found if entries.empty?
      View.response(200, :qlog_list, title: "qlog of your connections", host: @host, entries:)
    end

    private def download(bound, bounds)
      bound.connection.flush_qlog
      path = bound.current_path or return not_found
      io = File.open(path, File::RDONLY | File::NOFOLLOW)
      length = FileBody.complete_length(io)
      [200,
        {"content-type" => "application/qlog+json-seq", "content-length" => length.to_s, "cache-control" => "no-store",
         "content-disposition" => %(attachment; filename="#{filename(bound, bounds)}"), "content-security-policy" => View::DEMO_CSP},
        FileBody.new(io, length)]
    rescue Errno::ENOENT, Errno::ELOOP
      not_found
    end

    # <host>-<the time the connection was tied, UTC>.sqlog, with -<number>
    # when another of the token's connections was tied in the same second.
    private def filename(bound, bounds)
      time = bound.bound_at.utc.strftime("%Y%m%dT%H%M%SZ")
      same_second = bounds.any? { it != bound && it.bound_at.to_i == bound.bound_at.to_i }
      "#{@host}-#{time}#{"-#{bound.number}" if same_second}.sqlog"
    end

    private def forbidden
      [403, {"content-type" => "text/plain; charset=utf-8", "cache-control" => "no-store", "content-security-policy" => View::DEMO_CSP},
        [format(FORBIDDEN_BODY, host: @host)]]
    end

    private def not_found = View.response(404, :no_qlog, title: "No qlog")

    private def method_not_allowed
      [405, {"content-type" => "text/plain; charset=utf-8", "allow" => "GET, HEAD", "content-security-policy" => View::DEMO_CSP},
        ["Method Not Allowed\n"]]
    end
  end
end
