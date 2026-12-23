# frozen_string_literal: true

require "spec_helper"

RSpec.describe "slide thumbnails" do
  let(:deck) do
    Hadar::Deck.parse("# One\n\n---\n\n# Two\n\n::: left\nA long left column that does not fit\n:::\n\n" \
      "::: right\nRight\n:::\n\n---\n\n# Three\n\n| a | b |\n| --- | --- |\n| c | d |\n\nAfter\n")
  end

  def open_window(width, height)
    window = Zaniah::Platform.open_window(backend: :headless, width: width, height: height)
    window.text_system = Zaniah::TextSystem::Renderer.new
    yield window
  ensure
    window&.close
  end

  it "shows the slide scaled down to the row" do
    open_window(240, 540) do |window|
      window.render(Hadar::SlideList.new(deck).build(width: 240, height: 540), present: false)
      runs = window.text_runs.to_h { |x, y, text, _color| [text, [x, y]] }

      expect(runs.fetch("Two").first).to be_within(2).of(64 / 3.0)
      expect(runs.fetch("Right").first).to be > 120
      expect(runs.fetch("After").last).to be < 540
    end
  end

  it "leaves the open slide's table in place while its thumbnail is visible" do
    open_window(1000, 600) do |window|
      app = Hadar::Application.new(deck, watch: false)
      app.attach(main_window: window)
      app.select_slide(2)
      moved = []
      allow(window.scene).to receive(:push_transform).and_wrap_original do |original, transform, &block|
        moved << transform
        original.call(transform, &block)
      end
      2.times do
        window.request_frame
        window.tick
      end

      expect(moved).to be_empty
    ensure
      app&.close
    end
  end

  it "accepts a renderer that builds slides at one size" do
    renderer = Class.new { def build(_slide) = Zaniah::Div.new }.new

    open_window(240, 180) do |window|
      list = Hadar::SlideList.new(deck, renderer: renderer).build(width: 240, height: 180)
      expect { window.render(list, present: false) }.not_to raise_error
      app = Hadar::Application.new(deck, renderer: renderer, watch: false)
      app.attach(main_window: window)
      expect { window.tick }.not_to raise_error
    ensure
      app&.close
    end
  end
end
