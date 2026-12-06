# frozen_string_literal: true

require_relative "test_helper"

module QuicDemo
  class QlogAccessTest < Minitest::Test
    include TestHelpers

    def setup
      @dir = Dir.mktmpdir
      @now = Time.utc(2026, 11, 29, 1, 23, 45)
      @table = QlogAccess::Table.new(clock: -> { @now })
      @inner = ->(_env) { [200, {"content-type" => "text/plain"}, ["page\n"]] }
      @app = QlogAccess.new(@inner, host: "raiha.unasuke.dev", table: @table)
    end

    def teardown
      FileUtils.remove_entry(@dir)
    end

    def request(path, **)
      @app.call(env_for(path, **))
    end

    def qlog_connection = FakeConnection.new(qlog_path: write_qlog(@dir, "#{SecureRandom.hex(8)}.sqlog"))

    def test_issues_a_token_to_a_page_without_the_cookie
      _, headers, = request("/", connection: FakeConnection.new)

      assert_match(/\A__Host-demo_qlog=[A-Za-z0-9_-]{22}; Path=\/; Secure; HttpOnly; SameSite=Strict\z/, headers["set-cookie"])
    end

    def test_sets_the_token_of_the_connection_again_rather_than_a_new_one
      connection = FakeConnection.new
      _, first, = request("/", connection:)
      _, second, = request("/favicon.ico", connection:)

      assert_equal set_token(first), set_token(second)
      assert_equal 1, @table.size
    end

    def test_ties_a_connection_to_the_token_it_comes_with
      _, headers, = request("/", connection: qlog_connection)
      token = set_token(headers)
      _, again, = request("/", connection: qlog_connection, token:)

      assert_nil again["set-cookie"]
      assert_equal 2, @table.bounds(token).size
    end

    def test_issues_a_new_token_for_an_unknown_one
      _, headers, = request("/", connection: FakeConnection.new, token: "A" * 22)

      refute_nil set_token(headers)
      refute_equal "A" * 22, set_token(headers)
    end

    def test_issues_a_new_token_for_a_malformed_one
      _, headers, = request("/", connection: FakeConnection.new, token: "short")

      refute_nil set_token(headers)
    end

    def test_does_not_tie_a_connection_to_a_second_token
      connection = qlog_connection
      _, headers, = request("/", connection:)
      first = set_token(headers)
      second = set_token(request("/", connection: qlog_connection)[1])
      _, again, = request("/", connection:, token: second)

      assert_nil again["set-cookie"]
      assert_equal [connection], @table.bounds(first).map(&:connection)
      refute_includes @table.bounds(second).map(&:connection), connection
    end

    def test_qlog_is_forbidden_without_a_navigation
      connection = FakeConnection.new(qlog_path: write_qlog(@dir, "a.sqlog"))
      token = set_token(request("/", connection:)[1])
      env = env_for("/qlog", connection:, token:, navigation: true).merge("HTTP_SEC_FETCH_MODE" => "cors", "HTTP_SEC_FETCH_DEST" => "empty")
      status, headers, body = @app.call(env)

      assert_equal 403, status
      assert_equal "text/plain; charset=utf-8", headers["content-type"]
      assert_includes body_of(body), "https://raiha.unasuke.dev/qlog"
    end

    def test_qlog_is_forbidden_from_another_site
      connection = FakeConnection.new(qlog_path: write_qlog(@dir, "a.sqlog"))
      token = set_token(request("/", connection:)[1])
      env = env_for("/qlog", connection:, token:, navigation: true).merge("HTTP_SEC_FETCH_SITE" => "cross-site")

      assert_equal 403, @app.call(env)[0]
    end

    def test_qlog_is_not_found_without_the_cookie
      status, headers, body = request("/qlog", connection: FakeConnection.new, navigation: true)

      assert_equal 404, status
      assert_includes body_of(body), "No qlog is available for this browser's connections."
      refute_nil set_token(headers)
    end

    def test_qlog_is_not_found_for_an_unknown_token
      assert_equal 404, request("/qlog", connection: FakeConnection.new, token: "A" * 22, navigation: true)[0]
    end

    def test_qlog_gives_the_file_of_the_one_connection
      connection = FakeConnection.new(qlog_path: write_qlog(@dir, "a.sqlog", complete: false))
      token = set_token(request("/", connection:)[1])
      status, headers, body = request("/qlog", connection:, token:, navigation: true)

      assert_equal 200, status
      assert_equal "application/qlog+json-seq", headers["content-type"]
      assert_equal "no-store", headers["cache-control"]
      assert_equal %(attachment; filename="raiha.unasuke.dev-20261129T012345Z.sqlog"), headers["content-disposition"]
      assert_equal "\x1e{\"n\":0}\n\x1e{\"n\":1}\n", body_of(body)
      assert_equal "18", headers["content-length"]
      assert_equal 1, connection.flushes
    end

    def test_qlog_lists_the_connections_newest_first
      first = FakeConnection.new(qlog_path: write_qlog(@dir, "a.sqlog"))
      token = set_token(request("/", connection: first)[1])
      @now += 60
      second = FakeConnection.new(qlog_path: write_qlog(@dir, "b.sqlog"))
      request("/", connection: second, token:)
      status, headers, body = request("/qlog", connection: second, token:, navigation: true)
      html = body_of(body)

      assert_equal 200, status
      assert_equal View::DEMO_CSP, headers["content-security-policy"]
      assert_operator html.index("/qlog/2"), :<, html.index("/qlog/1")
      assert_includes html, "raiha.unasuke.dev-20261129T012445Z.sqlog"
      refute_includes html, "download"
    end

    def test_qlog_by_number_keeps_its_number_when_an_earlier_one_is_gone
      first = FakeConnection.new(qlog_path: write_qlog(@dir, "a.sqlog"))
      token = set_token(request("/", connection: first)[1])
      second = FakeConnection.new(qlog_path: write_qlog(@dir, "b.sqlog", records: 3))
      request("/", connection: second, token:)
      third = FakeConnection.new(qlog_path: write_qlog(@dir, "c.sqlog", records: 1))
      request("/", connection: third, token:)
      File.delete(first.qlog_path)

      status, _, body = request("/qlog/2", connection: third, token:, navigation: true)
      assert_equal 200, status
      assert_equal 3, body_of(body).count("\n")
      assert_equal 404, request("/qlog/1", connection: third, token:, navigation: true)[0]
      assert_equal 404, request("/qlog/4", connection: third, token:, navigation: true)[0]
    end

    def test_qlog_of_a_closed_connection_is_the_file_it_named_last
      connection = FakeConnection.new(qlog_path: write_qlog(@dir, "a.sqlog"))
      token = set_token(request("/", connection:)[1])
      connection.qlog_path = nil

      status, _, body = request("/qlog", connection: FakeConnection.new, token:, navigation: true)
      assert_equal 200, status
      assert_equal 2, body_of(body).count("\n")
    end

    def test_the_path_a_connection_names_later_is_kept
      connection = FakeConnection.new
      token = set_token(request("/", connection:)[1])
      connection.qlog_path = write_qlog(@dir, "a.sqlog")
      request("/style", connection:, token:)
      connection.qlog_path = nil

      assert_equal 200, request("/qlog", connection: FakeConnection.new, token:, navigation: true)[0]
    end

    def test_a_token_whose_qlogs_are_gone_is_forgotten
      connection = FakeConnection.new(qlog_path: write_qlog(@dir, "a.sqlog"))
      token = set_token(request("/", connection:)[1])
      File.delete(connection.qlog_path)

      assert_equal 404, request("/qlog", connection: FakeConnection.new, token:, navigation: true)[0]
      assert_nil @table.bounds(token)
      _, headers, = request("/", connection: FakeConnection.new, token:)
      refute_nil set_token(headers)
    end

    def test_names_of_the_same_second_take_their_numbers
      first = FakeConnection.new(qlog_path: write_qlog(@dir, "a.sqlog"))
      token = set_token(request("/", connection: first)[1])
      second = FakeConnection.new(qlog_path: write_qlog(@dir, "b.sqlog"))
      request("/", connection: second, token:)

      _, headers, = request("/qlog/2", connection: second, token:, navigation: true)
      assert_equal %(attachment; filename="raiha.unasuke.dev-20261129T012345Z-2.sqlog"), headers["content-disposition"]
    end

    def test_the_token_tied_to_least_recently_goes_first
      table = QlogAccess::Table.new(max_tokens: 2)
      app = QlogAccess.new(@inner, host: "raiha.unasuke.dev", table:)
      tokens = Array.new(2) { set_token(app.call(env_for("/", connection: qlog_connection))[1]) }
      app.call(env_for("/", connection: qlog_connection, token: tokens[0]))
      app.call(env_for("/", connection: qlog_connection))

      assert_equal 2, table.size
      refute_nil table.bounds(tokens[0])
      assert_nil table.bounds(tokens[1])
    end

    def test_takes_the_connection_of_http3_ruby
      _, headers, = request("/", connection: FakeConnection.new, env_key: "http3.connection")

      refute_nil set_token(headers)
    end

    def test_qlog_takes_only_get_and_head
      assert_equal 405, request("/qlog", connection: FakeConnection.new, navigation: true, method: "POST")[0]
    end

    def test_other_paths_go_to_the_app
      status, _, body = request("/qlogs", connection: FakeConnection.new)

      assert_equal 200, status
      assert_equal "page\n", body_of(body)
    end
  end
end
