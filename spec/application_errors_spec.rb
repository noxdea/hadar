# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe Hadar::Application do
  let(:time) { [0.0] }

  def open_app(deck, text_system: nil, **options)
    app = described_class.new(deck, watch: false, clock: -> { time[0] }, **options)
    window = Zaniah::Platform.open_window(backend: :headless, width: 320, height: 200)
    window.text_system = text_system
    app.attach(main_window: window)
    window.tick
    [app, window]
  end

  def type(app, window, text, at: app.body_editor.text.bytesize)
    window.dispatcher.focus(app.body_editor.focus_handle, origin: :programmatic)
    app.body_editor.selection = Zaniah::TextSelection.new(at)
    window.input(Zaniah::Input::TextInput.new(text))
  end

  def key(window, name) = window.input(Zaniah::Input::KeyDown.new(name, false))

  def shown(window)
    window.tick
    window.text_runs.map { |run| run[2] }.join
  end

  it "accepts text that only becomes valid Markdown with the next keystroke" do
    deck = Hadar::Deck.parse("# Title\n\nLead\n")
    app, window = open_app(deck)

    type(app, window, " ")
    expect(app.body_editor.text).to eq("Lead ")
    expect(deck.document.source).to eq("# Title\n\nLead\n")
    expect(shown(window)).to include("Not saved to the slide yet")

    type(app, window, "text")
    expect(deck.document.source).to eq("# Title\n\nLead text\n")
    expect(shown(window)).not_to include("Not saved to the slide yet")
  ensure
    app&.close
    window&.close
  end

  it "draws an editor whose text contains inline code" do
    app, window = open_app(Hadar::Deck.parse("# Title\n\nRun `code` now\n"),
      text_system: Zaniah::TextSystem::Renderer.new)

    expect(app.body_editor.runs.find { |run| run[:text] == "code" }[:font]).to eq("monospace")
    expect(shown(window)).to include("code")
  ensure
    app&.close
    window&.close
  end

  it "shows a refused save instead of leaving the event loop" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "slides.md")
      File.binwrite(path, "# Original\n")
      deck = Hadar::Deck.open(path)
      app, window = open_app(deck)
      deck.slide(0).slot(:title).replace_text("Mine")
      File.binwrite(path, "# Theirs\n")

      key(window, "ctrl-s")
      expect(app.notice).to match(/refusing to overwrite external edits/)
      expect(shown(window)).to include("refusing to overwrite")
      expect(File.read(path)).to eq("# Theirs\n")
      expect(deck.document.source).to eq("# Mine\n")

      File.binwrite(path, "# Original\n")
      key(window, "ctrl-s")
      expect(app.notice).to be_nil
      expect(File.read(path)).to eq("# Mine\n")
    ensure
      app&.close
      window&.close
    end
  end

  it "keeps running and retries when an external edit cannot be loaded" do
    deck = Hadar::Deck.parse("# Title\n")
    app, window = open_app(deck)
    polls = 0
    watcher = instance_double(Hadar::DeckWatcher, close: nil)
    allow(watcher).to receive(:poll) do
      polls += 1
      raise ArgumentError, "unknown slide layout: \"unknown\"" if polls == 1

      true
    end
    app.instance_variable_set(:@watcher, watcher)

    expect(app.tick).to be(false)
    expect(app.notice).to eq("unknown slide layout: \"unknown\"")
    app.tick
    expect(polls).to eq(1)

    time[0] = 1.0
    expect(app.tick).to be(true)
    expect(app.notice).to be_nil
  ensure
    app&.close
    window&.close
  end

  it "stays usable when a slide refers to a missing image" do
    app, window = open_app(Hadar::Deck.parse("# One\n\nText\n\n![x](missing.png)\n\n---\n\n# Two\n"))

    expect(shown(window)).to include("cannot be rendered", "image file not found: missing.png")
    expect(app.next_slide.title).to eq("Two")
  ensure
    app&.close
    window&.close
  end

  it "redraws a presentation when its clock advances, not on every tick" do
    app, window = open_app(Hadar::Deck.parse("# One\n"))
    app.start_presentation
    window.tick
    app.tick
    allow(window).to receive(:request_frame).and_call_original

    time[0] = 0.5
    3.times { app.tick }
    expect(window).not_to have_received(:request_frame)
    time[0] = 1.2
    3.times { app.tick }
    expect(window).to have_received(:request_frame).once
  ensure
    app&.close
    window&.close
  end
end
