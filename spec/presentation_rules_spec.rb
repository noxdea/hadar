# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe "presentation rules" do
  let(:deck) { Hadar::Deck.parse("# One\n\n<!-- notes: say it -->\n\n---\n\n# Two\n") }
  let(:empty) { Hadar::Deck.parse("---\n") }

  def texts(element) = [element].flat_map { |entry| [entry, *entry.children] }.filter_map { |entry| entry.instance_variable_get(:@text) }

  describe Hadar::Presenter do
    it "keeps the time and the place of a presentation" do
      time = 100.0
      presenter = described_class.new(deck, clock: -> { time })
      expect([presenter.started?, presenter.elapsed_seconds, presenter.elapsed_text, presenter.current_index, presenter.notes, presenter.next_slide.title]).to eq([false, 0.0, "0:00", 0, "say it", "Two"])
      time = 5.0
      expect(presenter.start(index: 1)).to equal(presenter)
      {5.0 => "0:00", 14.9 => "0:09", 65.0 => "1:00", 3605.5 => "60:00", 4.0 => "0:00"}.each { |now, text| time = now; expect(presenter.elapsed_text).to eq(text) }
      expect([presenter.started_at, presenter.current_slide.title, presenter.next_slide, presenter.notes]).to eq([5.0, "Two", nil, nil])
      expect([presenter.go_to(0).current_index, presenter.started?, presenter.stop.started?]).to eq([0, true, false])
      {-1 => "slide index is outside the deck", 2 => "slide index is outside the deck", nil => "slide index is outside the deck"}.each { |index, message| [:go_to, :start].each { |name| expect { name == :start ? presenter.start(index: index) : presenter.go_to(index) }.to raise_error(IndexError, message) } }

      presenter.start(index: 1)
      deck.delete_slide(1)
      expect([presenter.reconcile!.current_index, presenter.started?]).to eq([0, true])
    end

    it "shows an empty deck and refuses what is not one" do
      presenter = described_class.new(empty)
      expect([presenter.current_index, presenter.current_slide, presenter.next_slide, presenter.notes, presenter.reconcile!.current_index]).to all(be_nil)
      expect(presenter.slide_view).to be_a(Zaniah::UI::Label)
      expect { presenter.start }.to raise_error(IndexError, "cannot start a presentation without slides")
      expect { described_class.new("x") }.to raise_error(TypeError, "deck must be a Hadar::Deck")
      expect { described_class.new(deck, renderer: 1) }.to raise_error(TypeError, "renderer must respond to build")
      expect { described_class.new(deck, clock: 1) }.to raise_error(TypeError, "clock must be callable")
      empty.insert_slide("# T")
      presenter.reconcile!.start
      empty.undo
      expect([presenter.reconcile!.current_index, presenter.started?]).to eq([nil, false])
    end
  end

  describe Hadar::SlideList do
    it "refuses what it cannot show" do
      {
        -> { described_class.new(1) } => [TypeError, "deck must be a Hadar::Deck"], -> { described_class.new(deck, renderer: 1) } => [TypeError, "renderer must respond to build"],
        -> { described_class.new(deck, on_select: 1) } => [TypeError, "on_select must be callable"], -> { described_class.new(deck, selected: 2) } => [IndexError, "slide index is outside the deck"],
        -> { described_class.new(deck, row_height: 0) } => [ArgumentError, "row_height must be finite and positive"], -> { described_class.new(deck, row_height: Float::INFINITY) } => [ArgumentError, "row_height must be finite and positive"],
        -> { described_class.new(deck).build(width: 1, height: "1") } => [ArgumentError, "list width and height must be finite and positive"], -> { described_class.new(deck).build(width: Float::NAN, height: 1) } => [ArgumentError, "list width and height must be finite and positive"]
      }.each { |call, (type, message)| expect(&call).to raise_error(type, message) }
      selected = []
      list = described_class.new(deck, on_select: ->(slide, index) { selected << [slide.title, index] })
      expect([list.selected_index, list.select(1).title, list.selected_index, selected]).to eq([nil, "Two", 1, [["Two", 1]]])
      expect(described_class.new(deck).select(0).title).to eq("One")
    end
  end

  describe Hadar::DeckWatcher do
    it "reloads a changed deck until it is closed" do
      watcher = instance_double("watcher", close: nil)
      timeouts = []
      allow(watcher).to receive(:poll) { |timeout:| timeouts << timeout; [] }
      Dir.mktmpdir do |directory|
        path = File.join(directory, "deck.md")
        File.binwrite(path, "# One\n")
        opened = Hadar::Deck.open(path)
        expect(Zaniah::Platform).to receive(:watch).with(opened.source_path, latency: 0.5).and_return(watcher)
        reloaded = []
        watching = opened.watch(latency: 0.5, on_reload: ->(found) { reloaded << found })
        expect([watching.deck, watching.poll, watching.poll(timeout: 2)]).to eq([opened, false, false])
        File.binwrite(path, "# Longer\n")
        expect([watching.poll, reloaded, opened.slide(0).title, timeouts]).to eq([true, [opened], "Longer", [0, 2, 0]])
        2.times { watching.close }
        File.binwrite(path, "# Even longer\n")
        expect([watching.poll, opened.slide(0).title]).to eq([false, "Longer"])
        expect(watcher).to have_received(:close).once

        allow(Zaniah::Platform).to receive(:watch).and_return(watcher)
        expect(opened.watch.poll).to be(true)
        expect { opened.watch(on_reload: 1) }.to raise_error(TypeError, "on_reload must be callable")
      end
      expect { described_class.new(1) }.to raise_error(TypeError, "deck must be a Hadar::Deck")
    end
  end

  describe Hadar::Export::PNGSequence do
    it "writes every frame or none" do
      Dir.mktmpdir do |directory|
        directory = File.realpath(directory)
        write = ->(**options) { described_class.write(deck, directory, width: 20, height: 10, **options) }
        links = 0
        allow(File).to receive(:link).and_wrap_original { |original, *paths| (links += 1) == 2 ? raise(Errno::ENOSPC) : original.call(*paths) }
        expect(&write).to raise_error(Hadar::Error, /\Acannot write PNG sequence: No space/)
        expect(Dir.children(directory)).to be_empty
        expect(write.call).to eq(%w[slide-001.png slide-002.png].map { |name| File.join(directory, name) })
        expect(Dir.children(directory)).to contain_exactly("slide-001.png", "slide-002.png")
        File.unlink(File.join(directory, "slide-001.png"))
        expect(&write).to raise_error(Hadar::Error, "PNG sequence output already exists: slide-002.png")
        expect(File.binread(File.join(directory, "slide-002.png")).unpack("x16NN")).to eq([20, 10])
        nested = File.join(directory, "a", "b")
        expect(described_class.write(deck, nested, width: 1, height: 1).length).to eq(2)
      end
      {
        -> { described_class.write(1, "x") } => [TypeError, "deck must be a Hadar::Deck"], -> { described_class.write(empty, "x") } => [Hadar::Error, "cannot export an empty deck"], -> { described_class.write(deck, "x", renderer: 1) } => [TypeError, "renderer must respond to build"],
        -> { described_class.write(deck, "") } => [ArgumentError, "directory must be a nonempty path"], -> { described_class.write(deck, nil) } => [ArgumentError, "directory must be a nonempty path"], -> { described_class.write(deck, File.join(__FILE__, "x")) } => [Hadar::Error, /\Acannot write PNG sequence/],
        -> { described_class.write(deck, "x", width: 8_000, height: 4_001) } => [ArgumentError, "PNG dimensions must be positive integers totaling at most 32000000 pixels"], -> { described_class.write(deck, "x", width: 0) } => [ArgumentError, /positive integers/], -> { described_class.write(deck, "x", height: 1.5) } => [ArgumentError, /positive integers/]
      }.each { |call, (type, message)| expect(&call).to raise_error(type, message) }
    end
  end

  describe Hadar::Export::APNG do
    it "writes a new file with its own mode and leaves the others alone" do
      Dir.mktmpdir do |directory|
        path, link = %w[deck.apng link.apng].map { |name| File.join(directory, name) }
        size = {width: 2, height: 1}
        expect(described_class.write(deck, path, **size)).to eq(path)
        bytes = File.binread(path)
        expect { described_class.write(deck, path, **size) }.to raise_error(Hadar::Error, "APNG target already exists; pass overwrite: true to replace it")
        unless Gem.win_platform?
          expect(File.stat(path).mode & 0o777).to eq(0o666 & ~File.umask)
          File.chmod(0o600, path)
        end
        described_class.write(deck, path, overwrite: true, loop: 3, **size)
        expect(File.binread(path)).not_to eq(bytes)
        expect(Dir.children(directory)).to eq(["deck.apng"])
        unless Gem.win_platform?
          expect(File.stat(path).mode & 0o777).to eq(0o600)
          File.symlink(path, link)
          expect { described_class.write(deck, link, overwrite: true, **size) }.to raise_error(Hadar::Error, "refusing to write through a symbolic link")
        end
        expect { described_class.write(deck, directory, overwrite: true, **size) }.to raise_error(Hadar::Error, "APNG target must be a regular file")
        expect { described_class.write(deck, File.join(directory, "none", "x"), **size) }.to raise_error(Hadar::Error, /\Acannot write APNG: /)
      end
      {
        -> { described_class.render(1) } => [TypeError, "deck must be a Hadar::Deck"], -> { described_class.render(empty) } => [Hadar::Error, "cannot export an empty deck"], -> { described_class.render(deck, renderer: 1) } => [TypeError, "renderer must respond to build"],
        -> { described_class.render(deck, duration_ms: 65_536_000) } => [ArgumentError, "duration_ms exceeds the APNG frame-delay limit"], -> { described_class.render(deck, duration_ms: 65_537) } => [ArgumentError, "duration_ms exceeds the APNG frame-delay limit"], -> { described_class.render(deck, loop: -1) } => [ArgumentError, "loop must be a non-negative Integer"],
        -> { described_class.write(deck, 1) } => [TypeError, "path must be a String"], -> { described_class.write(deck, "") } => [ArgumentError, "path must not be empty or contain NUL"], -> { described_class.write(deck, "a\0") } => [ArgumentError, "path must not be empty or contain NUL"], -> { described_class.write(deck, "a", overwrite: 1) } => [TypeError, "overwrite must be true or false"]
      }.each { |call, (type, message)| expect(&call).to raise_error(type, message) }
      # The longest delays that fit: 65,535 seconds, and 65,535 thousandths.
      [65_535_000, 65_535].each { |duration| expect(described_class.render(deck, width: 1, height: 1, duration_ms: duration)).to start_with("\x89PNG".b) }
    end
  end

  describe Hadar::Renderer do
    # A description as nested arrays: the type, the texts or settings that matter, and the children.
    def outline(node)
      detail = case node.type
      when :text then [node.props[:text], node.props[:size], node.props[:color], *node.props[:indent]]
      when :placed then node.props.values_at(:x, :y, :width, :height)
      when :table then node.props.values_at(:rows, :alignments)
      when :code_token then [node.props[:text], node.props[:color]]
      when :stack, :columns then [node.props[:gap]]
      else []
      end
      [node.type, *detail, *node.children.map { |child| outline(child) }]
    end

    let(:theme) do
      Hadar::Theme.new("colors" => {"background" => "#000001", "text" => "#000002", "muted" => "#000003", "accent" => "#000004"}, "font" => {"title_size" => 40, "body_size" => 20}, "spacing" => {"margin" => 50, "gap" => 10})
    end

    def describe_slide(markdown, **options) = described_class.new.describe(Hadar::Deck.parse(markdown, theme: theme).slide(0), **options)

    it "places the blocks of every layout" do
      text, muted, accent = "#000002", "#000003", "#000004"
      {
        "# T\n\n## S\n" => [[:stack, 10, [:text, "T", 40, text], [:text, "S", 20, muted]]],
        "# T\n\na\n\nb\n" => [[:text, "T", 40, text], [:text, "a", 20, text], [:text, "b", 20, text]],
        "# T\n\n::: left\nL\n:::\n\n::: right\nR\n:::\n" => [[:text, "T", 40, text], [:columns, 10, [:stack, 10, [:text, "L", 20, text]], [:stack, 10, [:text, "R", 20, text]]]],
        "> q\n\nwho\n" => [[:text, "q", 40, text], [:text, "who", 20, muted]],
        "<!-- layout: blank -->\ntext\n" => [],
        "# T\n\n- a\n  - b\n\n    1. c\n" => [[:text, "T", 40, text], [:text, "• a", 20, text], [:text, "• b", 20, text, 24.0], [:text, "1. c", 20, text, 48.0]],
        "# T\n\n| a | b | c |\n| :- | :-: | -: |\n| 1 | 2 | 3 |\n" => [[:text, "T", 40, text], [:table, [%w[a b c], %w[1 2 3]], %i[left center right]]],
        "# T\n\n```ruby\n# c\nif 1 then x end\n\n```\n" => [[:text, "T", 40, text], [:code_block, [:code_line, [:code_token, "# c", muted]],
          [:code_line, [:code_token, "if", accent], [:code_token, " ", text], [:code_token, "1", accent], [:code_token, " ", text], [:code_token, "then", accent], [:code_token, " ", text], [:code_token, "x", text], [:code_token, " ", text], [:code_token, "end", accent]],
          [:code_line, [:code_token, " ", text]]]],
        "# T\n\n```\n\ta\tb\n```\n" => [[:text, "T", 40, text], [:code_block, [:code_line, [:code_token, "    a   b", text]]]],
        "# T\n\n```\n```\n" => [[:text, "T", 40, text], [:code_block, [:code_line, [:code_token, " ", text]]]],
        "<!-- layout: freeform -->\n<!-- place: 1,2,30,40 -->\n# H\n\n<!-- place: 5,6,7,8 -->\nx\n" => [[:placed, 1.0, 2.0, 30.0, 40.0, [:text, "H", 40, text]], [:placed, 5.0, 6.0, 7.0, 8.0, [:text, "x", 20, text]]]
      }.each { |markdown, expected| expect(outline(describe_slide(markdown)).drop(1)).to eq(expected), markdown }
    end

    it "gives each run of text its style" do
      runs = ->(markdown) { describe_slide("# T\n\n#{markdown}\n").children[1].props[:runs]&.map { |run| run.except(:accent, :muted) } }
      expect(runs.call("a *b* **c** ~~d~~ `e` [f *g*](h)")).to eq([{text: "a "}, {text: "b", italic: true}, {text: " "}, {text: "c", bold: true}, {text: " "}, {text: "d", strikethrough: true}, {text: " "},
        {text: "e", code: true}, {text: " "}, {text: "f ", link: "h"}, {text: "g", link: "h", italic: true}])
      expect(runs.call("plain")).to be_nil
      table = describe_slide("# T\n\n| **a** | b |\n| - | - |\n| 1 | 2 |\n").children[1]
      expect(table.props[:cell_runs].map { |row| row&.map { |cell| cell.map { |run| run.except(:accent, :muted) } } }).to eq([[[{text: "a", bold: true}], [{text: "b"}]], nil])
      expect(describe_slide("# T\n\n| a |\n| - |\n| 1 |\n").children[1].props).not_to have_key(:cell_runs)
    end

    it "scales sizes and refuses what it cannot draw" do
      half = describe_slide("---\nfooter: F\npaginate: true\n---\n# T\n\nbody\n\n| a |\n| - |\n", scale: 0.5)
      expect([half.props.values_at(:margin, :gap), half.children[1].props[:size], half.children[2].props.values_at(:size, :padding)]).to eq([[25.0, 5.0], 10.0, [10.0, 3.0]])
      full = describe_slide("---\nfooter: F\npaginate: true\n---\n# T\n\nbody\n\n| a |\n| - |\n")
      expect([full.props.values_at(:margin, :gap), full.children[2].props[:padding]]).to eq([[50, 10], 6])
      footer = full.children.last
      expect([footer.type, footer.props[:drop], footer.children.map { |node| node.props.values_at(:text, :size, :color) }]).to eq([:footer, (50 + 12 * 1.4) / 2, [["F", 12.0, "#000003"], ["1", 12.0, "#000003"]]])
      [0, -1, Float::NAN, Float::INFINITY, "2"].each { |scale| expect { describe_slide("# T\n", scale: scale) }.to raise_error(ArgumentError, "scale must be finite and positive") }
      expect { described_class.new.describe("x") }.to raise_error(TypeError, "slide must be a Hadar::Slide")
    end
  end

  describe Hadar::Export::PDF do
    it "takes the font in any form" do
      path = File.join(Gem.loaded_specs.fetch("zaniah").gem_dir, "assets/fonts/Abel-Regular.ttf")
      font = Okab::Font.load(path)
      bytes = [path, font, font.face].map { |form| described_class.render(deck, font: form).bytesize }
      expect(bytes.uniq.length).to eq(1)
      expect(described_class.new(deck, font: font).render).to include("/Title", "/Creator")
      expect { described_class.new(deck, font: 1) }.to raise_error(TypeError, "font must be a path, Okab::Font, or Alhena::Font")
      expect { described_class.new("x") }.to raise_error(TypeError, "deck must be a Hadar::Deck")
      expect { described_class.new(deck, font: __FILE__) }.to raise_error(Hadar::Error, /\Acannot load PDF font: /)
    end
  end
end
