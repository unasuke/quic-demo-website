# frozen_string_literal: true

require_relative "../shared/app"

module QuicDemo
  # The Site of quic-ruby.unasuke.dev, for server.rb and bin/dev.
  def self.site(host:, interop_dir:)
    Site.new(implementation: "quic-ruby", host:, root: __dir__,
      docs: [
        Doc.new(gem: "quic", path: "/docs/quic/", released_url: "https://rubydoc.info/gems/quic"),
        Doc.new(gem: "http3", path: "/docs/http3/", released_url: "https://rubydoc.info/gems/http3")
      ],
      interop_dir:)
  end
end
