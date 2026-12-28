# frozen_string_literal: true

require "tmpdir"
require "tempfile"
require "zlib"
require "okab"
require_relative "../lib/hadar/export/pdf"

RSpec.describe Hadar::Export::PDF do
  it "writes each standard layout as a searchable PDF page and embeds local images" do
    Dir.mktmpdir do |directory|
      File.binwrite(File.join(directory, "chart.png"), png_fixture)
      source = <<~MARKDOWN
        <!-- layout: title -->
        # Cover
        ## Subtitle

        ---

        <!-- layout: title+body -->
        # Summary

        Body text.

        ---

        <!-- layout: two-column -->
        # Split

        ::: left
        Left column.
        :::

        ::: right
        Right column.
        :::

        ---

        <!-- layout: image+text -->
        # Picture

        Caption text.

        ![Chart](chart.png)

        ---

        <!-- layout: full-bleed-image -->
        ![Chart](chart.png)

        ---

        <!-- layout: quote -->
        > Quoted text.

        Attribution.

        ---

        <!-- layout: code -->
        # Example

        ```ruby
        puts :ok
        ```

        ---

        <!-- layout: blank -->
      MARKDOWN
      path = File.join(directory, "slides.md")
      File.binwrite(path, source)
      deck = Hadar::Deck.open(path)
      pdf = described_class.render(deck)

      expect(deck.slides.map(&:layout)).to eq(%i[title title_body two_column image_text full_bleed_image quote code blank])
      expect(pdf.scan("/Type /Page ").length).to eq(8)
      expect(pdf.scan("/Subtype /Image").length).to eq(2)
      expect(pdf).to start_with("%PDF-1.7\n".b)
      Tempfile.create(["hadar", ".pdf"]) do |file|
        file.binmode
        file.write(pdf)
        file.flush
        if system("qpdf", "--version", out: File::NULL, err: File::NULL)
          expect(system("qpdf", "--check", file.path, out: File::NULL, err: File::NULL)).to be(true)
        end
        if system("pdftotext", "-v", out: File::NULL, err: File::NULL)
          extracted = IO.popen(["pdftotext", file.path, "-"], &:read)
          %w[Cover Subtitle Summary Body Split Left Right Picture Caption Quoted Attribution Example puts].each do |text|
            expect(extracted).to include(text)
          end
        end
      end
    end
  end

  it "supports Japanese extraction when given a font that contains Japanese glyphs" do
    font = ENV["HADAR_TEST_FONT"] || ENV["OKAB_TEST_FONT"]
    skip "Set HADAR_TEST_FONT to a Japanese TrueType font and install pdftotext" unless
      font && system("pdftotext", "-v", out: File::NULL, err: File::NULL)

    deck = Hadar::Deck.parse("# 四半期報告\n\n本文です。\n")
    Dir.mktmpdir do |directory|
      path = File.join(directory, "slides.pdf")
      described_class.write(deck, path, font: font)
      extracted = IO.popen(["pdftotext", path, "-"], &:read)

      expect(extracted).to include("四半期報告", "本文です。")
    end
  end

  it "embeds an OpenType font with CFF outlines" do
    font = ENV["HADAR_TEST_CFF_FONT"]
    skip "Set HADAR_TEST_CFF_FONT to an OpenType font with CFF outlines and install pdftotext" unless
      font && system("pdftotext", "-v", out: File::NULL, err: File::NULL)

    Dir.mktmpdir do |directory|
      path = File.join(directory, "slides.pdf")
      described_class.write(Hadar::Deck.parse("# Outline\n\nBody **bold**\n"), path, font: font)
      expect(File.binread(path)).to include("/FontFile3")
      expect(IO.popen(["pdftotext", path, "-"], &:read)).to include("Outline", "Body bold")
    end
  end

  it "opens the links of a slide" do
    deck = Hadar::Deck.parse("# Links\n\nSee [the *site*](https://example.com/a), ~~[old](https://example.com/old)~~, [here](notes.md), and [me](mailto:me@example.com).\n\n---\n\n- <https://example.com/b>\n- [bad](https://)\n")
    [nil, File.join(Gem.loaded_specs.fetch("zaniah").gem_dir, "assets/fonts/Abel-Regular.ttf")].each do |font|
      pdf = described_class.render(deck, font: font)
      expect(pdf.scan(%r{/URI \((.*?)\)}).flatten.uniq).to eq(%w[https://example.com/a https://example.com/old mailto:me@example.com https://example.com/b])
      pdf.scan(%r{/Rect \[(.*?)\]}).flatten.each do |rect|
        left, bottom, right, top = rect.split.map(&:to_f)
        expect([left, 960 - right, bottom, 540 - top, right - left, top - bottom]).to all(be > 0)
      end
    end
  end

  it "chooses an installed font that has every character of the deck" do
    abel = Alhena::Font.open(File.join(Gem.loaded_specs.fetch("zaniah").gem_dir, "assets/fonts/Abel-Regular.ttf"))
    wide = Zaniah::TextSystem::FontDB.new.find
    skip "needs a font with an arrow" if wide.glyph_id("→".ord).zero?

    allow(Hadar::Renderer).to receive(:find_font).and_return(abel)
    allow_any_instance_of(Zaniah::TextSystem::FontDB).to receive(:find).and_return(wide)
    expect(described_class.new(Hadar::Deck.parse("# Plain\n")).instance_variable_get(:@font).face).to equal(abel)
    expect(described_class.new(Hadar::Deck.parse("# Go → there\n")).instance_variable_get(:@font).face).to equal(wide)
  end

  it "reports a font that cannot be embedded as its own error" do
    allow_any_instance_of(Okab::Document).to receive(:render).and_raise(Alhena::UnsupportedFont, "CFF2")

    expect { described_class.render(Hadar::Deck.parse("# Title\n")) }
      .to raise_error(Hadar::Error, "cannot write PDF: CFF2")
  end

  it "checks table cells against the font like other text" do
    font = File.join(Gem.loaded_specs.fetch("zaniah").gem_dir, "assets/fonts/Abel-Regular.ttf")
    deck = Hadar::Deck.parse("# Table\n\n| Name | 日本 |\n| --- | --- |\n| a | b |\n")

    expect { described_class.render(deck, font: font) }.to raise_error(Hadar::Error, /does not contain U\+65E5/)
  end

  it "rejects a font that cannot render the deck instead of emitting missing glyphs" do
    deck = Hadar::Deck.parse("# unsupported \u{10FFFF}\n")

    expect { described_class.render(deck) }
      .to raise_error(Hadar::Error, /does not contain U\+/)
  end

  it "matches the PNG slide layout when PDF rasterization is available" do
    skip "pdftoppm is unavailable" unless system("pdftoppm", "-v", out: File::NULL, err: File::NULL)

    deck = Hadar::Deck.parse("# Visual match\n\nThe same slide tree.\n")
    Dir.mktmpdir do |directory|
      pdf_path = File.join(directory, "slide.pdf")
      File.binwrite(pdf_path, described_class.render(deck))
      png_path = Hadar::Export::PNGSequence.write(deck, directory,
        width: described_class::WIDTH, height: described_class::HEIGHT).first
      prefix = File.join(directory, "pdf")
      expect(system("pdftoppm", "-f", "1", "-l", "1", "-singlefile", "-r", "72",
        "-png", pdf_path, prefix, out: File::NULL, err: File::NULL)).to be(true)

      expected = Zaniah::PNG.decode(File.binread(png_path))
      actual = Zaniah::PNG.decode(File.binread("#{prefix}.png"))
      expect(actual.first(2)).to eq(expected.first(2))
      difference = expected.last.bytes.zip(actual.last.bytes).sum { |left, right| (left - right).abs }
      expect(difference.fdiv(expected.last.bytesize * 255)).to be < 0.005
    end
  end

  def png_fixture
    chunk = ->(type, data) { [data.bytesize].pack("N") + type + data + [Zlib.crc32(type + data)].pack("N") }
    header = [1, 1, 8, 6, 0, 0, 0].pack("NNC5")
    pixels = Zlib::Deflate.deflate("\x00\xff\x00\x00\xff".b)
    "\x89PNG\r\n\x1a\n".b + chunk.call("IHDR", header) + chunk.call("IDAT", pixels) + chunk.call("IEND", "".b)
  end
end
