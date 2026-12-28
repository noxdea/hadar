# frozen_string_literal: true

require "okab/zaniah_vector"
require "zaniah/vector"

module Hadar
  module Export
    class PDF
      WIDTH, HEIGHT = 960, 540
      # Families with more symbols and with Japanese, Chinese, or Korean text.
      FALLBACKS = ["Arial", "DejaVu Sans", "Menlo", "Hiragino Sans", "Yu Gothic", "Noto Sans CJK JP", "Noto Sans JP", "Malgun Gothic",
        "Apple SD Gothic Neo", "Microsoft YaHei", "PingFang SC", "Arial Unicode MS"].freeze
      private_constant :FALLBACKS

      # Styled faces come from the font database, which also lists fonts that Okab cannot
      # embed and faces with fewer glyphs than the base font.
      class FontRenderer < Renderer
        def self.missing_glyph(face, text)
          text.codepoints.find do |codepoint|
            next false if codepoint == 0x0a || (0xfe00..0xfe0f).cover?(codepoint) || (0xe0100..0xe01ef).cover?(codepoint)

            face.glyph_id(codepoint).zero?
          end
        end

        def initialize(base)
          super()
          @base = base
        end

        private

        def font_for(family, text, **)
          font = super
          font.cff? || self.class.missing_glyph(font, text) ? @base : font
        end
      end

      # The line under each link gets a color object of its own, which tells it from others in a recording.
      module Links
        def links = @links ||= {}.compare_by_identity

        private

        def styled_run(run, props)
          style = super
          return style unless style[:link]

          color = Zaniah::Color.new(*Zaniah::Color.parse(style.fetch(:color)).to_a)
          links[color] = style[:link]
          style.merge(underline_color: color)
        end
      end
      private_constant :FontRenderer, :Links

      def self.render(deck, font: nil)
        new(deck, font: font).render
      end

      def self.write(deck, path, font: nil)
        File.binwrite(path, render(deck, font: font))
        path
      end

      def initialize(deck, font: nil)
        raise TypeError, "deck must be a Hadar::Deck" unless deck.is_a?(Deck)

        @deck = deck
        @font = load_font(font)
        @renderer = font ? Renderer.new(font: @font.face) : FontRenderer.new(@font.face)
        @renderer.extend(Links)
      end

      def render
        document = Okab::Document.new(title: @deck.slides.first&.title, creator: "Hadar", compress: true)
        @deck.slides.each do |slide|
          ensure_glyphs!(@renderer.describe(slide))
          vector = Zaniah::Vector.record(width: WIDTH, height: HEIGHT) { @renderer.build(slide) }
          page = document.page(width: WIDTH, height: HEIGHT)
          Okab::ZaniahVector.draw(page, vector)
          link(page, vector)
          document.outline(slide.title, page: page) unless slide.title.empty?
        end
        document.render
      rescue Okab::Error, Alhena::Error, Zaniah::Error => error
        raise Error, "cannot write PDF: #{error.message}"
      end

      private

      # Areas of the page that open an address. Relative links stay text.
      def link(page, vector)
        size = 0
        vector.commands.each do |command|
          size = command.size if command.is_a?(Zaniah::Vector::GlyphRun)
          next unless command.is_a?(Zaniah::Vector::Underline) && (address = @renderer.links[command.color])
          next unless address.match?(%r{\A(?:https?://[^/\s]|mailto:\S)}i)

          point = command.transform.apply(Zaniah::Point.new(command.x, command.y))
          page.link([point.x, HEIGHT - point.y - size * 0.2, command.width, size * 1.2], uri: address)
        rescue ArgumentError
          next # not an address that a PDF accepts
        end
      end

      def load_font(font)
        loaded = case font
        when String then Okab::Font.load(font)
        when Okab::Font then font
        when Alhena::Font then Okab::Font.new(font)
        when nil
          Okab::Font.new(installed_font(@deck.theme.font.fetch("family")))
        else
          raise TypeError, "font must be a path, Okab::Font, or Alhena::Font"
        end
        loaded
      rescue Okab::Error, Alhena::Error, Zaniah::Error => error
        raise Error, "cannot load PDF font: #{error.message}"
      end

      # The font of the theme, or else one that has every character of the deck.
      def installed_font(family)
        db = Zaniah::TextSystem::FontDB.new
        renderer = Renderer.new
        text = @deck.slides.flat_map { |slide| texts(renderer.describe(slide)) }.join.each_char.uniq.join
        font = Renderer.find_font(db, family)
        [font].lazy.chain(FALLBACKS.lazy.map { |name| db.find(family: name) }).find { |candidate| !FontRenderer.missing_glyph(candidate, text) } || font
      end

      def texts(node)
        own = node.type == :table ? node.props.fetch(:rows).flatten : [node.props[:text]].compact
        own + node.children.flat_map { |child| texts(child) }
      end

      def ensure_glyphs!(node)
        texts(node).each do |text|
          missing = FontRenderer.missing_glyph(@font.face, text)
          raise Error, "PDF font does not contain U+#{missing.to_s(16).upcase}; provide a font that covers the deck text" if missing
        end
      end
    end
  end
end
