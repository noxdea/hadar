# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe "deck rules" do
  def deck(markdown) = Hadar::Deck.parse(markdown)
  def slot(markdown, name = :body) = deck(markdown).slide(0).slot(name)

  describe Hadar::Deck do
    it "keeps the slides of a deck in step with a list of their sources" do
      random = Random.new(1)
      20.times do
        newline = ["\n", "\r\n"].sample(random: random)
        breaks = ["---", "***", "- - -"]
        model = Array.new(random.rand(1..4)) { |index| "# S#{index}#{newline * 2}text #{index}" }
        front = random.rand(2).zero? ? "" : "---#{newline}theme: dark#{newline}---#{newline * 2}"
        deck = deck("#{front}#{model.map { |content| content + newline }.join("#{newline}#{breaks.sample(random: random)}#{newline * 2}")}")
        history = [[deck.document.source, model.dup]]
        12.times do |step|
          index, other = random.rand(model.length), random.rand(model.length)
          case random.rand(4)
          when 0
            at = random.rand(0..model.length)
            expect(deck.insert_slide("\n\n# N#{step}\nmore\n\n", at: at).index).to eq(at)
            model.insert(at, "# N#{step}#{newline}more")
          when 1
            expect(deck.duplicate_slide(index).index).to eq(index + 1)
            model.insert(index + 1, model[index])
          when 2
            next if model.one?

            expect(deck.delete_slide(index)).to equal(deck)
            model.delete_at(index)
          when 3
            expect(deck.move_slide(index, other)).to equal(deck.slide(other))
            next if index == other

            model.insert(other, model.delete_at(index))
          end
          history << [deck.document.source, model.dup]
          sources = deck.slides.map { |slide| slide.nodes.reject { |node| node.type == :front_matter }.then { |nodes| deck.document.source.byteslice(nodes.first.range.begin...nodes.last.range.end).chomp } }
          expect(sources).to eq(model)
          expect(deck.document.source).to start_with(front)
          expect(deck.document.source.scan(/\r?\n/).uniq).to eq([newline])
          expect(deck.slides.map(&:index)).to eq([*0...model.length])
        end
        history.reverse.drop(1).each do |source, _model|
          deck.undo
          expect(deck.document.source).to eq(source)
        end
      end
    end

    it "names what is wrong with an argument and leaves the deck as it was" do
      source = "# T\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n\n```ruby\nx\n```\n"
      deck = deck(source)
      body = deck.slide(0).slot(:body)
      image = slot("<!-- layout: image+text -->\n# T\n", :image)
      cell = {row: 1, column: 0, value: "x"}
      binary = "\xFF".b
      {
        -> { described_class.from_document("# T") } => [TypeError, "document must be a Beid::Document"],
        -> { described_class.parse("# T", theme: 1) } => [TypeError, "theme must be a Hadar::Theme"],
        -> { deck.reload } => [Hadar::Error, "cannot reload a deck that was not opened from a file"],
        -> { deck.watch } => [Hadar::Error, "file watching requires a deck opened from a path"],
        -> { deck.save } => [Hadar::Error, "no save path; open a file or pass a path"],
        -> { deck.save(1) } => [TypeError, "save path must be a String"],
        -> { deck.save("x", overwrite: nil) } => [TypeError, "overwrite must be true or false"],
        -> { deck.save("") } => [ArgumentError, "save path must not be empty or contain NUL"],
        -> { deck.save("a\0b") } => [ArgumentError, "save path must not be empty or contain NUL"],
        -> { deck.replace_text(:title, "x") } => [TypeError, "slot must be a Hadar::Slot"],
        -> { deck.replace_text(slot("# T\n", :title), "x") } => [Hadar::Error, "slot belongs to another deck"],
        -> { body.replace_table_cell(**cell, row: 1.0) } => [TypeError, "row index must be an Integer"],
        -> { body.replace_table_cell(**cell, column: "0") } => [TypeError, "column index must be an Integer"],
        -> { body.replace_table_cell(**cell, table: nil) } => [TypeError, "table index must be an Integer"],
        -> { body.replace_table_cell(**cell, row: -1) } => [IndexError, "row index must not be negative"],
        -> { body.replace_table_cell(**cell, table: 1) } => [IndexError, "table index is outside the slot"],
        -> { body.replace_table_cell(**cell, row: 2) } => [IndexError, "row index is outside the table"],
        -> { body.replace_table_cell(**cell, column: 2) } => [IndexError, "column index is outside the row"],
        -> { body.replace_table_cell(**cell, value: 1) } => [TypeError, "table cell value must be valid UTF-8 text"],
        -> { body.replace_table_cell(**cell, value: binary) } => [TypeError, "table cell value must be valid UTF-8 text"],
        -> { body.replace_table_cell(**cell, value: "\xFF") } => [TypeError, "table cell value must be valid UTF-8 text"],
        -> { body.replace_table_cell(**cell, value: "a\nb") } => [ArgumentError, "table cell values must not contain newlines or NUL"],
        -> { body.replace_code(1) } => [TypeError, "code must be a String"],
        -> { body.replace_code(binary) } => [ArgumentError, "code must be valid UTF-8"],
        -> { body.replace_code("é".encode("UTF-16LE")) } => [ArgumentError, "code must be valid UTF-8"],
        -> { body.replace_code("a\0") } => [ArgumentError, "code must not contain NUL"],
        -> { body.replace_code("a", block: "0") } => [TypeError, "block index must be an Integer"],
        -> { body.replace_code("a", block: -1) } => [IndexError, "block index must not be negative"],
        -> { body.replace_code("a", block: 1) } => [IndexError, "code block index is outside the slot"],
        -> { body.replace_code("a\n   ````  ") } => [ArgumentError, "code contains a line that would terminate its fenced block"],
        -> { body.replace_rich_text("x") } => [TypeError, "value must be a Zaniah::UI::RichText"],
        -> { body.replace_rich_text(Zaniah::UI::RichText.new([{text: "x"}])) } => [Hadar::Error, "rich text must be editable"],
        -> { body.replace_image("x.png") } => [ArgumentError, "replace_image requires a slot containing exactly one image"],
        -> { body.insert_image("x.png") } => [ArgumentError, "insert_image requires an empty image slot"],
        -> { image.insert_image("x.png", alt: 1) } => [TypeError, "alt must be a String or nil"],
        -> { image.insert_image("x.png", alt: "a\nb") } => [ArgumentError, "alt must not contain newlines or NUL"],
        -> { image.insert_image(1) } => [TypeError, "image path must be a String"],
        -> { image.insert_image("") } => [ArgumentError, "image path must not be empty or contain NUL/newlines"],
        -> { image.insert_image("a\rb") } => [ArgumentError, "image path must not be empty or contain NUL/newlines"],
        -> { deck.insert_slide(1) } => [TypeError, "slide markdown must be a String"],
        -> { deck.insert_slide(binary) } => [ArgumentError, "slide markdown must be valid UTF-8"],
        -> { deck.insert_slide("# N", at: -1) } => [IndexError, "slide index is outside the deck"],
        -> { deck.insert_slide("# N", at: 2) } => [IndexError, "slide index is outside the deck"],
        -> { deck.insert_slide("# N", at: "0") } => [IndexError, "slide index is outside the deck"],
        -> { deck.duplicate_slide(-1) } => [IndexError, "slide index is outside the deck"],
        -> { deck.delete_slide(1) } => [IndexError, "slide index is outside the deck"],
        -> { deck.move_slide(1, 0) } => [IndexError, "slide index is outside the deck"],
        -> { deck.resolve_image_path(1) } => [TypeError, "image path must be a String"],
        -> { deck.resolve_image_path("") } => [ArgumentError, "image path must not be empty or contain NUL"],
        -> { deck.resolve_image_path("a\0") } => [ArgumentError, "image path must not be empty or contain NUL"],
        -> { deck.resolve_image_path("HTTPS://example.test/a.png") } => [Hadar::Error, "remote image URLs are not supported in slide preview: HTTPS://example.test/a.png"],
        -> { deck.resolve_image_path("data:image/png,x") } => [Hadar::Error, "image URI schemes are not supported in slide preview: data:image/png,x"],
        -> { deck.resolve_image_path("c:/missing.png") } => [Hadar::Error, "image file not found: c:/missing.png"],
        -> { deck.resolve_image_path(__dir__) } => [Hadar::Error, "image path is not a regular file: #{__dir__}"]
      }.each { |call, (type, message)| expect(&call).to raise_error(type, message) }
      expect(deck.document.source).to eq(source)
      expect([deck.undo, deck.redo, deck.external_change?, deck.reload_if_changed, deck.size, deck.empty?]).to eq([nil, nil, false, false, 1, false])
    end

    it "replaces code in any fence and nothing else" do
      random = Random.new(3)
      60.times do
        newline, indent = ["\n", "\r\n"].sample(random: random), " " * random.rand(4)
        fence = ["```", "~~~~", "`````"].sample(random: random)
        lines = ->(choices) { Array.new(random.rand(4)) { choices.sample(random: random) } }
        old, new = lines.call(["x", "  y", "", "\tz"]), lines.call(["a", "  b", "", "`", "~~", "# h", "---"])
        spell = ->(code) { code.map { |line| "#{indent unless line.empty?}#{line}#{newline}" }.join }
        source = ->(code) { "# T#{newline * 2}first#{newline * 2}#{indent}#{fence} ruby#{newline}#{spell.call(code)}#{indent}#{fence}#{newline * 2}tail#{newline}" }
        deck = deck(source.call(old))

        updated = deck.slide(0).slot(:body).replace_code(new.join("\n"))
        # A blank last line of the argument is the end of the line before it.
        new = new.first(new.length - 1) if new.last == "" && new.length > 1
        expect(deck.document.source).to eq(source.call(new == [""] ? [] : new))
        expect(updated).to equal(updated.nodes[1].then { deck.slide(0).slot(:body) })
      end
      expect { slot("# T\n\n    indented\n", :code).replace_code("x") }.to raise_error(Hadar::Error, "only closed fenced code blocks can be edited safely")
      expect { slot("# T\n\n```\nopen\n", :code).replace_code("x") }.to raise_error(Hadar::Error, "only closed fenced code blocks can be edited safely")
      code = slot("```\nold\n```\n", :code)
      expect(code.replace_text("new").text).to eq("new\n")
    end

    it "reads the settings in the front matter" do
      {
        "dark" => "Midnight", "\"WARM\"" => "Paper", "'dark' # night" => "Midnight", "dark # night" => "Midnight", "missing.jsonc" => "Minimal", "# dark" => "Minimal"
      }.each { |value, name| expect(deck("---\ntheme: #{value}\n---\n# T\n").theme.name).to eq(name), value }
      Dir.mktmpdir do |directory|
        File.binwrite(File.join(directory, "own.jsonc"), %({"name": "Own"}))
        path = File.join(directory, "deck.md")
        File.binwrite(path, "---\ntheme: own.jsonc\n---\n# T\n")
        expect(described_class.open(path).theme.name).to eq("Own")
        expect(described_class.open(path, theme: "Dark").theme.name).to eq("Midnight")
        expect(described_class.open(path, theme: File.join(directory, "own.jsonc")).theme.name).to eq("Own")
        expect(described_class.open(path, theme: Hadar::Theme.builtin("warm")).theme.name).to eq("Paper")
        expect { described_class.open(directory) }.to raise_error(StandardError)
      end
    end

    it "follows the file it was opened from" do
      Dir.mktmpdir do |directory|
        path = File.join(directory, "deck.md")
        File.binwrite(path, "# One\n")
        deck = described_class.open(path)
        expect([deck.external_change?, deck.reload, deck.reload_if_changed]).to eq([false, false, false])
        File.utime(Time.at(1), Time.at(1), path)
        expect([deck.external_change?, deck.reload_if_changed, deck.external_change?]).to eq([true, false, false])

        File.binwrite(path, "---\ntheme: dark\n---\n# Longer\n")
        expect([deck.reload_if_changed, deck.slide(0).title, deck.theme.name, deck.undo]).to eq([true, "Longer", "Midnight", nil])
        File.unlink(path)
        expect(deck.external_change?).to be(true)
        expect { deck.reload }.to raise_error(Hadar::Error)
        expect { deck.save }.to raise_error(Hadar::Error, "deck file disappeared since it was opened")
        expect(File.exist?(path)).to be(false)
        expect(deck.save(overwrite: true)).to equal(deck)
        expect(File.binread(path)).to eq("---\ntheme: dark\n---\n# Longer\n")

        copy = File.join(directory, "copy.md")
        deck.save(copy)
        expect(deck.source_path).to end_with("copy.md")
        expect(deck.external_change?).to be(false)
        deck.slide(0).slot(:title).replace_text("Again")
        deck.save
        expect(File.binread(copy)).to include("# Again")
        expect(File.binread(path)).to include("# Longer")
        expect { deck.save(directory, overwrite: true) }.to raise_error(Hadar::Error, "save target must be a regular file")
        expect(Dir.children(directory)).to contain_exactly("deck.md", "copy.md")
      end
    end

    it "keeps the mode of a file, and never writes through a link" do
      skip "needs modes and links" if Gem.win_platform?
      Dir.mktmpdir do |directory|
        path, link = %w[deck.md link.md].map { |name| File.join(directory, name) }
        deck("# One\n").save(path)
        expect(File.stat(path).mode & 0o777).to eq(0o666 & ~File.umask)
        File.chmod(0o640, path)
        deck("# Two\n").save(path, overwrite: true)
        expect([File.read(path), File.stat(path).mode & 0o777]).to eq(["# Two\n", 0o640])
        File.symlink(path, link)
        expect { deck("# Three\n").save(link, overwrite: true) }.to raise_error(Hadar::Error, "refusing to write through a symbolic link")
        expect(File.read(path)).to eq("# Two\n")

        opened = described_class.open(path)
        File.rename(path, "#{path}.old")
        File.symlink("#{path}.old", path)
        expect(opened.external_change?).to be(true)
        expect { opened.save }.to raise_error(Hadar::Error, "refusing to write through a symbolic link")

        # A deck saved through a link to a directory can be saved again.
        Dir.mkdir(File.join(directory, "real"))
        File.symlink("real", File.join(directory, "alias"))
        saved = deck("# Four\n").save(File.join(directory, "alias", "deck.md"))
        saved.slide(0).slot(:title).replace_text("Five")
        2.times { saved.save }
        expect(File.read(File.join(directory, "real", "deck.md"))).to eq("# Five\n")
      end
    end

    it "writes image paths as Markdown destinations and reads them back" do
      Dir.mktmpdir do |directory|
        directory = File.realpath(directory)
        path = File.join(directory, "deck.md")
        File.binwrite(path, "<!-- layout: image+text -->\n# T\n")
        Dir.mkdir(File.join(directory, "a b"))
        names = ["a b/(1) é%.png", "plain-1_2.~x.png"]
        names.each { |name| File.binwrite(File.join(directory, name), "") }
        names.each do |name|
          [name, File.join(directory, name)].each do |given|
            deck = described_class.open(path)
            updated = deck.slide(0).slot(:image).insert_image(given)
            expect([updated.image_path, updated.resolved_image_path, Beid::InlineParser.unescape(updated.text)]).to eq([name, File.join(directory, name), File.basename(name)])
            expect(updated.replace_image("other.png").image_path).to eq("other.png")
            expect(deck.document.source).to start_with("<!-- layout: image+text -->\n# T\n")
          end
        end
        deck = described_class.open(path)
        expect(deck.slide(0).slot(:image).insert_image("https://example.test/a?b=1", alt: "[A] *b*").markdown).to eq("![\\[A\\] \\*b\\*](https://example.test/a?b=1)")
        expect(deck.slide(0).slot(:image).image_path).to eq("https://example.test/a?b=1")
        expect { deck.slide(0).slot(:image).replace_image(File.join(directory, "none.png")) }.to raise_error(Hadar::Error, "image file does not exist")
        expect { deck.slide(0).slot(:image).replace_image(directory) }.to raise_error(Hadar::Error, "image path must be a regular file")
      end
      expect(slot("# T\n", :image).then { |entry| [entry.image_path, entry.resolved_image_path] }).to eq([nil, nil])
    end
  end

  describe Hadar::Slot do
    it "reads the text of every kind of block" do
      {
        "# T\n\n- [x] done\n- [ ] open\n- plain\n" => "☑ done\n☐ open\n• plain",
        "# T\n\n3. a\n4. b\n   - c\n" => "3. a\n4. b\n• c",
        "# T\n\na `b` *c* **d** [e](f)\\\ng\n" => "a b c d e\ng",
        "<!-- layout: title+body -->\n# T\n\n> q\n>\n> r\n\nlast\n" => "q\nr\nlast",
        "# T\n\n| a | b |\n| - | - |\n| 1 | 2 |\n" => "a | b\n1 | 2",
        "# T\n\n<!-- layout: title+body -->\n![alt](x.png)\n" => "alt"
      }.each { |markdown, text| expect(slot(markdown).text.squeeze("\n")).to eq(text) }
      two = slot("# T\n\none\n\n**two**\n")
      expect(two.markdown.delete("\n")).to eq("one**two**")
      expect(two.nodes.map { |node| two.text_for(node) }).to eq(%w[one two])
      expect(two.text_for(two.nodes[1].children[0])).to eq("two")
      expect(slot("# T\n").then { |empty| [empty.empty?, empty.text, empty.markdown] }).to eq([true, "", ""])
    end

    it "refuses nodes and indexes of other slots" do
      images = slot("<!-- layout: full-bleed-image -->\n![a](a.png) ![b](b.png)\n", :image)
      other = slot("# T\n\nx\n")
      {
        -> { other.text_for("x") } => [TypeError, "node must be a Beid::Node"],
        -> { other.text_for(images.nodes[0]) } => [Hadar::Error, "node is not part of this slot"],
        -> { other.table_rows } => [IndexError, "table index is outside the slot"],
        -> { other.table_rows(table: nil) } => [TypeError, "table index must be an Integer"],
        -> { other.table_rows(table: -1) } => [IndexError, "table index must not be negative"],
        -> { images.image_path } => [Hadar::Error, "image_path requires a slot containing exactly one image"],
        -> { other.image_path } => [Hadar::Error, "image_path requires a slot containing exactly one image"],
        -> { images.resolved_image_path_for(other.nodes[0]) } => [Hadar::Error, "image is not part of this slot"],
        -> { other.resolved_image_path_for(other.nodes[0]) } => [Hadar::Error, "image is not part of this slot"],
        -> { images.resolved_image_path_for(nil) } => [Hadar::Error, "image is not part of this slot"],
        -> { images.resolved_image_path_for(images.nodes[1]) } => [Hadar::Error, "image file not found: b.png"]
      }.each { |call, (type, message)| expect(&call).to raise_error(type, message) }
    end
  end

  describe Hadar::Slide do
    def slots(markdown) = deck(markdown).slide(0).then { |slide| [slide.layout, slide.slots.transform_values(&:text)] }

    it "puts the blocks of a slide into the slots of its layout" do
      {
        "# T\n\n## S\n" => [:title, {title: "T", subtitle: "S"}],
        "# T\n\n## S\n\n### U\n" => [:title_body, {title: "T", body: "S\nU"}],
        "a\n\n# T\n\nb\n" => [:title_body, {title: "T", body: "a\nb"}],
        "# T\n\n::: right\nR\n:::\n" => [:two_column, {title: "T", left: "", right: "R"}],
        "::: left\nL\n:::\n\n::: note\nN\n:::\n" => [:two_column, {title: "", left: "L", right: ""}],
        "# T\n\ntext\n\n![i](x.png)\n" => [:image_text, {title: "T", text: "text", image: "i"}],
        "# T\n\n![i](x.png) aside\n" => [:image_text, {title: "T", text: "i aside", image: "i"}],
        "![i](x.png)\n\n![j](y.png)\n" => [:full_bleed_image, {image: "i\nj"}],
        "> q\n\nwho\n\n> r\n" => [:quote, {quote: "q\nr", attribution: "who"}],
        "# T\n\n```\nx\n```\n" => [:code, {title: "T", code: "x\n"}],
        "text\n\n```\nx\n```\n" => [:title_body, {title: "", body: "text\nx\n"}],
        "<!-- layout: Image-Text -->\ntext\n" => [:image_text, {title: "", text: "text", image: ""}],
        "<!-- layout: two column -->\n" => nil
      }.each do |markdown, expected|
        next expect { slots(markdown) }.to raise_error(ArgumentError, "unknown slide layout: \"two column\"") unless expected

        expect(slots(markdown)).to eq(expected), markdown
      end
      expect(Hadar::Layout::NAMES).to eq(%i[title title_body two_column image_text full_bleed_image quote code blank freeform])
    end

    it "takes notes from comments of any shape, and only from those" do
      {
        "# T\n\n<!-- notes: a -->\n\n<!-- notes: b\n\nc\n-->\n" => "a\n\nb\n\nc",
        "# T\n\n<!-- note: a -->\n" => nil, "# T\n\n<!-- notes a -->\n" => nil, "# T\n\n<!-- layout: title+body -->\n" => nil,
        "# T\n\n<div>notes: x</div>\n" => nil
      }.each { |markdown, notes| expect(deck(markdown).slide(0).notes).to eq(notes), markdown }
      expect(slot("# T\n\n<!-- notes: b\n\nc\n-->\n\nshown\n").text).to eq("shown")
    end
  end

  describe Hadar::Theme do
    it "accepts the documented range of each setting and names what is wrong" do
      theme = ->(value) { described_class.new(value) }
      expect(theme.call("font" => {"title_size" => 8, "body_size" => 160}, "spacing" => {"margin" => 0, "gap" => 512}, "colors" => {"text" => "#ABCDEF01"}).then { |found| [found.font, found.spacing, found.colors["text"]] })
        .to eq([{"family" => "sans-serif", "title_size" => 8, "body_size" => 160}, {"margin" => 0, "gap" => 512}, "#ABCDEF01"])
      {
        {"name" => " "} => "theme name must be a non-empty String", {"name" => 1} => "theme name must be a non-empty String",
        {"font" => {"family" => ""}} => "font family must be a String", {"font" => {"family" => 1}} => "font family must be a String",
        {"font" => {"title_size" => 7}} => "title_size must be between 8 and 160", {"font" => {"body_size" => 161}} => "body_size must be between 8 and 160", {"font" => {"body_size" => Float::NAN}} => "body_size must be between 8 and 160",
        {"spacing" => {"gap" => -1}} => "gap must be between 0 and 512", {"spacing" => {"margin" => 513}} => "margin must be between 0 and 512", {"spacing" => {"margin" => "1"}} => "margin must be between 0 and 512",
        {"colors" => {"text" => "#12345"}} => "invalid theme color \"text\"", {"colors" => {"muted" => 1}} => "invalid theme color \"muted\"", {"colors" => []} => "colors must be a JSON object",
        {"size" => 1} => "unknown theme keys: size", {"font" => {"a" => 1, "b" => 2}} => "unknown font keys: a, b"
      }.each { |value, message| expect { theme.call(value) }.to raise_error(Hadar::Error, message) }
      expect { theme.call([]) }.to raise_error(TypeError, "theme must be a Hash")
      expect { described_class.builtin("other") }.to raise_error(Hadar::Error, "unknown built-in theme: \"other\"")
      expect([theme.call({}), theme.call({}).colors, theme.call({}).name, theme.call({}).font["family"]]).to all(be_frozen)
      Dir.mktmpdir do |directory|
        path = File.join(directory, "theme.jsonc")
        {"[1]" => "theme must be a JSON object", "{\"name\": }" => /invalid theme JSONC|Unexpected|expected/i, "#{" " * 262_143}{}" => "theme exceeds 256 KiB"}.each do |text, message|
          File.binwrite(path, text)
          expect { described_class.load(path) }.to raise_error(Hadar::Error, message)
        end
        File.binwrite(path, "#{" " * 262_142}{}")
        expect(described_class.load(path).name).to eq("Minimal")
        expect { described_class.load(File.join(directory, "none")) }.to raise_error(StandardError)
      end
    end
  end

  describe "rich text of a slot" do
    # Changes the level of the line that holds the text, or returns why it cannot be.
    def level(markdown, item, change)
      deck = deck(markdown)
      editor = deck.slide(0).slots.values.find { |slot| slot.text.include?(item) }.rich_text
      lines = editor.text.lines
      line = lines.index { |text| text.include?(item) }
      start = lines.take(line).sum(&:bytesize)
      editor.paragraph_style(start...start + lines[line].chomp.bytesize, level: editor.paragraph_styles[line][:level] + change)
      deck.document.source
    rescue Hadar::Error => error
      error.message
    end

    it "changes the level of a list item wherever the list is" do
      {
        ["- a\n- b\n", "b", 1] => "- a\n  - b\n", ["- a\n  - b\n", "b", -1] => "- a\n- b\n",
        ["# T\r\n\r\n- a\r\n- b\r\n", "b", 1] => "# T\r\n\r\n- a\r\n  - b\r\n", ["# T\n\n- a\n\t- b\n", "b", -1] => "# T\n\n- a\n- b\n",
        ["# T\n\n- a\n- b\n  - c\n- d\n", "b", 1] => "# T\n\n- a\n  - b\n    - c\n- d\n", ["# T\n\n- a\n- b\n\n  p\n", "b", 1] => "# T\n\n- a\n  - b\n\n    p\n",
        ["- a\n  - b\n    - c\n", "c", -1] => "- a\n  - b\n  - c\n", ["# T\n\n1. a\n1. b\n", "b", 1] => "# T\n\n1. a\n   1. b\n",
        ["# T\n\n- a\n- b\n", "a", 1] => "a list item needs a previous sibling before it can be indented", ["- a\n", "a", 1] => "a list item needs a previous sibling before it can be indented",
        ["# T\n\n- a\n  - b\n  - c\n", "c", 2] => "change list level one step at a time",
        ["# T\n\n- a\n  - b\n  - c\n", "b", -1] => "list level change would alter a neighboring list item"
      }.each { |arguments, expected| expect(level(*arguments)).to eq(expected), arguments.inspect }
      expect { slot("# T\n\ntext\n").rich_text.paragraph_style(0...4, level: 1) }.to raise_error(Hadar::Error, "list level can only be changed on an existing list item")
      expect { slot("# T\n\n- a\n").rich_text.paragraph_style(0...5, align: :center) }.to raise_error(Hadar::Error, "only list levels can be written as paragraph styles")
    end

    it "writes and removes bold and italic text" do
      restyle = lambda do |markdown, range, **style|
        deck = deck("# T\n\n#{markdown}\n")
        deck.slide(0).slot(:body).rich_text.apply(range, **style)
        deck.document.source.delete_prefix("# T\n\n").chomp
      rescue Hadar::Error => error
        error.message
      end
      {
        ["one two", 4...7, {bold: true}] => "one **two**", ["one two", 0...3, {italic: true}] => "_one_ two", ["one", 0...3, {bold: true, italic: true}] => "**_one_**",
        ["a \\* b", 2...3, {bold: true}] => "a **\\*** b", ["é two", 3...6, {bold: true}] => "é **two**",
        ["one **two**", 4...7, {bold: nil}] => "one two", ["one *two*", 4...7, {italic: nil}] => "one two",
        ["one **two**", 4...5, {bold: nil}] => "removing a style requires selecting its complete Markdown run",
        ["one **two** x", 0...9, {bold: true}] => /target one source run|within one Markdown text run/,
        ["one `two`", 4...7, {bold: true}] => "only Markdown text runs can be restyled",
        ["one two", 0...3, {underline: :single}] => "only bold and italic styles can be written to Markdown"
      }.each { |(markdown, range, style), expected| expect(restyle.call(markdown, range, **style)).to match(expected.is_a?(String) ? /\A#{Regexp.escape(expected)}\z/ : expected), [markdown, range, style].inspect }
    end

    it "writes an edit in any run at its place in the source" do
      {
        "a *b* c" => [["b", "bold", "a *bold* c"], ["a", "x", "x *b* c"]], "a `b` c" => [["b", "x*y", "a `x*y` c"]], "[a](b) c" => [["a", "x", "[x](b) c"]],
        "1 &amp; 2 \\* 3" => [["3", "4", "1 &amp; 2 \\* 4"], ["&", "+", "1 + 2 \\* 3"], ["*", "x", "1 &amp; 2 x 3"]], "日本 **語**" => [["語", "人", "日本 **人**"], ["本", "x", "日x **語**"]],
        "- a\n- b" => [["b", "c", "- a\n- c"]], "> q" => [["q", "r", "> r"]]
      }.each do |markdown, edits|
        edits.each do |old, new, expected|
          deck = deck("<!-- layout: title+body -->\n# T\n\n#{markdown}\n")
          body = deck.slide(0).slot(:body)
          editor = body.rich_text
          start = editor.text.byteindex(old)
          editor.replace(start...start + old.bytesize, new)
          expect(deck.document.source).to eq("<!-- layout: title+body -->\n# T\n\n#{expected}\n")
        end
      end
      expect(slot("# T\n\ntext\n").rich_text(editable: false)).not_to be_editable
    end
  end
end
