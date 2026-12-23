# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe "slide operations" do
  let(:source) { "---\ntheme: dark\n---\n\n# One\n\n---\n\n# Two\n\n<!-- notes: say it -->\n\n***\n\n# Three\n" }
  let(:deck) { Hadar::Deck.parse(source) }

  def titles(deck) = deck.slides.map(&:title)

  it "inserts, duplicates, moves, and deletes slides without touching the others" do
    expect(deck.insert_slide("# New\n\nBody\n", at: 1).title).to eq("New")
    expect(deck.document.source).to eq(source.sub("# Two", "# New\n\nBody\n\n---\n\n# Two"))
    expect(deck.duplicate_slide(2).notes).to eq("say it")
    expect(titles(deck)).to eq(%w[One New Two Two Three])
    expect(deck.move_slide(0, 4).title).to eq("One")
    expect(titles(deck)).to eq(%w[New Two Two Three One])

    deck.delete_slide(4)
    deck.delete_slide(0)
    deck.delete_slide(0)
    expect(titles(deck)).to eq(%w[Two Three])
    expect(deck.document.source).to eq("---\ntheme: dark\n---\n\n# Two\n\n<!-- notes: say it -->\n\n---\n\n# Three\n")
    expect(deck.theme.name).to eq("Midnight")
  end

  it "follows the deck's line endings and starts an empty deck" do
    crlf = Hadar::Deck.parse("# One\r\n\r\n---\r\n\r\n# Two\r\n")
    crlf.insert_slide("# New\n\nBody\n")
    expect(crlf.document.source).to eq("# One\r\n\r\n---\r\n\r\n# Two\r\n\r\n---\r\n\r\n# New\r\n\r\nBody\r\n")

    empty = Hadar::Deck.parse("")
    empty.insert_slide("# First")
    expect(empty.document.source).to eq("# First\n")
  end

  it "keeps a moved line of text from becoming a heading above a tight slide break" do
    tight = Hadar::Deck.parse("# One\n---\ntext\n\n---\n# Three\n")

    tight.move_slide(1, 0)
    expect(tight.slides.map { |slide| slide.nodes.map(&:type) }).to eq([[:paragraph], [:heading], [:heading]])
  end

  it "rejects content that would not be exactly one slide" do
    ["a\n\n---\n\nb", "```\nunclosed"].each do |markdown|
      expect { deck.insert_slide(markdown, at: 0) }.to raise_error(Hadar::Error, /slide break/)
    end
    expect { deck.insert_slide(" \n") }.to raise_error(ArgumentError, /blank/)
    expect { deck.move_slide(0, 3) }.to raise_error(IndexError)
    expect { Hadar::Deck.parse("# Only\n").delete_slide(0) }.to raise_error(Hadar::Error, /at least one slide/)
    expect(deck.document.source).to eq(source)
  end

  it "offers the operations and PDF export in the command palette" do
    app = Hadar::Application.new(deck, watch: false)
    window = Zaniah::Platform.open_window(backend: :headless, width: 320, height: 200)
    app.attach(main_window: window)
    window.input(Zaniah::Input::KeyDown.new("ctrl-k", false))
    run = ->(command) { app.command_palette.choose(command) }

    run.call("New slide")
    expect([app.selected_index, app.selected_slot.text]).to eq([1, "New slide"])
    run.call("Move slide down")
    expect([app.selected_index, titles(deck)]).to eq([2, ["One", "Two", "New slide", "Three"]])
    run.call("Delete slide")
    expect([app.selected_index, titles(deck)]).to eq([2, %w[One Two Three]])
    run.call("Duplicate slide")
    expect([app.selected_index, titles(deck)]).to eq([3, %w[One Two Three Three]])

    Dir.mktmpdir do |directory|
      window.define_singleton_method(:prompt_for_paths) { |**| [File.join(directory, "slides")] }
      run.call("Export PDF…")
      expect(app.notice).to be_nil
      expect(File.binread(File.join(directory, "slides.pdf"))).to start_with("%PDF-")
    end
  ensure
    app&.close
    window&.close
  end
end
