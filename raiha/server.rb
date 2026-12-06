# frozen_string_literal: true

# The demo on raiha.unasuke.dev: raiha's server of HTTP/3 on the Fiber
# scheduler of async. The systemd unit runs it as `bundle exec ruby
# server.rb` in this directory, with its settings in the environment:
#
#   QUIC_DEMO_HOST         the host name, raiha.unasuke.dev
#   QUIC_DEMO_BIND         "host:port", "[::]:443" (which takes IPv4 too)
#   QUIC_DEMO_TLS_CERT     the certificate chain (PEM), leaf first
#   QUIC_DEMO_TLS_KEY      its private key (PEM)
#   QUIC_DEMO_QLOG_DIR     where each connection's qlog goes
#   QUIC_DEMO_INTEROP_DIR  the results of the QUIC Interop Runner
#
# SIGTERM (and SIGINT) stops it, closing each connection; SIGHUP reads the
# certificate and key again for the connections from then on.

require "openssl"
require "raiha"
require "raiha/runtime/rack"
# The scheduler of async reads with IO::Buffer, which Ruby 4.0 warns is
# experimental.
Warning[:experimental] = false
require "async"
require_relative "../shared/app"

$stdout.sync = true

host = ENV.fetch("QUIC_DEMO_HOST")
bind = ENV.fetch("QUIC_DEMO_BIND")
bind_host, bind_port = bind.match(/\A\[([^\]]+)\]:(\d+)\z/)&.captures || bind.match(/\A([^:\[\]]+):(\d+)\z/)&.captures ||
  abort("QUIC_DEMO_BIND is not \"host:port\": #{bind.inspect}")
cert_path = ENV.fetch("QUIC_DEMO_TLS_CERT")
key_path = ENV.fetch("QUIC_DEMO_TLS_KEY")

site = QuicDemo::Site.new(implementation: "raiha", host:, root: __dir__,
  docs: [QuicDemo::Doc.new(gem: "raiha", path: "/docs/", released_url: "https://rubydoc.info/gems/raiha")],
  interop_dir: ENV.fetch("QUIC_DEMO_INTEROP_DIR"))

registry = Raiha::TLS::Extension::Registry::BUILTIN.with(Raiha::QUIC::TransportParameters::Extension)
tls_config = Raiha::TLS::Config.server(profile: Raiha::TLS::Profile::QUIC, alpn: ["h3"], registry:)

# A keyring of the certificate and key as the files are now.
keyring = lambda do
  identity = Raiha::TLS::Keyring::Identity.new(
    cert_der: OpenSSL::X509::Certificate.load(File.read(cert_path)).map(&:to_der),
    key_der: OpenSSL::PKey.read(File.read(key_path)).private_to_der
  )
  Raiha::TLS::Keyring.server(config: tls_config, identities: [identity])
end

server = Raiha::Runtime::HTTP3::Server.new(config: Raiha::QUIC::Config.new, tls_config:, keyring: keyring.call,
  host: bind_host, port: Integer(bind_port), qlog_dir: ENV.fetch("QUIC_DEMO_QLOG_DIR"))

# A trap only writes to the pipe; a task reads it and reconfigures the
# server outside the trap.
reload_r, reload_w = IO.pipe
trap("TERM") { server.stop }
trap("INT") { server.stop }
trap("HUP") { reload_w.write_nonblock(".", exception: false) }

Sync do |task|
  reloader = task.async do
    while reload_r.read(1)
      begin
        server.reconfigure(tls_config:, keyring: keyring.call)
        warn "reloaded the certificate"
      rescue OpenSSL::OpenSSLError, ArgumentError, Raiha::TLS::UsageError, SystemCallError => error
        warn "kept the certificate, as reading it failed: #{error.class}: #{error.message}"
      end
    end
  end
  server.run(&Raiha::Runtime::Rack.new(QuicDemo.app(site)))
ensure
  reloader&.stop
end
