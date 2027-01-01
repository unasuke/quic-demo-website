# frozen_string_literal: true

require "bundler"
require "time"
require_relative "view"
require_relative "qlog_access"
require_relative "static"

module QuicDemo
  # An implementation a host runs: its name, its repository on GitHub and
  # what it is, in a few words that follow the name.
  Implementation = Data.define(:name, :url, :description) do
    def issues_url = "#{url}/issues"
  end

  # The demo on the other host, and the names of what it runs.
  OtherDemo = Data.define(:host, :implementations)

  # The documentation of a gem at `path` on this host, and where those of
  # its releases are.
  Doc = Data.define(:gem, :path, :released_url)

  # A commit of an implementation this release runs, from Gemfile.lock.
  Commit = Data.define(:gem, :revision, :url)

  # What differs between the two hosts. `root` is the directory of the
  # host in the release (raiha/ or quic-ruby/): its Gemfile.lock, docs/ and
  # docs-csp.json, with the release's RELEASE, DEPLOYED_AT and
  # interop-viewer/ one up.
  Site = Data.define(:implementations, :other_demo, :host, :root, :docs, :interop_dir) do
    def docs_dir = File.join(root, "docs")

    def docs_csp_path = File.join(root, "docs-csp.json")

    def interop_viewer_dir = File.expand_path("../interop-viewer", root)

    # quic-ruby has two gems under /docs/, and an index of them there.
    def docs_index? = docs.size > 1

    # <sha of the demo>-<run number>, which deploy.yml writes; there is
    # none out of a release.
    def release
      File.read(File.expand_path("../RELEASE", root)).strip
    rescue Errno::ENOENT
      "development"
    end

    # The commit of the demo the release is made from; nil out of a release.
    def release_url
      sha = release[/\A\h{40}(?=-\d+\z)/]
      "https://github.com/unasuke/quic-demo-website/commit/#{sha}" if sha
    end

    # When deploy/bin/activate put the release in place, which it writes;
    # nil out of a release.
    def deployed_at
      Time.iso8601(File.read(File.expand_path("../DEPLOYED_AT", root)).strip).utc
    rescue Errno::ENOENT
      nil
    end

    # The commits in Gemfile.lock of the gems in `docs`, which are what the
    # host runs. The others from git there are not in the release:
    # quic-ruby's Gemfile has raiha in the test group, as the client.
    def commits
      lockfile = File.join(root, "Gemfile.lock")
      return [] unless File.file?(lockfile)
      gems = docs.map(&:gem)
      Bundler::LockfileParser.new(File.read(lockfile)).specs.filter_map do |spec|
        next unless gems.include?(spec.name)
        source = spec.source
        next unless source.is_a?(Bundler::Source::Git)
        # As the lockfile has it: Source::Git#revision would look into the
        # checkout, which needs the bundle loaded.
        revision = source.options.fetch("revision")
        Commit.new(gem: spec.name, revision:, url: "#{source.uri.delete_suffix(".git")}/commit/#{revision}")
      end.sort_by(&:gem)
    end
  end

  # The pages of the demo itself: the top page, the index of /docs/ on
  # quic-ruby, and 404 for the rest.
  class App
    # RFC 9000 and RFC 9369.
    QUIC_VERSION_NAMES = {0x00000001 => "v1", 0x6b3343cf => "v2"}.freeze

    def initialize(site)
      @site = site
      @release = site.release
      @release_url = site.release_url
      @deployed_at = site.deployed_at
      @commits = site.commits
    end

    def call(env)
      path = env["PATH_INFO"]
      routed = path == "/" || (path == "/docs/" && @site.docs_index?)
      return View.response(404, :not_found, title: "Not Found") unless routed
      return method_not_allowed unless %w[GET HEAD].include?(env["REQUEST_METHOD"])
      path == "/" ? index(env) : docs_index
    end

    private def index(env)
      connection = QlogAccess::CONNECTION_KEYS.filter_map { env[it] }.first
      View.response(200, :index, title: @site.host, host: @site.host, implementations: @site.implementations,
        other_demo: @site.other_demo, info: info(connection), inline_script: View::INLINE_SCRIPT, curl_example: curl_example,
        docs: @site.docs, release: @release, release_url: @release_url, deployed_at: @deployed_at, commits: @commits)
    end

    private def docs_index
      View.response(200, :docs_index, title: "Documentation on #{@site.host}", host: @site.host, docs: @site.docs, commits: @commits)
    end

    # The info of the connection as the page shows it: the version in hex
    # with its name, "unknown" for what the implementation has not settled.
    private def info(connection)
      info = connection&.info || {}
      %i[alpn quic_version cipher_suite remote_address].to_h do |name|
        value = info[name]
        value = quic_version(value) if value.is_a?(Integer)
        [name, value.nil? || value == "" ? "unknown" : value]
      end
    end

    private def quic_version(number)
      name = QUIC_VERSION_NAMES[number]
      format("0x%08x", number) + (name ? " (#{name})" : "")
    end

    private def curl_example
      "curl --http3-only -OJ -H 'Cookie: #{QlogAccess::COOKIE}=<token>' -H 'Sec-Fetch-Mode: navigate' " \
        "-H 'Sec-Fetch-Dest: document' -H 'Sec-Fetch-Site: none' https://#{@site.host}/qlog"
    end

    private def method_not_allowed
      [405, {"content-type" => "text/plain; charset=utf-8", "allow" => "GET, HEAD", "content-security-policy" => View::DEMO_CSP},
        ["Method Not Allowed\n"]]
    end
  end

  # The headers of every response.
  class SecurityHeaders
    HEADERS = {"x-content-type-options" => "nosniff", "referrer-policy" => "no-referrer"}.freeze

    def initialize(app)
      @app = app
    end

    def call(env)
      status, headers, body = @app.call(env)
      [status, headers.merge(HEADERS), body]
    end
  end

  # One line a request to `out`: the time, the method, the path, the
  # status, how long the application took and the key of the connection.
  # Not the address of the peer, the query, the cookie nor the token: the
  # qlog holding the address is gone in 10 minutes, and so should the
  # address be. An exception goes to `err` with its backtrace, and the
  # request is answered with 500.
  class AccessLog
    def initialize(app, out: $stdout, err: $stderr)
      @app = app
      @out = out
      @err = err
    end

    def call(env)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      status, headers, body = begin
        @app.call(env)
      rescue StandardError => error
        @err.write(error.full_message(highlight: false))
        [500, {"content-type" => "text/plain; charset=utf-8"}, ["Internal Server Error\n"]]
      end
      log(env, status, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
      [status, headers, body]
    end

    private def log(env, status, duration)
      connection = QlogAccess::CONNECTION_KEYS.filter_map { env[it] }.first
      @out.write("#{Time.now.utc.strftime("%Y-%m-%dT%H:%M:%S.%LZ")} #{env["REQUEST_METHOD"]} #{env["PATH_INFO"]} #{status} " \
        "#{format("%.1fms", duration * 1000)} connection=#{connection&.key || "-"}\n")
    end
  end

  # The Rack application of a host.
  def self.app(site, out: $stdout, err: $stderr)
    app = Static.new(App.new(site), site:)
    app = QlogAccess.new(app, host: site.host)
    app = SecurityHeaders.new(app)
    AccessLog.new(app, out:, err:)
  end
end
