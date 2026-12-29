# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe Hadar::Application do
  # Loading the fonts takes most of the time that a window needs.
  before(:all) { @text_system = Zaniah::TextSystem::Renderer.new }

  def open_window(width: 640, height: 480) = Zaniah::Platform::Headless::Window.new(width: width, height: height).tap { |window| window.text_system = @text_system }

  def mount(deck, **options)
    app = described_class.new(deck.is_a?(String) ? Hadar::Deck.parse(deck) : deck, watch: false, **options)
    window = open_window
    app.attach(main_window: window)
    window.tick
    yield app, window
  ensure
    app&.close
    window&.close
  end

  def entries(window) = [].tap { |found| window.accessibility_tree.find { |entry, _path| found << entry; false } }
  def labels(window) = entries(window).select { |entry| entry.role == :text }.map(&:label)
  def values(window) = entries(window).select { |entry| %i[combobox textbox].include?(entry.role) }.to_h { |entry| [entry.label, entry.value] }

  def press(window, label, role: :button)
    entry = entries(window).find { |candidate| candidate.role == role && candidate.label == label } || raise("no #{role} #{label.inspect}")
    expect(Zaniah::Accessibility.perform(window, entry, :press)).to be(true)
    window.tick
  end

  def click(window, x, y)
    point = Zaniah::Point.new(x, y)
    window.input(Zaniah::Input::MouseDown.new(point, :left, [], 1))
    window.input(Zaniah::Input::MouseUp.new(point, :left, []))
    window.tick
  end

  def choose(window, box, option)
    items = nil
    window.define_singleton_method(:context_menu) { |found, **| items = found }
    press(window, box, role: :combobox)
    items.assoc(option).last.call
    window.tick
  end

  def fill(window, label, text)
    entry = entries(window).find { |candidate| candidate.role == :textbox && label === candidate.label }
    click(window, entry.bounds.x + 20, entry.bounds.y + entry.bounds.height - 15)
    window.input(Zaniah::Input::KeyDown.new(RUBY_PLATFORM.include?("darwin") ? "cmd-a" : "ctrl-a", false))
    window.input(Zaniah::Input::TextInput.new(text))
    window.tick
  end

  def key(window, name, held: false) = window.input(Zaniah::Input::KeyDown.new(name, held))

  let(:three) { "# One\n\nfirst\n\n---\n\n# Two\n\nsecond\n\n---\n\n# Three\n\nthird\n" }

  it "names what is wrong with an argument" do
    mount(three) do |app, _window|
      {
        -> { described_class.new("x") } => [TypeError, "deck must be a Hadar::Deck"],
        -> { described_class.new(app.deck, watch: nil) } => [TypeError, "watch must be true or false"],
        -> { described_class.new(app.deck, keymap: {}) } => [TypeError, "keymap must be a Zaniah::Input::Keymap or nil"],
        -> { app.attach(main_window: Object.new) } => [TypeError, "window must support drawing, input, ticking, closing, and frame requests"],
        -> { app.select_slide(3) } => [IndexError, "slide index is outside the deck"], -> { app.select_slide(-1) } => [IndexError, "slide index is outside the deck"], -> { app.select_slide("0") } => [IndexError, "slide index is outside the deck"],
        -> { app.move_slide(1.0) } => [TypeError, "offset must be an Integer"],
        -> { app.select_slot(1) } => [TypeError, "slot name must be a String or Symbol"], -> { app.select_slot("image") } => [IndexError, "slot is not available on this slide: image"],
        -> { app.select_table_cell(table: 0, row: 0, column: 0) } => [IndexError, "table index is outside the slot"],
        -> { app.insert_or_replace_selected_image("x.png") } => [Hadar::Error, "select the image slot first"],
        -> { app.fullscreen?(window: :other) } => [ArgumentError, "window must be :main or :presenter"], -> { app.fullscreen? } => [Hadar::Error, "presenter window is not attached"], -> { app.toggle_fullscreen } => [Hadar::Error, "presenter window is not attached"],
        -> { app.start_presentation(index: 3) } => [IndexError, "slide index is outside the deck"]
      }.each { |call, (type, message)| expect(&call).to raise_error(type, message) }
      expect([app.selected_index, app.selected_slot_name, app.presenter.started?]).to eq([0, :body, false])
    end
  end

  it "stays usable without slides" do
    mount("---\n") do |app, window|
      expect(labels(window)).to include("No slides", "No slots")
      expect([app.next_slide, app.previous_slide, app.first_slide, app.last_slide, app.undo, app.redo, app.selected_slot]).to all(be_nil)
      [-> { app.select_slot(:body) }, -> { app.duplicate_slide }, -> { app.delete_slide }, -> { app.move_slide(1) }].each { |call| expect(&call).to raise_error(Hadar::Error, "there is no selected slide") }
      [-> { app.select_table_cell(table: 0, row: 0, column: 0) }, -> { app.select_code_block(0) }, -> { app.insert_or_replace_selected_image("x") }, -> { app.replace_selected_table_cell("x") }, -> { app.replace_selected_code("x") }]
        .each { |call| expect(&call).to raise_error(Hadar::Error, "there is no selected slot") }
      expect { app.start_presentation }.to raise_error(IndexError, "cannot start a presentation without slides")
      key(window, "p")
      expect(app.presenter).not_to be_started
      expect(app.insert_slide.title).to eq("New slide")
    end
  end

  it "answers every key of the default keymap" do
    mount(three) do |app, window|
      app.select_slide(1)
      app.first_slide
      {"right" => 1, "pagedown" => 2, "space" => 2, "left" => 1, "pageup" => 0, "end" => 2, "home" => 0, "f9" => 0}.each do |name, index|
        key(window, name)
        expect(app.selected_index).to eq(index), name
      end
      key(window, "right", held: true)
      expect(app.selected_index).to eq(0)
      %w[p f5].each { |name| expect(2.times.map { key(window, name); app.presenter.started? }).to eq([true, false]) }
      expect(2.times.map { key(window, "f11"); [app.fullscreen?(window: :main), window.fullscreen?] }).to eq([[true, true], [false, false]])
      %w[ctrl-k cmd-k].each { |name| expect(2.times.map { key(window, name); app.command_palette.open? }).to eq([true, false]) }
      app.duplicate_slide
      %w[ctrl-z cmd-shift-z cmd-z ctrl-y ctrl-z ctrl-shift-z].each_with_index { |name, index| key(window, name); expect(app.deck.length).to eq(index.even? ? 3 : 4), name }
      %w[ctrl-s cmd-s].each { |name| key(window, name); expect(app.notice).to eq("no save path; open a file or pass a path") }

      # Escape closes the palette first, then the presentation and its fullscreen window.
      key(window, "p")
      key(window, "f11")
      key(window, "ctrl-k")
      expect(3.times.map { key(window, "esc"); [app.command_palette.open?, app.presenter.started?, window.fullscreen?] }).to eq([[false, true, true], [false, false, false], [false, false, false]])

      window.tick
      window.dispatcher.focus(app.body_editor.focus_handle, origin: :programmatic)
      index = app.selected_index
      %w[left home p].each { |name| key(window, name) }
      expect([app.selected_index, app.presenter.started?]).to eq([index, false])
    end
  end

  it "offers each command in the palette" do
    mount(three) do |app, window|
      key(window, "ctrl-k")
      run = lambda do |command|
        app.command_palette.choose(command)
        [app.selected_index, app.deck.slides.map(&:title).join(" ")]
      end
      expect({"Next slide" => 1, "Last slide" => 2, "Previous slide" => 1, "First slide" => 0}.map { |command, index| run.call(command)[0] == index }).to all(be(true))
      expect(run.call("Move slide down")).to eq([1, "Two One Three"])
      expect(run.call("Move slide up")).to eq([0, "One Two Three"])
      expect(run.call("Move slide up")).to eq([0, "One Two Three"])
      expect(run.call("Delete slide")).to eq([0, "Two Three"])
      expect(run.call("Undo")).to eq([0, "One Two Three"])
      expect(run.call("Redo")).to eq([0, "Two Three"])
      expect(2.times.map { run.call("Toggle presentation"); app.presenter.started? }).to eq([true, false])
      expect(2.times.map { run.call("Toggle fullscreen"); window.fullscreen? }).to eq([true, false])
      {
        "Save" => "no save path; open a file or pass a path", "Export PDF…" => "this window backend cannot choose a file; call export_pdf(path)",
        "Export APNG…" => "this window backend cannot choose a file; call export_apng(path)", "Export PNG sequence…" => "this window backend cannot choose a directory; call export_png_sequence(directory)"
      }.each { |command, notice| run.call(command); expect(app.notice).to eq(notice) }
      window.tick
      expect(labels(window)).to include(app.notice)

      Dir.mktmpdir do |directory|
        app.delete_slide
        answer, asked = nil, []
        window.define_singleton_method(:prompt_for_paths) { |**options| asked << options; [answer] }
        [nil, ""].each { |nothing| answer = nothing; ["Export PDF…", "Export APNG…", "Export PNG sequence…"].each { |command| run.call(command) } }
        expect([app.notice, Dir.children(directory)]).to eq([nil, []])
        expect(asked.uniq).to eq([{save: true}, {directories: true}])
        allow(app).to receive(:export_apng) { |path, **options| asked << [path, options] }
        {"a" => "a.apng", "b.png" => "b.png"}.each { |given, path| answer = File.join(directory, given); run.call("Export APNG…"); expect(asked.last).to eq([File.join(directory, path), {overwrite: true}]) }
        answer = directory
        run.call("Export PNG sequence…")
        expect([app.notice, Dir.children(directory)]).to eq([nil, ["slide-001.png"]])
      end
    end
  end

  it "searches and runs a command from the open palette" do
    mount(three) do |app, window|
      key(window, "ctrl-k")
      window.tick
      expect(app.command_palette.matches.length).to eq(17)
      expect(window.dispatcher.focused.context).to include(in_text_field: true)
      "last".each_char { |character| window.input(Zaniah::Input::TextInput.new(character)); window.tick }
      key(window, "end")
      expect(app.selected_index).to eq(0)
      expect([app.command_palette.query, app.command_palette.matches.first.candidate]).to eq(["last", "Last slide"])
      window.request_frame
      window.tick
      dialog = entries(window).find { |entry| entry.role == :dialog }
      expect([dialog.label, dialog.children.map { |child| [child.role, child.label, child.value] }]).to eq(["Command palette", [[:searchbox, "Search commands", "last"], [:list, nil, nil]]])
      expect(dialog.children[1].children.map(&:label)).to eq(app.command_palette.matches.map(&:candidate))
      expect(app.command_palette.tui_cells.lines(chomp: true)).to eq(["> last", *app.command_palette.matches.map(&:candidate)])
      app.command_palette.choose("Last slide")
      expect([app.selected_index, app.command_palette.open?]).to eq([2, false])
    end
  end

  it "edits any cell of any table and any code block of a slot" do
    source = "# T\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\n| c |\n| - |\n\nx\n\n```ruby\none\n```\n\n```\ntwo\n```\n"
    mount(source) do |app, window|
      expect(values(window)).to eq("Table" => "Table 1", "Row" => "Row 2", "Column" => "Column 1", "Cell text" => "1", "Code block" => "Block 1", "ruby code editor" => "one\n")
      choose(window, "Column", "Column 2")
      expect(values(window)["Cell text"]).to eq("2")
      choose(window, "Row", "Row 1")
      expect(values(window)).to include("Row" => "Row 1", "Column" => "Column 2", "Cell text" => "b")
      fill(window, "Cell text", "B")
      press(window, "Apply cell")
      expect(app.deck.document.source).to eq(source.sub("| b |", "| B |"))
      expect(values(window)).to include("Row" => "Row 1", "Column" => "Column 2", "Cell text" => "B")
      choose(window, "Table", "Table 2")
      expect(values(window)).to include("Table" => "Table 2", "Row" => "Row 1", "Column" => "Column 1", "Cell text" => "c")
      press(window, "Apply cell")

      # A draft in one editor survives an edit in another.
      choose(window, "Code block", "Block 2")
      code = -> { values(window).find { |label, _value| label.end_with?("code editor") || label == "Code editor" }&.last }
      expect(code.call).to eq("two\n")
      fill(window, /code editor\z/i, "TWO\n")
      app.replace_selected_table_cell("C")
      window.tick
      expect(code.call).to eq("TWO\n")
      press(window, "Apply code")
      expect(app.deck.document.source).to eq(source.sub("| b |", "| B |").sub("| c |", "| C |").sub("two", "TWO"))

      expect(app.select_code_block(0).attributes[:info]).to eq("ruby")
      expect { app.select_code_block(2) }.to raise_error(IndexError)
      expect(app.replace_selected_code("1\n").text).to include("1\n")
    end
  end

  it "gives the controls of a table their full height above a code editor" do
    table = "# T\n\n| a |\n| - |\n| 1 |\n"
    heights = ["", "\n```\nx\n```\n"].map do |code|
      mount(table + code) { |_app, window| entries(window).filter_map { |entry| entry.bounds.height if ["Table", "Row", "Column", "Cell text", "Apply cell"].include?(entry.label) } }
    end
    expect(heights[1].length).to eq(5)
    expect(heights[1]).to eq(heights[0])
  end

  it "says what the editor of a slot can do" do
    {
      "# T\n\n~~gone~~\n" => "Editing unavailable: strikethrough has no Zaniah rich-text style",
      "# T\n\n<div>x</div>\n" => "Editing unavailable: html_block slots are not supported by rich-text editing",
      "<!-- layout: title+body -->\n# T\n" => "Editing unavailable: the body slot is empty",
      "<!-- layout: blank -->\n" => "Editing unavailable: this slide has no editable slots",
      "<!-- layout: full-bleed-image -->\n# T\n" => "No image selected",
      "<!-- layout: full-bleed-image -->\n![a](a.png)\n" => "Image: a.png",
      "<!-- layout: full-bleed-image -->\n![a](a.png) ![b](b.png)\n" => "This image slot contains multiple images and cannot be edited safely."
    }.each { |source, label| mount(source) { |_app, window| expect(labels(window)).to include(label), source } }
  end

  it "changes the image of a slot through a prompt" do
    mount("<!-- layout: full-bleed-image -->\n# T\n") do |app, window|
      press(window, "Insert image…")
      expect(labels(window)).to include("Editing unavailable: this window backend cannot choose an image file")
      answer = nil
      window.define_singleton_method(:prompt_for_paths) { [answer] }
      source = app.deck.document.source
      [nil, ""].each { |nothing| answer = nothing; press(window, "Insert image…"); expect(app.deck.document.source).to eq(source) }
      answer = "a.png"
      press(window, "Insert image…")
      expect([app.selected_slot.image_path, labels(window).include?("Editing unavailable: this window backend cannot choose an image file")]).to eq(["a.png", false])
      answer = File.expand_path("b.png")
      press(window, "Replace image…")
      expect(labels(window)).to include("Editing unavailable: absolute image paths require an opened deck")
      expect(app.insert_or_replace_selected_image("b.png").image_path).to eq("b.png")
    end
  end

  it "keeps the caret at the same text when the file changes" do
    allow(Zaniah::Platform).to receive(:watch).and_return(instance_double("watcher", poll: [], close: nil))
    Dir.mktmpdir do |directory|
      path = File.join(directory, "deck.md")
      {
        ["one two", 2, "one X two"] => 2, ["one two", 4, "one X two"] => nil, ["one two", 5, "one X two"] => 7,
        ["one two", 4, "one TWO"] => 4, ["one two", 5, "one TWO"] => nil, ["one two", 7, "one TWO"] => 7, ["one two", 3, "X two"] => 1,
        ["é日 x", 5, "é本日 x"] => 8, ["one two", 3, "one two"] => 3,
        ["one two", 0...3, "one X two"] => 0...3, ["one two", 4...7, "one X two"] => 6...9, ["one two", 2...5, "one X two"] => nil, ["one two", 4...7, "one TWO"] => nil
      }.each do |(old, position, new), expected|
        File.binwrite(path, "# T\n\n#{old}\n")
        app = described_class.new(Hadar::Deck.open(path), clock: -> { 0.0 })
        window = open_window(width: 200, height: 100)
        app.attach(main_window: window)
        window.tick
        window.dispatcher.focus(app.body_editor.focus_handle, origin: :programmatic)
        app.body_editor.selection = position.is_a?(Range) ? Zaniah::TextSelection.new(position.begin, position.end) : Zaniah::TextSelection.new(position)
        File.binwrite(path, "# Title\n\n#{new}\n")
        app.tick
        window.on_tick { app.stop }
        app.run
        found = app.body_editor.selection
        expect(app.body_editor.text).to eq(new)
        expect([found.anchor, found.head]).to eq(expected.nil? ? [0, 0] : (expected.is_a?(Range) ? [expected.begin, expected.end] : [expected, expected])), [old, position, new].inspect
        expect(window.dispatcher.focused.equal?(app.body_editor.focus_handle)).to be(!expected.nil?), [old, position, new].inspect
      ensure
        app&.close
        window&.close
      end
    end
  end

  it "runs until it is stopped or its windows are closed" do
    mount(three) do |app, window|
      ticks = 0
      window.on_tick do
        ticks += 1
        expect { app.run }.to raise_error(Hadar::Error, "application is already running") if ticks == 1
        app.stop if ticks == 3
      end
      expect(app.run).to equal(app)
      expect(ticks).to be_between(3, 4)
      window.on_tick { window.close }
      app.run
      expect { app.run }.to raise_error(Hadar::Error, "attach at least one window before running the application")
    end
  end

  it "selects the slide whose thumbnail is clicked" do
    mount(three) do |app, window|
      app.start_presentation
      window.tick
      click(window, 100, 180 * 1.5)
      expect([app.selected_index, app.presenter.current_index, app.selected_slot_name]).to eq([1, 1, :body])
      app.stop_presentation
      click(window, 100, 180 * 2.5)
      expect([app.selected_index, app.slide_list.selected_index]).to eq([2, 2])
    end
  end

  it "closes a presenter window that it could not place" do
    main = open_window
    displays = [1, 2].map { |id| Zaniah::Platform::Display.new(id, "Display #{id}", Zaniah::Bounds.new(id * 800, 0, 800, 600), 1, id == 1) }
    main.define_singleton_method(:displays) { displays }
    [:fullscreen_on, :move_to_display].each do |placement|
      presenter = open_window
      answer = false
      presenter.define_singleton_method(placement) { |display| answer && display.equal?(displays[1]) }
      allow(Zaniah::Platform).to receive(:open_window).and_return(presenter)
      app = described_class.new(Hadar::Deck.parse(three), watch: false)
      expect { app.attach(main_window: main) }.to raise_error(Hadar::Error, "could not place the presenter window on the secondary display")
      expect(presenter).to be_closed

      answer = true
      app = described_class.new(Hadar::Deck.parse(three), watch: false)
      app.attach(main_window: main)
      expect(app.fullscreen?).to be(true)
      app.close
    end
  ensure
    main&.close
  end
end
