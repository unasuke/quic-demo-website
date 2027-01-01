# frozen_string_literal: true

require "digest"
require "erb"

module QuicDemo
  # The pages the demo makes itself (the top page, the list of /qlog, the
  # pages of 404, the index of /docs/ on quic-ruby): plain HTML with the
  # CSS of Oat UI, and a few lines of JavaScript on the top page alone,
  # under DEMO_CSP.
  module View
    DIR = File.join(__dir__, "views")

    # Oat UI's CSS from jsDelivr, its version pinned and checked by SRI. The
    # file is one of the package's own, not one jsDelivr makes on request,
    # so its hash does not change. Raising the version means computing the
    # hash again, and changing DEMO_CSP.
    STYLESHEET_URL = "https://cdn.jsdelivr.net/npm/@knadh/oat@1.1.0/oat.min.css"
    STYLESHEET_INTEGRITY = "sha384-W8Z3f/RFchsEaPcbktneR+q+yniOOmbyw/5T4SLu439RBvA92XMmMoZWdjkpDQhH"

    # The demo's own CSS, inline on every page, and the script of the top
    # page: it shows and hides the visitor's address, and adds to the time
    # of the deploy how long ago it was.
    INLINE_STYLE = File.read(File.join(DIR, "inline.css")).freeze
    INLINE_SCRIPT = File.read(File.join(DIR, "inline.js")).freeze

    # No script nor inline CSS but the two above, by their hashes, and no
    # frames; the one thing from outside is Oat UI's CSS, whose icons are
    # data: SVGs.
    DEMO_CSP = "default-src 'none'; script-src 'sha256-#{Digest::SHA256.base64digest(INLINE_SCRIPT)}'; " \
      "style-src https://cdn.jsdelivr.net/npm/@knadh/oat@1.1.0/ 'sha256-#{Digest::SHA256.base64digest(INLINE_STYLE)}'; " \
      "img-src 'self' data:; form-action 'none'; frame-ancestors 'none'; base-uri 'none'".freeze

    # All read at load, as http3-ruby renders on several threads at once.
    TEMPLATES = Dir[File.join(DIR, "*.html.erb")].to_h do |path|
      [File.basename(path, ".html.erb").to_sym, ERB.new(File.read(path), trim_mode: "-").tap { it.filename = path }]
    end.freeze

    # What a template sees: its locals as methods, and `h` to escape.
    class Context
      include ERB::Util

      def initialize(locals)
        locals.each { |name, value| define_singleton_method(name) { value } }
      end

      def result(template) = template.result(binding)
    end

    # The template `name` within the layout, with `locals` as methods of
    # its context. A line of ERB alone is indented as the HTML around it,
    # with `<%-` taking away the indent.
    def self.render(name, title:, **locals)
      content = Context.new(locals).result(TEMPLATES.fetch(name))
      Context.new(title:, content:, stylesheet_url: STYLESHEET_URL, stylesheet_integrity: STYLESHEET_INTEGRITY,
        inline_style: INLINE_STYLE).result(TEMPLATES.fetch(:layout))
    end

    # A Rack response of a demo page.
    def self.response(status, name, title:, **locals)
      [status, {"content-type" => "text/html; charset=utf-8", "content-security-policy" => DEMO_CSP, "cache-control" => "no-store"},
        [render(name, title:, **locals)]]
    end
  end
end
