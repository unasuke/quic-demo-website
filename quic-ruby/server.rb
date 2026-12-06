# frozen_string_literal: true

# The demo on quic-ruby.unasuke.dev: the server of the http3 gem over the
# quic gem. The systemd units (one for IPv4, one for IPv6) run it as
# `bundle exec ruby server.rb` in this directory, with its settings in the
# environment:
#
#   QUIC_DEMO_HOST         the host name, quic-ruby.unasuke.dev
#   QUIC_DEMO_BIND         "host:port" of one address, "<IPv4>:443" or
#                          "[<IPv6>]:443"; http3 takes no 0.0.0.0 nor [::]
#   QUIC_DEMO_TLS_CERT     the certificate chain (PEM), leaf first
#   QUIC_DEMO_TLS_KEY      its private key (PEM)
#   QUIC_DEMO_QLOG_DIR     where each connection's qlog goes
#   QUIC_DEMO_INTEROP_DIR  the results of the QUIC Interop Runner
#
# HTTP3::Server takes the signals itself: SIGTERM (and SIGINT) stops it,
# closing each connection; SIGHUP reads the certificate and key again.

require "http3"
require_relative "../shared/app"

$stdout.sync = true

site = QuicDemo::Site.new(implementation: "quic-ruby", host: ENV.fetch("QUIC_DEMO_HOST"), root: __dir__,
  docs: [
    QuicDemo::Doc.new(gem: "quic", path: "/docs/quic/", released_url: "https://rubydoc.info/gems/quic"),
    QuicDemo::Doc.new(gem: "http3", path: "/docs/http3/", released_url: "https://rubydoc.info/gems/http3")
  ],
  interop_dir: ENV.fetch("QUIC_DEMO_INTEROP_DIR"))

HTTP3::Server.new(app: QuicDemo.app(site), bind: ENV.fetch("QUIC_DEMO_BIND"), certificate_path: ENV.fetch("QUIC_DEMO_TLS_CERT"),
  private_key_path: ENV.fetch("QUIC_DEMO_TLS_KEY"), qlog_dir: ENV.fetch("QUIC_DEMO_QLOG_DIR")).run
