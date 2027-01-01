# frozen_string_literal: true

require "stringio"
require_relative "test_helper"

module QuicDemo
  class AppTest < Minitest::Test
    include TestHelpers

    def setup
      @release = Dir.mktmpdir
      @root = File.join(@release, "quic-ruby")
      @interop = File.join(@release, "interop")
      FileUtils.mkdir_p([File.join(@root, "docs", "quic"), File.join(@release, "interop-viewer"), File.join(@interop, "logs", "quic", "1")])
      File.write(File.join(@release, "RELEASE"), "#{"0123abcd" * 5}-42\n")
      File.write(File.join(@release, "DEPLOYED_AT"), "2027-01-02T03:04:05Z\n")
      File.write(File.join(@root, "docs", "quic", "index.html"), "<p>quic</p>")
      File.write(File.join(@root, "docs-csp.json"), JSON.generate(script: ["sha256-AAAA"], style: ["sha256-BBBB"]))
      File.write(File.join(@release, "interop-viewer", "index.html"), "<p>viewer</p>")
      File.write(File.join(@interop, "logs", "quic", "1", "output.log"), "<script>alert(1)</script>")
      File.write(File.join(@root, "Gemfile.lock"), <<~LOCK)
        GIT
          remote: https://github.com/unasuke/quic-ruby.git
          revision: 01c196126fad0000000000000000000000000000
          branch: main
          specs:
            quic (0.0.8)

        GIT
          remote: https://github.com/unasuke/raiha.git
          revision: 6ae31b71f6660000000000000000000000000000
          branch: main
          specs:
            raiha (0.1.0)

        GEM
          remote: https://rubygems.org/
          specs:

        PLATFORMS
          x86_64-linux

        DEPENDENCIES
          quic!
          raiha!

        BUNDLED WITH
          4.0.0
      LOCK
      @out = StringIO.new
      @err = StringIO.new
      @app = QuicDemo.app(site(@root, docs: [
        Doc.new(gem: "quic", path: "/docs/quic/", released_url: "https://rubydoc.info/gems/quic"),
        Doc.new(gem: "http3", path: "/docs/http3/", released_url: "https://rubydoc.info/gems/http3")
      ]), out: @out, err: @err)
    end

    def teardown
      FileUtils.remove_entry(@release)
    end

    def site(root, docs:)
      Site.new(
        implementations: [
          Implementation.new(name: "quic-ruby", url: "https://github.com/unasuke/quic-ruby", description: "a binding"),
          Implementation.new(name: "http3-ruby", url: "https://github.com/unasuke/http3-ruby", description: "a server")
        ],
        other_demo: OtherDemo.new(host: "raiha.unasuke.dev", implementations: %w[raiha]),
        host: "quic-ruby.unasuke.dev", root:, docs:, interop_dir: @interop)
    end

    def get(path, **)
      @app.call(env_for(path, connection: FakeConnection.new, env_key: "http3.connection", **))
    end

    def test_top_page
      status, headers, body = get("/")
      html = body_of(body)

      assert_equal 200, status
      assert_equal View::DEMO_CSP, headers["content-security-policy"]
      assert_equal "nosniff", headers["x-content-type-options"]
      assert_equal "no-referrer", headers["referrer-policy"]
      assert_includes html, %(integrity="#{View::STYLESHEET_INTEGRITY}")
      sha = "0123abcd" * 5
      assert_includes html, %(<a href="https://github.com/unasuke/quic-demo-website/commit/#{sha}"><code>#{sha}-42</code></a>)
      assert_includes html, %(deployed at <time datetime="2027-01-02T03:04:05Z">2027-01-02 03:04:05 UTC</time>)
      assert_includes html, "https://github.com/unasuke/quic-ruby/commit/01c196126fad0000000000000000000000000000"
      assert_includes html, "<td>0x00000001 (v1)</td>"
      assert_includes html, "TLS_AES_128_GCM_SHA256"
      assert_includes html, %(<span id="address" hidden>203.0.113.5:54321</span> <button type="button" class="spoiler">Click to reveal</button>)
      assert_includes html, %(href="/docs/")
      assert_includes html, %(href="/docs/quic/")
      assert_includes html, %(href="/docs/http3/")
      assert_includes html, %(href="/interop/")
    end

    def test_top_page_links_the_implementations_their_issues_and_the_other_demo
      _, _, body = get("/")
      html = body_of(body)

      assert_includes html, %(<li><a href="https://github.com/unasuke/quic-ruby">quic-ruby</a>: a binding</li>)
      assert_includes html, %(<li><a href="https://github.com/unasuke/http3-ruby">http3-ruby</a>: a server</li>)
      assert_includes html, %(The same demo runs on raiha at <a href="https://raiha.unasuke.dev/">raiha.unasuke.dev</a>.)
      assert_includes html, %(which tests quic-ruby and http3-ruby against other implementations)
      assert_includes html, %(<a href="https://github.com/unasuke/quic-ruby/issues">quic-ruby</a> or ) +
        %(<a href="https://github.com/unasuke/http3-ruby/issues">http3-ruby</a>;)
      assert_includes html, %(href="https://github.com/unasuke/quic-demo-website/issues")
    end

    def test_top_page_has_only_the_script_and_the_style_its_csp_allows
      _, headers, body = get("/")
      html = body_of(body)
      csp = headers["content-security-policy"].split("; ").to_h { it.split(" ", 2) }

      {"script" => "script-src", "style" => "style-src"}.each do |element, directive|
        inline = html.scan(%r{<#{element}>(.*?)</#{element}>}m).flatten

        assert_equal 1, inline.size
        assert_equal 1, html.scan("<#{element}").size
        assert_includes csp.fetch(directive).split, "'sha256-#{Digest::SHA256.base64digest(inline.first)}'"
        refute_includes csp.fetch(directive), "unsafe-inline"
      end
    end

    def test_top_page_out_of_a_release
      FileUtils.rm([File.join(@release, "RELEASE"), File.join(@release, "DEPLOYED_AT")])
      app = QuicDemo.app(site(@root, docs: []), out: @out, err: @err)
      _, _, body = app.call(env_for("/", connection: FakeConnection.new, env_key: "http3.connection"))
      html = body_of(body)

      assert_includes html, "<code>development</code>"
      refute_includes html, "quic-demo-website/commit/"
      refute_includes html, "<time"
    end

    def test_top_page_without_the_commits_of_the_test_group
      _, _, body = get("/")

      refute_includes body_of(body), "unasuke/raiha/commit/"
    end

    def test_top_page_names_the_quic_version
      {0x6b3343cf => "0x6b3343cf (v2)", 0xff00001d => "0xff00001d"}.each do |quic_version, shown|
        connection = FakeConnection.new(info: {alpn: "h3", quic_version:, cipher_suite: nil, remote_address: nil})
        _, _, body = @app.call(env_for("/", connection:, env_key: "http3.connection"))

        assert_includes body_of(body), "<td>#{shown}</td>"
      end
    end

    def test_top_page_with_what_is_not_settled
      connection = FakeConnection.new(info: {alpn: nil, quic_version: nil, cipher_suite: nil, remote_address: nil})
      _, _, body = @app.call(env_for("/", connection:, env_key: "http3.connection"))

      assert_includes body_of(body), "<td>unknown</td>"
    end

    def test_docs_index_of_quic_ruby
      status, headers, body = get("/docs/")

      assert_equal 200, status
      assert_equal View::DEMO_CSP, headers["content-security-policy"]
      assert_includes body_of(body), %(href="/docs/http3/")
    end

    def test_docs_of_a_gem
      status, headers, body = get("/docs/quic/")

      assert_equal 200, status
      assert_equal "<p>quic</p>", body_of(body)
      assert_equal "no-cache", headers["cache-control"]
      refute_nil headers["last-modified"]
      assert_equal "default-src 'self'; script-src 'self' 'sha256-AAAA'; style-src 'self' 'unsafe-hashes' 'sha256-BBBB'; img-src 'self' data:; " \
        "object-src 'none'; base-uri 'none'", headers["content-security-policy"]
    end

    def test_docs_of_raiha_are_the_top_of_docs
      FileUtils.mkdir_p(File.join(@release, "raiha", "docs"))
      File.write(File.join(@release, "raiha", "docs", "index.html"), "<p>raiha</p>")
      app = QuicDemo.app(site(File.join(@release, "raiha"),
        docs: [Doc.new(gem: "raiha", path: "/docs/", released_url: "https://rubydoc.info/gems/raiha")]), out: @out, err: @err)
      _, _, body = app.call(env_for("/docs/", connection: FakeConnection.new))

      assert_equal "<p>raiha</p>", body_of(body)
    end

    def test_docs_are_revalidated
      last_modified = get("/docs/quic/")[1]["last-modified"]

      assert_equal 304, @app.call(env_for("/docs/quic/", connection: FakeConnection.new, env_key: "http3.connection")
        .merge("HTTP_IF_MODIFIED_SINCE" => last_modified))[0]
    end

    def test_directories_without_a_slash_are_redirected
      assert_equal [301, "/docs/"], get("/docs").then { [it[0], it[1]["location"]] }
      assert_equal [301, "/interop/"], get("/interop").then { [it[0], it[1]["location"]] }
    end

    def test_interop_viewer
      status, headers, body = get("/interop/")

      assert_equal 200, status
      assert_equal "<p>viewer</p>", body_of(body)
      assert_equal Static::VIEWER_CSP, headers["content-security-policy"]
    end

    def test_interop_logs_run_in_a_sandbox
      status, headers, body = get("/interop/logs/quic/1/output.log")

      assert_equal 200, status
      assert_equal "text/plain", headers["content-type"]
      assert_equal "sandbox", headers["content-security-policy"]
      assert_equal "nosniff", headers["x-content-type-options"]
      body_of(body)
    end

    def test_interop_logs_list_a_directory
      status, headers, body = get("/interop/logs/quic/1/")

      assert_equal 200, status
      assert_equal "sandbox", headers["content-security-policy"]
      assert_includes body_of(body), "output.log"
    end

    def test_interop_logs_link_what_a_directory_has
      FileUtils.mkdir_p(File.join(@interop, "logs", "quic", "1", "raiha_quic-go"))

      # The results page links a directory without the slash at its end.
      ["/interop/logs/quic/1", "/interop/logs/quic/1/"].each do |path|
        _, _, body = get(path)
        links = body_of(body).scan(/href='([^']*)'/).map { |(href)| URI.join("https://example.test#{path}", href).path }

        assert_equal ["/interop/logs/quic/", "/interop/logs/quic/1/output.log", "/interop/logs/quic/1/raiha_quic-go/"], links.sort, path
        links.each do |link|
          status, _, body = get(link)
          assert_equal 200, status, link
          body_of(body)
        end
      end
    end

    def test_paths_out_of_the_roots_are_not_found
      ["/docs/../../RELEASE", "/interop/logs/../../RELEASE", "/interop/../RELEASE"].each do |path|
        status, _, body = get(path)
        refute_equal 200, status, path
        refute_includes body_of(body), "0123abcd-42", path
      end
    end

    def test_unknown_path_is_the_page_of_404
      status, headers, body = get("/nothing")

      assert_equal 404, status
      assert_equal View::DEMO_CSP, headers["content-security-policy"]
      assert_includes body_of(body), "Not Found"
    end

    def test_access_log_has_no_query_nor_address
      connection = FakeConnection.new
      @app.call(env_for("/?secret=1", connection:, token: "A" * 22, env_key: "http3.connection"))

      assert_match(%r{\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z GET / 200 \d+\.\dms connection=#{connection.key}\n\z}, @out.string)
      refute_includes @out.string, "secret"
      refute_includes @out.string, "A" * 22
    end

    def test_an_exception_is_logged_and_answered_with_500
      app = AccessLog.new(->(_env) { raise "broken" }, out: @out, err: @err)
      status, = app.call(env_for("/", connection: FakeConnection.new))

      assert_equal 500, status
      assert_includes @err.string, "broken (RuntimeError)"
      assert_includes @out.string, " 500 "
    end
  end
end
