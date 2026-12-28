# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe "slide content" do
  def slide(markdown) = Hadar::Deck.parse(markdown).slide(0)

  def flatten(node) = [node, *node.children.flat_map { |child| flatten(child) }]

  def visible_text(slide)
    flatten(Hadar::Renderer.new.describe(slide)).filter_map { |node| node.props[:text] }
  end

  def write_png(path, width, height)
    Zaniah::PNG.write(path, width, height, "\x40\x80\xc0\xff".b * (width * height))
    path
  end

  def render(slide, width: 1000, height: 600, renderer: Hadar::Renderer.new)
    window = Zaniah::Platform.open_window(backend: :headless, width: width, height: height)
    window.text_system = Zaniah::TextSystem::Renderer.new
    images = []
    allow(window.scene).to receive(:image).and_wrap_original do |original, x, y, w, h, **options|
      images << [x, y, w, h, options.fetch(:texture)]
      original.call(x, y, w, h, **options)
    end
    window.render(renderer.build(slide), present: false)
    [window.text_runs.map(&:dup), images]
  ensure
    window&.close
  end

  it "keeps the line breaks that hard-break syntax asks for" do
    content = slide("# Address\n\nFirst line  \nSecond line\\\nThird line\n")

    expect(content.slot(:body).text).to eq("First line\nSecond line\nThird line")
    expect(content.slot(:body).rich_text.text).to eq("First line\nSecond line\nThird line")
    expect(visible_text(content)).to eq(["Address", "First line", "Second line", "Third line"])
  end

  it "joins the wrapped lines of a paragraph with a space" do
    content = slide("# A title\n\nWrapped **source\nline**\nand more\n\n- item\n  goes on\n")

    expect(visible_text(content)).to eq(["A title", "Wrapped source line and more", "• item goes on"])
    expect(content.slot(:body).text).to eq("Wrapped source\nline\nand more\n• item\ngoes on")
  end

  it "writes a line break typed in the slot editor as one that the slide draws" do
    deck = Hadar::Deck.parse("# T\n\nFirst line\n")
    editor = deck.slide(0).slot(:body).rich_text
    editor.insert(5, "\nsecond")

    expect(deck.document.source).to eq("# T\n\nFirst\\\nsecond line\n")
    expect(visible_text(deck.slide(0))).to eq(["T", "First", "second line"])
  end

  it "accepts a URL typed one character at a time in the slot editor" do
    deck = Hadar::Deck.parse("# T\n\nSee\n")
    errors = []
    editor = deck.slide(0).slot(:body).rich_text { |error| errors << error }
    " https://a.test/b_c or d@e.test, ok".each_char { |character| editor.insert(editor.text.bytesize, character) }

    expect(errors.last).to be_nil
    expect(deck.document.source).to eq("# T\n\nSee https://a.test/b_c or d@e.test, ok\n")
  end

  it "keeps the text that shares a line with the end of a comment" do
    noted = slide("# T\n\n<!-- notes:\nSay this\n--> Shown\n\nMore\n")

    expect(noted.notes).to eq("Say this")
    expect(visible_text(noted)).to eq(["T", "Shown", "More"])
    expect(visible_text(slide("# T\n\n<!-- notes: a --> Shown\n"))).to eq(["T", "Shown"])
    expect(visible_text(slide("# T\n\n<!-- TODO --> Shown <!-- open\n"))).to eq(["T", "Shown "])
  end

  it "titles a slide by its heading when the layout has no title slot" do
    expect(slide("# Who said it\n\n> Quote\n\nMe\n").title).to eq("Who said it")
    expect(slide("> Quote\n").title).to eq("")
  end

  it "draws every block of a footnote on its own line" do
    content = slide("# T\n\nText[^1]\n\n[^1]: note\n\n    more\n")

    expect(visible_text(content)).to eq(%w[T Text note more])
    expect(content.slot(:body).text.chomp).to eq("Text\nnote\nmore")
  end

  it "never shows HTML comments on a slide" do
    markdown = <<~MARKDOWN
      # Plan

      <!-- TODO -->

      <!-- owner: me -->

      <!--
      A longer remark

      - with a list
      -->

      Shipped.
    MARKDOWN

    expect(visible_text(slide(markdown))).to eq(["Plan", "Shipped."])
    expect(slide("# Plan\n\n<div>shown</div>\n").slot(:body).text).to include("shown")
  end

  describe "footer and page numbers" do
    def footer_texts(slide) = Hadar::Renderer.new.describe(slide).children.select { |node| node.type == :footer }
      .flat_map(&:children).map { |node| node.props.fetch(:text) }

    it "adds them from the front matter, except on title and full-bleed slides" do
      deck = Hadar::Deck.parse(<<~MARKDOWN)
        ---
        paginate: true
        footer: "Acme, Q4" # every slide
        ---
        <!-- layout: title -->
        # Cover

        ---

        # Results

        Body
      MARKDOWN

      expect(deck.slides.map(&:page_number)).to eq([nil, 2])
      expect(deck.slides.map(&:footer)).to eq([nil, "Acme, Q4"])
      expect(deck.slides.map { |slide| footer_texts(slide) }).to eq([[], ["Acme, Q4", "2"]])
    end

    it "adds nothing unless the front matter asks for it" do
      ["", "---\npaginate: false\n---\n", "---\ntheme: dark\n---\n"].each do |source|
        expect(footer_texts(slide("#{source}# A\n\nBody\n"))).to be_empty
      end
    end

    it "draws them below the content box, inside the slide" do
      margin = Hadar::Theme.default.spacing.fetch("margin")
      Dir.mktmpdir do |directory|
        rows = ["", "---\npaginate: true\n---\n"].map.with_index do |front_matter, index|
          path = Hadar::Export::PNGSequence.write(Hadar::Deck.parse("#{front_matter}# A\n\nBody\n"), File.join(directory, index.to_s),
            width: 640, height: 360).first
          Zaniah::PNG.decode(File.binread(path)).last.b.scan(/.{#{640 * 4}}/mn)
        end
        changed = rows.first.zip(rows.last).each_index.select { |y| rows.first[y] != rows.last[y] }
        expect(changed).not_to be_empty
        expect(changed).to all(be_between(360 - margin, 358))
      end
    end
  end

  it "ignores front matter, comments, and link definitions when it infers a layout" do
    expect(slide("---\ntheme: dark\n---\n# Opening\n\n## Subtitle\n").layout).to eq(:title)
    expect(slide("# Opening\n\n<!-- TODO -->\n").layout).to eq(:title)
    expect(slide("# Opening\n\n[site]: https://example.test\n").layout).to eq(:title)
  end

  it "draws every image of a slide and the text beside them" do
    Dir.mktmpdir do |directory|
      one, two = %w[one two].map { |name| write_png(File.join(directory, "#{name}.png"), 2, 2) }
      images = lambda do |markdown|
        flatten(Hadar::Renderer.new.describe(slide(markdown))).filter_map do |node|
          File.basename(node.props[:path], ".png") if node.type == :image
        end
      end

      expect(images.call("![1](#{one})\n\n![2](#{two})\n")).to eq(%w[one two])
      expect(images.call("# T\n\nText\n\n![1](#{one})\n\n![2](#{two})\n")).to match_array(%w[one two])
      expect(images.call("# T\n\n::: left\n![1](#{one})\n:::\n\n::: right\nText ![2](#{two})\n:::\n")).to eq(%w[one two])
      expect(images.call("> Quote\n\n![1](#{one})\n")).to eq(%w[one])
      expect(visible_text(slide("# T\n\nSee ![alt](#{one}) here\n")).join).to include("See", "here")
    end
  end

  it "fits images into the slide without distorting them" do
    Dir.mktmpdir do |directory|
      wide = write_png(File.join(directory, "wide.png"), 40, 10)
      tall = write_png(File.join(directory, "tall.png"), 10, 40)

      [["![x](#{wide})\n", 4.0], ["![x](#{tall})\n", 0.25], ["# T\n\nText\n\n![x](#{tall})\n", 0.25],
        ["# T\n\n::: left\n![x](#{wide})\n:::\n\n::: right\nText\n:::\n", 4.0]].each do |markdown, ratio|
        _text, images = render(slide(markdown))
        expect(images.length).to eq(1)
        x, y, width, height = images.first

        expect(width / height).to be_within(0.001).of(ratio)
        expect(x).to be >= 64
        expect(y).to be >= 64
        expect(x + width).to be <= 936.01
        expect(y + height).to be <= 536.01
        expect(width).to be > 60
      end
    end
  end

  it "decodes an image once and again after the file changes" do
    Dir.mktmpdir do |directory|
      path = write_png(File.join(directory, "chart.png"), 4, 2)
      content = slide("![x](#{path})\n")
      renderer = Hadar::Renderer.new
      textures = 2.times.map { render(content, renderer: renderer).last.first.last }
      expect(textures.first).to equal(textures.last)

      # Both files have the same size, and a coarse clock can give them the same time.
      later = File.mtime(path) + 2
      write_png(path, 8, 2)
      File.utime(later, later, path)
      expect(render(content, renderer: renderer).last.first.last.width).to eq(8)
    end
  end

  it "keeps aligned and wrapped table cells inside their columns" do
    markdown = "# T\n\n| Name | Centre | Total |\n| :--- | :---: | ---: |\n" \
      "| a cell long enough to wrap onto several lines | mid | 42 |\n| next | row | 7 |\n"
    runs, = render(slide(markdown))
    x_of = ->(text) { runs.find { |run| run[2].include?(text) }.first }
    y_of = ->(text) { runs.find { |run| run[2].include?(text) }[1] }
    column = (1000 - 128) / 3.0

    expect(x_of.("Name")).to be_within(0.5).of(64 + 7)
    expect(x_of.("mid")).to be_between(64 + column, 64 + column * 2)
    expect(x_of.("42")).to be_between(64 + column * 2.5, 936)
    expect(y_of.("next")).to be > y_of.("lines")
  end

  it "draws inline Markdown styles in table cells" do
    content = slide("# T\n\n| Name | Total |\n| :--- | ---: |\n| plain | **42** |\n| see [a link](https://example.test) | `x \\| y` |\n")
    runs, = render(content)
    position = ->(text) { runs.find { |run| run[2].include?(text) } }
    accent = Zaniah::Color.parse(content.theme.colors.fetch("accent"))
    column = (1000 - 128) / 2.0

    expect(Zaniah::Color.parse(position.call("a link")[3])).to eq(accent)
    expect(Zaniah::Color.parse(position.call("see")[3])).not_to eq(accent)
    expect(position.call("42").first).to be_between(64 + column * 1.5, 936)
    expect(position.call("42")[1]).to be_within(0.01).of(position.call("plain")[1])
    expect(runs.map { |run| run[2] }.join).to include("x | y")
  end

  it "gives both columns the same width" do
    runs, = render(slide("# T\n\n::: left\nA\n:::\n\n::: right\nB\n:::\n"))

    expect(runs.find { |run| run[2] == "B" }.first).to be_within(0.5).of(64 + (872 - 24) / 2.0 + 24)
  end

  it "expands tabs in code to four-column stops" do
    tokens = visible_text(slide("```go\nif x {\n\ty()\n \tz()\t// c\n}\n```\n")).join("|")

    expect(tokens).not_to include("\t")
    expect(tokens.delete("|")).to eq("if x {    y()    z() // c}")
  end

  it "draws inline Markdown styles and indents nested lists" do
    markdown = "# A *styled* title\n\nSome **bold**, `code`, ~~old~~ and [a link](https://example.test).\n\n- one\n  - two\n"
    content = slide(markdown)
    text_nodes = flatten(Hadar::Renderer.new.describe(content)).select { |node| node.type == :text }
    expect(text_nodes.map { |node| node.props[:text] })
      .to eq(["A styled title", "Some bold, code, old and a link.", "• one", "• two"])

    runs, = render(content)
    position = ->(text) { runs.find { |run| run[2].include?(text) } }
    accent = Zaniah::Color.parse(content.theme.colors.fetch("accent"))
    expect(Zaniah::Color.parse(position.call("a link")[3])).to eq(accent)
    expect(Zaniah::Color.parse(position.call("Some")[3])).not_to eq(accent)
    expect(position.call("two").first).to be > position.call("one").first
  end

  it "keeps bold text visible with a font that has no bold face" do
    font = Alhena::Font.open(File.join(Gem.loaded_specs.fetch("zaniah").gem_dir, "assets/fonts/Abel-Regular.ttf"))
    content = slide("Plain **bold** text\n")
    runs, = render(content, renderer: Hadar::Renderer.new(font: font))

    colors = runs.map { |run| [run[2].strip, Zaniah::Color.parse(run[3])] }.to_h
    expect(colors.fetch("bold")).not_to eq(colors.fetch("Plain"))
  end

  it "lets a full slide run off its end instead of drawing its blocks over each other" do
    lines = Array.new(30) { |index| "Line #{index}" }
    runs, = render(slide("# T\n\n#{lines.join("\n\n")}\n"))
    tops = runs.map { |run| run[1] }

    expect(tops.each_cons(2).map { |above, below| below - above }.min).to be >= 36
  end

  it "reads code nested in lists and quotes without the surrounding markers" do
    expect(visible_text(slide("# T\n\n- item\n\n  ```ruby\n  a\n    b\n  ```\n"))).to eq(["T", "• item", "a", "  b"])
    expect(slide("> ```\n> quoted\n> ```\n").slot(:quote).text).to eq("quoted\n")
  end

  it "keeps the fence indentation when it replaces indented code" do
    deck = Hadar::Deck.parse("# T\n\n  ```ruby\n  a\n  ```\n")
    deck.slide(0).slot(:code).replace_code("x\n\n  y")

    expect(deck.document.source).to eq("# T\n\n  ```ruby\n  x\n\n    y\n  ```\n")
    expect(deck.slide(0).slot(:code).text).to eq("x\n\n  y\n")
  end
end
