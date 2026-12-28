# frozen_string_literal: true

module Hadar
  class Renderer
    # Fits a picture into its box; Zaniah::Image alone stretches it to the box.
    class FittedImage < Zaniah::Image
      def request_layout(_cx)
        ratio = texture.height / texture.width.to_f
        @layout_node = Zaniah::Layout::Node.new(style: @style, measure: ->(width, _height) { [width, width * ratio] })
      end

      def paint(bounds, state, prepaint, cx)
        scale = [bounds.width / texture.width.to_f, bounds.height / texture.height.to_f].min
        width, height = texture.width * scale, texture.height * scale
        super(Zaniah::Bounds.new(bounds.x + (bounds.width - width) / 2.0, bounds.y + (bounds.height - height) / 2.0,
          width, height), state, prepaint, cx)
      end
    end

    # A row of equal columns. Zaniah measures a row's children at the full row width,
    # which leaves no height for text that wraps inside its column.
    class EqualColumns < Zaniah::Element
      def request_layout(cx)
        super
        columns = @layout_node.children
        engine = Zaniah::Layout::Engine.new
        @layout_node.measure = lambda do |width, height|
          column = [(width - @style[:gap] * (columns.length - 1)) / [columns.length, 1].max.to_f, 0].max
          [width, columns.map { |node| engine.measure(node, width: column - inset(node), height: height).last }.max || 0]
        end
        @layout_node
      end

      private

      def inset(node) = (node.style[:padding] + node.style[:border]) * 2
    end

    # Zaniah's rich text always wraps, which is slow for thumbnails that show one line of it.
    class StyledText < Zaniah::UI::RichText
      def wrap(mode) = (@single_line = mode == :none; self)

      def build(cx)
        return super unless @single_line

        Zaniah::Element.new.flex_row.children(runs.map do |run|
          Zaniah::Text.new(run[:text], size: run[:size], color: run[:color], font: run[:font]).style(flex_shrink: 0)
        end)
      end
    end

    ScaledTheme = Struct.new(:colors, :font, :spacing)
    CELL_PADDING = 6
    MAX_CACHED_IMAGE_BYTES = 256 * 1024 * 1024
    MAX_CACHED_CODE_BLOCKS = 64
    TAB_COLUMNS = 4
    private_constant :FittedImage, :EqualColumns, :StyledText, :ScaledTheme, :CELL_PADDING, :MAX_CACHED_IMAGE_BYTES, :MAX_CACHED_CODE_BLOCKS, :TAB_COLUMNS

    SANS_SERIF = ["Helvetica Neue", "Segoe UI", "Noto Sans", "DejaVu Sans", "Liberation Sans", "Arial"].freeze
    private_constant :SANS_SERIF

    # The database prefers fixed-pitch fonts for a family that is not installed.
    def self.find_font(db, family)
      return db.find(family: family) unless family == "sans-serif"

      SANS_SERIF.lazy.map { |name| db.find(family: name) }.find { |font| SANS_SERIF.include?(font.family) } || db.find
    end

    def initialize(font: nil)
      @font_db = nil
      @fonts = {}
      @images = {}
      @code_tokens = {}
      @font_override = font
      @vocabulary = build_vocabulary
    end

    def describe(slide, scale: 1)
      raise TypeError, "slide must be a Hadar::Slide" unless slide.is_a?(Slide)

      theme = scaled_theme(slide.theme, scale)
      children = [*content_for(slide, theme), footer_node(slide, theme)].compact
      Zaniah::Describe::Node.new(:slide, {
        background: theme.colors.fetch("background"),
        margin: theme.spacing.fetch("margin"),
        gap: theme.spacing.fetch("gap")
      }, children, "slide-#{slide.index}")
    end

    def build(slide, scale: 1)
      Zaniah::Describe.build(describe(slide, scale: scale), vocabulary: @vocabulary,
        on_event: ->(_id, _payload) {})
    end

    def surface(slide)
      Zaniah::Describe::Surface.new(vocabulary: @vocabulary,
        on_event: ->(_id, _payload) {}).replace(describe(slide))
    end

    private

    def build_vocabulary
      db = self
      Zaniah::Describe::Vocabulary.build do
        node :slide, props: {background: :string, margin: :number, gap: :number} do |props, children|
          Zaniah::Element.new.flex_col.w_full.h_full.bg(props.fetch(:background))
            .p(props.fetch(:margin)).style(gap: props.fetch(:gap)).children(children)
        end
        node :stack, props: {gap: :number} do |props, children|
          Zaniah::Element.new.flex_col.style(gap: props.fetch(:gap)).children(children)
        end
        node :placed, props: {x: :number, y: :number, width: :number, height: :number} do |props, children|
          Zaniah::Element.new.flex_col.style(position: :absolute,
            left: Zaniah.percent(props.fetch(:x)), top: Zaniah.percent(props.fetch(:y)),
            width: Zaniah.percent(props.fetch(:width)), height: Zaniah.percent(props.fetch(:height)))
            .children(children)
        end
        # Sits in the bottom margin, below the content box that the offset is relative to.
        node :footer, props: {drop: :number} do |props, children|
          Zaniah::Element.new.flex_row.style(position: :absolute, left: 0, right: 0, bottom: -props.fetch(:drop))
            .children([children.first.flex_1, children.last])
        end
        node :columns, props: {gap: :number} do |props, children|
          children[0...-1].each(&:overflow_hidden)
          EqualColumns.new.flex_row.style(gap: props.fetch(:gap)).children(children.map(&:flex_1))
        end
        node :text, props: {text: :string, size: :number, color: :string,
          family: :string, indent: :number, runs: :array}, children: :none do |props, _children|
          text = if props[:runs]
            StyledText.new(props[:runs].map { |run| db.send(:styled_run, run, props) }, selectable: false)
              .style(font_size: props.fetch(:size))
          else
            Zaniah::Text.new(props.fetch(:text), size: props.fetch(:size), color: props.fetch(:color),
              font: db.send(:font_for, props.fetch(:family), props.fetch(:text)), wrap: :word)
          end
          # A full slide runs off its end; shrinking the blocks would draw them over each other.
          next text.style(flex_shrink: 0) unless props[:indent]

          EqualColumns.new.flex_row.style(padding_left: props[:indent], flex_shrink: 0).child(text.flex_1)
        end
        node :image, props: {path: :string}, children: :none do |props, _children|
          path = props.fetch(:path)
          begin
            db.send(:image, path)
          rescue StandardError => error
            raise Error, "cannot render image #{path.inspect}: #{error.message}"
          end
        end
        node :table, props: {rows: :array, cell_runs: :array, alignments: :array, size: :number, padding: :number,
          family: :string, text_color: :string, header_color: :string, border_color: :string}, children: :none do |props, _children|
          rows = props.fetch(:rows).each_with_index.map do |row, row_index|
            cells = row.each_with_index.map do |value, column|
              alignment = {left: :start, center: :center, right: :end}[props.fetch(:alignments)[column]] || :start
              color = row_index.zero? ? props.fetch(:header_color) : props.fetch(:text_color)
              text = if (runs = props[:cell_runs]&.dig(row_index, column))
                StyledText.new(runs.map { |run| db.send(:styled_run, run, {**props, color: color}) }, selectable: false)
                  .paragraph_style(0...value.bytesize, align: alignment).style(font_size: props.fetch(:size))
              else
                Zaniah::Text.new(value, size: props.fetch(:size), color: color,
                  font: db.send(:font_for, props.fetch(:family), value), wrap: :word, align: alignment)
              end
              Zaniah::Element.new.flex_1.overflow_hidden.p(props.fetch(:padding)).border(1).border_color(props.fetch(:border_color))
                .child(text)
            end
            EqualColumns.new.flex_row.w_full.children(cells)
          end
          Zaniah::Element.new.flex_col.w_full.style(flex_shrink: 0).children(rows)
        end
        node :code_block, props: {language: :string} do |_props, children|
          Zaniah::Element.new.flex_col.w_full.style(flex_shrink: 0).children(children)
        end
        node :code_line, props: {} do |_props, children|
          Zaniah::Element.new.flex_row.children(children)
        end
        node :code_token, props: {text: :string, color: :string, size: :number}, children: :none do |props, _children|
          Zaniah::Text.new(props.fetch(:text), size: props.fetch(:size), color: props.fetch(:color),
            font: db.send(:font_for, "monospace", props.fetch(:text)), wrap: :none).style(flex_shrink: 0)
        end
      end
    end

    def font_for(family, _text, bold: false, italic: false)
      return @font_override if @font_override

      @font_db ||= Zaniah::TextSystem::FontDB.new
      font = @fonts[family] ||= self.class.find_font(@font_db, family)
      return font unless bold || italic

      @fonts[[family, bold, italic]] ||= @font_db.find(family: font.family, weight: bold ? 700 : 400,
        style: italic ? :italic : :normal)
    end

    def styled_run(run, props)
      text, theme_accent, theme_muted = run.values_at(:text, :accent, :muted)
      family = run[:code] ? "monospace" : props.fetch(:family)
      plain = font_for(family, text)
      font = font_for(family, text, bold: !!run[:bold], italic: !!run[:italic])
      style = {text: text, size: props.fetch(:size), font: font, color: props.fetch(:color)}
      # Emphasis stays visible with fonts that have no bold or italic face.
      style[:color] = theme_accent if run[:link] || ((run[:bold] || run[:italic]) && font.equal?(plain))
      style[:link] = run[:link] if run[:link]
      if run[:strikethrough]
        style[:color] = theme_muted
        style[:strikethrough] = true if Zaniah::UI::RichText::STYLE_KEYS.include?(:strikethrough)
      end
      style
    end

    # Slides are rebuilt for every frame, and GPU backends keep an upload per texture they
    # have seen, so each file is decoded once and its copies share the texture.
    def image(path)
      stat = File.stat(path)
      key = [path, stat.mtime, stat.size]
      image = @images[key] = @images.delete(key) || FittedImage.new(path).w_full.style(flex_shrink: 1000)
      @images.shift while @images.length > 1 &&
        @images.each_value.sum { |entry| entry.texture.data.bytesize } > MAX_CACHED_IMAGE_BYTES
      image.dup
    end

    def footer_node(slide, theme)
      return unless slide.footer || slide.page_number

      size = theme.font.fetch("body_size") * 0.6
      margin = theme.spacing.fetch("margin")
      style = {size: size, color: theme.colors.fetch("muted"), family: theme.font.fetch("family")}
      node(:footer, {drop: [(margin + size * 1.4) / 2.0, margin].min},
        [slide.footer, slide.page_number].map { |text| node(:text, {text: text.to_s.encode(Encoding::UTF_8), **style}, []) }, "slide-#{slide.index}-footer")
    end

    def content_for(slide, theme)
      gap = theme.spacing.fetch("gap")
      muted = theme.colors.fetch("muted")
      title_size = theme.font.fetch("title_size")
      case slide.layout
      when :freeform
        slide.placements.map do |name, (x, y, width, height)|
          slot = slide.slot(name)
          entry = slot.nodes.first
          children = if entry.type == :image
            [image_node(slot, entry)]
          elsif entry.type == :heading
            render_blocks(slot, theme, size: title_size)
          else
            render_blocks(slot, theme)
          end
          node(:placed, {x: x, y: y, width: width, height: height}, children,
            "slide-#{slide.index}-#{name}")
        end
      when :title
        stack([*title_nodes(slide, theme), *render_blocks(slide.slot(:subtitle), theme, color: muted)], gap)
      when :two_column
        columns = node(:columns, {gap: gap}, [
          stack(render_blocks(slide.slot(:left), theme), gap),
          stack(render_blocks(slide.slot(:right), theme), gap)
        ])
        [*title_nodes(slide, theme), columns]
      when :image_text
        images = slide.slot(:image)
        [*title_nodes(slide, theme, except: images.nodes), *render_blocks(slide.slot(:text), theme, except: images.nodes),
          *image_nodes(images)]
      when :full_bleed_image
        image_nodes(slide.slot(:image))
      when :quote
        [*render_blocks(slide.slot(:quote), theme, size: title_size),
          *render_blocks(slide.slot(:attribution), theme, color: muted)]
      when :code
        [*title_nodes(slide, theme), *render_blocks(slide.slot(:code), theme)]
      when :blank
        []
      else
        [*title_nodes(slide, theme), *render_blocks(slide.slot(:body), theme)]
      end
    end

    def title_nodes(slide, theme, **options)
      render_blocks(slide.slot(:title), theme, size: theme.font.fetch("title_size"), **options)
    end

    def render_blocks(slot, theme, except: [], **style)
      table_index = code_index = 0
      slot.nodes.flat_map do |source_node|
        case source_node.type
        when :table
          result = table_node(slot, source_node, table_index, theme)
          table_index += 1
          [result]
        when :code_block
          result = code_node(slot, source_node, code_index, theme)
          code_index += 1
          [result]
        else
          [*text_nodes(slot, source_node, theme, **style),
            *(images_in(source_node) - except).map { |image| image_node(slot, image) }]
        end
      end
    end

    def table_node(slot, source_node, index, theme)
      rows = slot.table_rows(table: index)
      node(:table, {
        rows: rows,
        **cell_runs(slot, source_node, rows, theme),
        alignments: source_node.attributes.fetch(:alignments, []),
        size: theme.font.fetch("body_size"),
        padding: theme.spacing.fetch("cell", CELL_PADDING),
        family: theme.font.fetch("family"),
        text_color: theme.colors.fetch("text"),
        header_color: theme.colors.fetch("accent"),
        border_color: theme.colors.fetch("muted")
      }, [], "slide-#{slot.slide_index}-table-#{index}")
    end

    # Runs of the cells in rows with inline styles. Rich text has another baseline than plain
    # text, so a row has either runs for all its cells or none.
    def cell_runs(slot, source_node, rows, theme)
      colors = {accent: theme.colors.fetch("accent"), muted: theme.colors.fetch("muted")}
      cells = source_node.children.select { |row| row.type == :table_row }.each_with_index.map do |row, row_index|
        runs = row.children.each_with_index.map do |cell, column|
          lines = [[0, []]]
          collect_lines(slot, cell, {}, 0, lines)
          cell_runs = lines.flat_map(&:last)
          text = rows[row_index][column]
          cell_runs = [{text: text}] unless cell_runs.map { |run| run[:text] }.join == text
          cell_runs.map { |run| run.merge(colors) }
        end
        runs if runs.flatten.any? { |run| run.length > 1 + colors.length }
      end
      cells.any? ? {cell_runs: cells} : {}
    end

    def code_node(slot, source_node, index, theme)
      source = slot.text_for(source_node)
      language = source_node.attributes.fetch(:info, "").split.first.to_s
      lines = source.scan(/.*?(?:\r\n|\r|\n|\z)/m).reject(&:empty?)
      lines = [""] if lines.empty?
      key = [language, source]
      rows = @code_tokens[key] = @code_tokens.delete(key) ||
        code_tokens(lines, language.empty? ? nil : Rouge::Lexer.find(language))
      @code_tokens.shift if @code_tokens.length > MAX_CACHED_CODE_BLOCKS
      line_nodes = rows.each_with_index.map do |tokens, line_index|
        line = lines.fetch(line_index)
        body = line.sub(/\r\n\z|\r\z|\n\z/, "")
        visible_bytes = body.bytesize
        offset = column = 0
        token_nodes = tokens.filter_map do |kind, text|
          size = [text.bytesize, visible_bytes - offset].min
          offset += text.bytesize
          next if size <= 0

          # Fonts have no tab stops, so a tab would draw as a sliver of space.
          visible = text.byteslice(0, size).gsub(/\t|[^\t]+/) do |part|
            part = " " * (TAB_COLUMNS - column % TAB_COLUMNS) if part == "\t"
            column += part.length
            part
          end
          node(:code_token, {text: visible, color: token_color(kind, theme),
            size: theme.font.fetch("body_size")}, [])
        end
        token_nodes << node(:code_token, {text: " ", color: theme.colors.fetch("text"),
          size: theme.font.fetch("body_size")}, []) if token_nodes.empty?
        node(:code_line, {}, token_nodes, "line-#{line_index}")
      end
      node(:code_block, {language: language}, line_nodes, "slide-#{slot.slide_index}-code-#{index}")
    end

    def code_tokens(lines, lexer)
      return lines.map { |line| [[nil, line]] } unless lexer

      lexer_lines = lines.map do |line|
        line.match?(/(?:\r\n|\r|\n)\z/) ? line.sub(/\r\n\z|\r\z|\n\z/, "\n") : line
      end
      highlighter = Antares::Highlighter.new(lexer: lexer.new,
        lines: ->(index) { lexer_lines.fetch(index) }, line_count: -> { lexer_lines.length })
      lexer_lines.each_index.map { |index| highlighter.tokens_for(index) }
    end

    def token_color(kind, theme)
      name = kind&.qualname.to_s
      return theme.colors.fetch("muted") if name.start_with?("Comment")
      return theme.colors.fetch("accent") if name.start_with?("Keyword", "Literal.Number", "Literal.String", "Name.Builtin")

      theme.colors.fetch("text")
    end

    def text_nodes(slot, source_node, theme, size: theme.font.fetch("body_size"), color: theme.colors.fetch("text"))
      lines = [[0, []]]
      collect_lines(slot, source_node, {}, 0, lines)
      lines.filter_map do |depth, runs|
        text = runs.map { |run| run[:text] }.join
        next if text.strip.empty?

        props = {text: text, size: size, color: color, family: theme.font.fetch("family")}
        props[:indent] = depth * size * 1.2 if depth.positive?
        if runs.any? { |run| run.length > 1 }
          colors = {accent: theme.colors.fetch("accent"), muted: theme.colors.fetch("muted")}
          props[:runs] = runs.map { |run| run.merge(colors) }
        end
        node(:text, props, [])
      end
    end

    # Splits a block into [list depth, styled runs] lines. Images are drawn after their block.
    def collect_lines(slot, source_node, style, depth, lines)
      add = ->(text, run_style = style) { lines.last.last << {text: text, **run_style} unless text.empty? }
      each_on_own_line = lambda do |nodes, &block|
        nodes.each_with_index do |child, index|
          lines << [depth, []] unless index.zero? && lines.last.last.empty?
          block.call(child, index)
        end
      end
      case source_node.type
      when :text then add.call(source_node.attributes.fetch(:text, ""))
      when :code_span then add.call(source_node.attributes.fetch(:text, ""), style.merge(code: true))
      when :linebreak then lines << [depth, []]
      when :softbreak then add.call(" ") unless lines.last.last.empty?
      when :image then nil
      when :strong, :emphasis, :strikethrough, :link
        key = {strong: :bold, emphasis: :italic}.fetch(source_node.type, source_node.type)
        style = style.merge(key => key == :link ? source_node.attributes.fetch(:destination) : true)
        source_node.children.each { |child| collect_lines(slot, child, style, depth, lines) }
      when :list, :ordered_list
        each_on_own_line.call(source_node.children) do |item, index|
          add.call(Slot.list_marker(item, index))
          item.children.reject { |child| child.type == :task_checkbox }.each_with_index do |child, position|
            nested = %i[list ordered_list].include?(child.type) ? depth + 1 : depth
            lines << [nested, []] unless position.zero? && nested == depth
            collect_lines(slot, child, style, nested, lines)
          end
        end
      when :footnote_definition
        inline, blocks = Slot.footnote_parts(source_node)
        inline.each { |child| collect_lines(slot, child, style, depth, lines) }
        each_on_own_line.call(blocks) { |child, _index| collect_lines(slot, child, style, depth, lines) }
      when :block_quote
        each_on_own_line.call(source_node.children) { |child, _index| collect_lines(slot, child, style, depth, lines) }
      when :code_block, :html_block, :table
        run_style = source_node.type == :code_block ? style.merge(code: true) : style
        slot.text_for(source_node).split(/\r\n|\r|\n/).each do |line|
          lines << [depth, []] unless lines.last.last.empty?
          add.call(line, run_style)
        end
      else source_node.children.each { |child| collect_lines(slot, child, style, depth, lines) }
      end
    end

    def stack(children, gap)
      node(:stack, {gap: gap}, children)
    end

    def node(type, props, children, key = nil)
      Zaniah::Describe::Node.new(type, props, children, key)
    end

    def images_in(entry)
      [entry, *entry.children.flat_map { |child| images_in(child) }].select { |node| node.type == :image }
    end

    def image_nodes(slot) = slot.nodes.map { |image| image_node(slot, image) }

    def image_node(slot, image)
      node(:image, {path: slot.resolved_image_path_for(image)}, [],
        "slide-#{slot.slide_index}-#{slot.name}-image-#{image.range.begin}")
    end

    def scaled_theme(theme, scale)
      return theme if scale == 1
      raise ArgumentError, "scale must be finite and positive" unless scale.is_a?(Numeric) && scale.finite? && scale.positive?

      resize = ->(section) { section.transform_values { |value| value.is_a?(Numeric) ? value * scale : value } }
      ScaledTheme.new(theme.colors, resize.call(theme.font), resize.call({"cell" => CELL_PADDING, **theme.spacing}))
    end
  end
end
