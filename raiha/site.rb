# frozen_string_literal: true

require_relative "../shared/app"

module QuicDemo
  # The Site of raiha.unasuke.dev, for server.rb and bin/dev.
  def self.site(host:, interop_dir:)
    Site.new(implementation: "raiha", host:, root: __dir__,
      docs: [Doc.new(gem: "raiha", path: "/docs/", released_url: "https://rubydoc.info/gems/raiha")], interop_dir:)
  end
end
