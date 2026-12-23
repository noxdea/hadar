# frozen_string_literal: true

require "okab/zaniah_vector"
require "zaniah/vector"

module Hadar
  module Export
    class PDF
      WIDTH, HEIGHT = 960, 540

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
      private_constant :FontRenderer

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
      end

      def render
        document = Okab::Document.new(title: @deck.slides.first&.title, creator: "Hadar")
        @deck.slides.each do |slide|
          ensure_glyphs!(@renderer.describe(slide))
          vector = Zaniah::Vector.record(width: WIDTH, height: HEIGHT) { @renderer.build(slide) }
          page = document.page(width: WIDTH, height: HEIGHT)
          Okab::ZaniahVector.draw(page, vector)
          document.outline(slide.title, page: page) unless slide.title.empty?
        end
        document.render
      rescue Okab::Error, Alhena::Error, Zaniah::Error => error
        raise Error, "cannot write PDF: #{error.message}"
      end

      private

      def load_font(font)
        loaded = case font
        when String then Okab::Font.load(font)
        when Okab::Font then font
        when Alhena::Font then Okab::Font.new(font)
        when nil
          family = @deck.theme.font.fetch("family")
          Okab::Font.new(Zaniah::TextSystem::FontDB.new.find(family: family == "sans-serif" ? nil : family))
        else
          raise TypeError, "font must be a path, Okab::Font, or Alhena::Font"
        end
        loaded
      rescue Okab::Error, Alhena::Error, Zaniah::Error => error
        raise Error, "cannot load PDF font: #{error.message}"
      end

      def ensure_glyphs!(node)
        texts = node.type == :table ? node.props.fetch(:rows).flatten : [node.props[:text]].compact
        texts.each do |text|
          missing = FontRenderer.missing_glyph(@font.face, text)
          raise Error, "PDF font does not contain U+#{missing.to_s(16).upcase}; provide a font that covers the deck text" if missing
        end
        node.children.each { |child| ensure_glyphs!(child) }
      end
    end
  end
end
