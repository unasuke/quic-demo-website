# frozen_string_literal: true

require_relative "../shared/app"

module QuicDemo
  # The Site of quic-ruby.unasuke.dev, for server.rb and bin/dev.
  def self.site(host:, interop_dir:)
    Site.new(
      implementations: [
        Implementation.new(name: "quic-ruby", url: "https://github.com/unasuke/quic-ruby",
          description: "a thin Ruby binding around ngtcp2, with picotls for TLS 1.3"),
        Implementation.new(name: "http3-ruby", url: "https://github.com/unasuke/http3-ruby",
          description: "an HTTP/3 server for Rack applications, built on nghttp3 and quic-ruby")
      ],
      other_demo: OtherDemo.new(host: "raiha.unasuke.dev", implementations: %w[raiha]),
      host:, root: __dir__,
      docs: [
        Doc.new(gem: "quic", path: "/docs/quic/", released_url: "https://rubydoc.info/gems/quic"),
        Doc.new(gem: "http3", path: "/docs/http3/", released_url: "https://rubydoc.info/gems/http3")
      ],
      interop_dir:)
  end
end
