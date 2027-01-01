# frozen_string_literal: true

require "json"
require "rack/conditional_get"
require "rack/directory"
require "rack/files"

module QuicDemo
  # /docs/ (the rdoc of the release) and /interop/ (the results page of the
  # QUIC Interop Runner and the logs of its runs); the rest goes to `app`.
  #
  # Their files have no hash in their names, so they are revalidated each
  # time by Last-Modified rather than cached long. The CSP of each keeps a
  # script of the same origin, which these files are, from reading
  # another's qlog through the pages of the demo.
  class Static
    CACHE_CONTROL = "no-cache"

    VIEWER_CSP = "default-src 'self'; img-src 'self' data:; object-src 'none'; base-uri 'none'"

    # The logs hold what the implementations wrote as it was: a page among
    # them runs as a sandbox of no origin and no script.
    LOGS_CSP = "sandbox"

    # Rack::Directory with the links of its lists mended. Since 3.2.5 Rack
    # puts "./" before the absolute path of an entry, which a browser then
    # looks for under the directory it is in. Not needed once
    # https://github.com/rack/rack/pull/2563 is in a release.
    class Directory < Rack::Directory
      def list_directory(...)
        status, headers, body = super
        [status, headers, body.map { it.sub("<a href='.//", "<a href='/") }]
      end
    end

    def initialize(app, site:)
      @app = app
      @site = site
      @docs = Rack::ConditionalGet.new(Rack::Files.new(site.docs_dir))
      @docs_csp = self.class.docs_csp(site.docs_csp_path)
      @viewer = Rack::ConditionalGet.new(Rack::Files.new(site.interop_viewer_dir))
      # Directory lists a directory, which the results page links to, and
      # gives a file through Rack::Files, an unknown extension as
      # text/plain.
      @logs = Rack::ConditionalGet.new(Directory.new(File.join(site.interop_dir, "logs")))
    end

    # The CSP of /docs/: rdoc's pages have inline scripts and style
    # attributes, whose hashes the deploy collects into `path` as
    # {"script": [...], "style": [...]} ("sha256-..." each). Its CSS draws
    # icons of data: SVG.
    def self.docs_csp(path)
      hashes = File.file?(path) ? JSON.parse(File.read(path)) : {}
      script = hashes.fetch("script", []).map { "'#{it}'" }
      style = hashes.fetch("style", []).map { "'#{it}'" }
      ["default-src 'self'", ["script-src 'self'", *script].join(" "), ["style-src 'self' 'unsafe-hashes'", *style].join(" "),
        "img-src 'self' data:", "object-src 'none'", "base-uri 'none'"].join("; ")
    end

    def call(env)
      path = env["PATH_INFO"]
      case path
      when "/docs", "/interop"
        [301, {"location" => "#{path}/", "content-type" => "text/plain; charset=utf-8"}, ["#{path}/\n"]]
      when "/docs/"
        @site.docs_index? ? @app.call(env) : serve(@docs, env, "/docs", @docs_csp, index: true)
      when %r{\A/docs/}
        serve(@docs, env, "/docs", @docs_csp, index: true)
      when %r{\A/interop/logs/}
        serve(@logs, env, "/interop/logs", LOGS_CSP, index: false)
      when %r{\A/interop/}
        serve(@viewer, env, "/interop", VIEWER_CSP, index: true)
      else
        @app.call(env)
      end
    end

    # `files` with the path under `prefix`; a directory is its index.html
    # where `index`. What is not there is the demo's 404.
    private def serve(files, env, prefix, csp, index:)
      path = env["PATH_INFO"].delete_prefix(prefix)
      path += "index.html" if index && path.end_with?("/")
      status, headers, body = files.call(env.merge("SCRIPT_NAME" => env["SCRIPT_NAME"].to_s + prefix, "PATH_INFO" => path))
      if status == 404
        body.close if body.respond_to?(:close)
        return @app.call(env)
      end
      [status, headers.merge("cache-control" => CACHE_CONTROL, "content-security-policy" => csp), body]
    end
  end
end
