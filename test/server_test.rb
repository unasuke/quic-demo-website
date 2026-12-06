# frozen_string_literal: true

require "openssl"
require "socket"
require "timeout"
require_relative "test_helper"
require "raiha"
Warning[:experimental] = false
require "async"

module QuicDemo
  # The server.rb of the host whose bundle runs the tests, on localhost
  # with a certificate made here, asked by raiha's client.
  class ServerTest < Minitest::Test
    include TestHelpers

    HOST_DIR = Bundler.root.to_s
    NAVIGATION = [["sec-fetch-mode", "navigate"], ["sec-fetch-dest", "document"], ["sec-fetch-site", "none"]].freeze

    def setup
      @dir = Dir.mktmpdir
      @cert, key = self.class.certificate
      File.write(File.join(@dir, "cert.pem"), @cert.to_pem)
      File.write(File.join(@dir, "key.pem"), key.to_pem)
      FileUtils.mkdir_p([File.join(@dir, "qlog"), File.join(@dir, "interop")])
      @port = free_port
      @out = File.join(@dir, "out.log")
      @pid = Process.spawn(
        {"QUIC_DEMO_HOST" => "localhost", "QUIC_DEMO_BIND" => "127.0.0.1:#{@port}",
         "QUIC_DEMO_TLS_CERT" => File.join(@dir, "cert.pem"), "QUIC_DEMO_TLS_KEY" => File.join(@dir, "key.pem"),
         "QUIC_DEMO_QLOG_DIR" => File.join(@dir, "qlog"), "QUIC_DEMO_INTEROP_DIR" => File.join(@dir, "interop")},
        RbConfig.ruby, "server.rb", chdir: HOST_DIR, out: @out, err: File.join(@dir, "err.log")
      )
    end

    def teardown
      Process.kill("TERM", @pid)
      Timeout.timeout(40) { Process.wait(@pid) }
    rescue Timeout::Error
      Process.kill("KILL", @pid)
      Process.wait(@pid)
    ensure
      FileUtils.remove_entry(@dir)
    end

    # A self-signed certificate of localhost and 127.0.0.1.
    def self.certificate
      key = OpenSSL::PKey::EC.generate("prime256v1")
      cert = OpenSSL::X509::Certificate.new
      cert.version = 2
      cert.serial = 1
      cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=localhost")
      cert.public_key = key
      cert.not_before = Time.now - 60
      cert.not_after = Time.now + 3600
      extensions = OpenSSL::X509::ExtensionFactory.new(cert, cert)
      cert.add_extension(extensions.create_extension("subjectAltName", "DNS:localhost,IP:127.0.0.1"))
      cert.add_extension(extensions.create_extension("basicConstraints", "CA:TRUE", true))
      cert.sign(key, OpenSSL::Digest.new("SHA256"))
      [cert, key]
    end

    def free_port
      socket = UDPSocket.new
      socket.bind("127.0.0.1", 0)
      socket.local_address.ip_port
    ensure
      socket.close
    end

    # Runs the block with an HTTP/3 client of one connection to the
    # server, trying again until the server is up.
    def connect(&)
      registry = Raiha::TLS::Extension::Registry::BUILTIN.with(Raiha::QUIC::TransportParameters::Extension)
      tls = Raiha::TLS::Config.client(trust_anchors: [@cert.to_der], profile: Raiha::TLS::Profile::QUIC, alpn: ["h3"], registry:)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
      Sync do
        Raiha::Runtime::Client.connect("127.0.0.1", @port, server_name: "localhost", config: Raiha::QUIC::Config.new, tls_config: tls,
          keyring: Raiha::TLS::Keyring.client(config: tls), connect_timeout: 2) do |session|
          yield Raiha::Runtime::HTTP3::Client.new(session)
        end
      rescue Raiha::Runtime::ConnectError
        raise if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
        retry
      end
    end

    def header(response, name) = response.headers.find { |field, _| field == name }&.last

    def test_two_requests_of_a_connection_are_one_connection_and_its_qlog
      first = second = qlog = nil
      connect do |client|
        first = client.get("/")
        cookie = header(first, "set-cookie").split(";").first
        second = client.get("/", headers: [["cookie", cookie]])
        qlog = client.get("/qlog", headers: [["cookie", cookie], *NAVIGATION])
      end

      assert_equal 200, first.status
      assert_includes first.body, "localhost"
      assert_nil header(second, "set-cookie")
      keys = File.readlines(@out).filter_map { it[/ GET \/ 200 .* connection=(\h+)$/, 1] }
      assert_equal 2, keys.size
      assert_equal 1, keys.uniq.size
      assert_equal 200, qlog.status
      assert_equal "application/qlog+json-seq", header(qlog, "content-type")
      assert qlog.body.start_with?("\x1e{")
      assert qlog.body.end_with?("\n")
    end

    def test_qlog_is_forbidden_to_a_fetch
      response = nil
      connect do |client|
        cookie = header(client.get("/"), "set-cookie").split(";").first
        response = client.get("/qlog", headers: [["cookie", cookie], ["sec-fetch-mode", "cors"], ["sec-fetch-dest", "empty"],
          ["sec-fetch-site", "same-origin"]])
      end

      assert_equal 403, response.status
    end
  end
end
