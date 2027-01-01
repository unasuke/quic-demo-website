# frozen_string_literal: true

require_relative "../shared/app"

module QuicDemo
  # The Site of raiha.unasuke.dev, for server.rb and bin/dev.
  def self.site(host:, interop_dir:)
    Site.new(
      implementations: [
        Implementation.new(name: "raiha", url: "https://github.com/unasuke/raiha",
          description: "QUIC, HTTP/3 and TLS 1.3 written in Ruby, with only the cryptographic primitives from the openssl gem")
      ],
      other_demo: OtherDemo.new(host: "quic-ruby.unasuke.dev", implementations: %w[quic-ruby http3-ruby]),
      host:, root: __dir__,
      docs: [Doc.new(gem: "raiha", path: "/docs/", released_url: "https://rubydoc.info/gems/raiha")],
      interop_dir:)
  end
end
