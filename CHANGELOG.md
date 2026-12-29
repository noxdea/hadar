# Changelog

## Unreleased

- Draw bold, italic, inline code, links, and strikethrough in table cells.
- Make the links of a slide work in PDFs, and compress the pages.
- Draw the `sans-serif` family with a proportional font. It was drawn with a fixed-pitch one, such as Menlo.
- Choose an installed font that has every character of the deck for PDFs, so Japanese, Chinese, and Korean decks work without `font:`.
- Match each word by itself in the command palette, in any order.
- Search in the command palette by typing. Its text field lost the focus with every frame, so no text could be entered.
- Show a notice when a presentation is started without slides. **P** and **F5** ended the application.
- Save again after saving a new file through a link to a directory, such as `/tmp` on macOS. The second save reported that the file already exists.
- Indent a list item when its list is at the start of the file.
- Keep the text typed into the code editor when a table cell of the same slot is applied, and the reverse.
- Give the controls of a table their full height when its slot also has code.
- Keep running when `Application#run` is called again while it runs. The refused call stopped the application.

## 0.4.2 - 2026-12-28

- Edit text that contains escapes or entities, such as `\*` and `&amp;`. The slot editor refused every change to it.
- Keep typed punctuation such as `*text*`, `<b>`, and pipes in table cells as text, escaped in the Markdown, instead of refusing the edit.
- Keep the deck's line endings when a slot or code edit adds a line. A deck with CRLF got LF for the new lines.

## 0.4.1 - 2026-12-24

- Require Beid 0.2.
- Show a `footer` and, with `paginate: true`, page numbers from the front matter on slides and in every export.
- Export PDFs with CFF-outline OpenType fonts, and report a font that cannot be embedded as a `Hadar::Error`.
- Draw text in the editor and the automatic presenter window. Both stayed without any text unless the application had given the window a text system.
- Name the window backend in the getting-started script, which opened an invisible headless window.
- Draw bold, italic, code, links, and strikethrough on slides and in every export, and indent nested lists.
- Add `Deck#insert_slide`, `#duplicate_slide`, `#move_slide`, and `#delete_slide`, with matching `Application` methods and palette commands.
- Add `Deck#undo` and `#redo` for slide operations and slot edits, with matching `Application` methods, shortcuts, and palette commands.
- Add `Application#export_pdf` and an Export PDF command to the palette.
- Show thumbnails as scaled-down slides instead of the top-left corner at full size.
- Draw the open slide's tables, code, and images in the preview instead of over its thumbnail.
- Clip content that is wider than its column or table cell instead of drawing it over the next one.
- Let a slide with too much content run off its end instead of drawing its blocks over each other.
- Read code nested in lists and quotes without the surrounding markers, and keep fence indentation when editing indented code.
- Keep hard line breaks, hide HTML comments, and ignore front matter, comments, and link definitions when inferring a layout.
- Draw a line ending inside a paragraph as a space, as Markdown does, and write a newline typed in the slot editor as a hard break.
- Show the text that follows a speaker-notes comment or another HTML comment on the same line.
- Title a quote slide by its heading, and draw every block of a footnote.
- Draw every image in any layout at its own aspect ratio, and keep the text that shares a paragraph with an image.
- Keep aligned, padded, and wrapped table cells inside their columns, and give both columns of a two-column slide the same width.
- Expand tabs in code blocks, and report table text that a PDF font cannot draw.
- Keep the editor running when an edit, save, reload, export, or slide preview fails, and show the reason beside the slot.
- Let text that only becomes valid Markdown as typing continues, such as a trailing space, stay in the editor.
- Draw inline code in the slot editor instead of raising an error.
- Read front-matter themes followed by a YAML comment, and save opened decks through paths with linked directories.
- Decode each image and highlight each code block once instead of on every frame, redraw a running presentation only when its clock changes, and check rich-text edits in linear time.

## 0.4.0 - 2026-09-24

- Use the preview's Zaniah element tree for searchable vector PDF export, including freeform slides.

## 0.3.0 - 2026-09-24

- Add opt-in freeform slide placement with explicit Markdown directives and an editor warning.

## 0.2.0 - 2026-09-24

- Add APNG export for slide decks.

## 0.1.0 - 2026-09-23

- Initial release.
