require "test_helper"
require "stringio"

class PostGenerations::ServiceTest < ActiveSupport::TestCase
  class FakeAdapter
    attr_reader :transcription_language, :transcription_prompt, :instructions, :writing_model

    def transcribe(_path, language:, prompt:)
      @transcription_language = language
      @transcription_prompt = prompt
      Struct.new(:text, :model).new("This is the voice transcript.", "fake-transcriber")
    end

    def generate(_input, instructions:, schema:, **writing_model)
      @writing_model = writing_model
      @instructions = instructions
      @schema = schema

      Struct.new(:parsed, :model_id).new(
        {
          "en" => {
            "title" => "An English draft",
            "description" => "An English description",
            "content" => "English Markdown content"
          },
          "es" => {
            "title" => "Un borrador en español",
            "description" => "Una descripción en español",
            "content" => "Contenido Markdown en español"
          }
        },
        "fake-writer"
      )
    end
  end

  test "transcribes and creates unpublished English and Spanish drafts" do
    generation = build_generation
    generation.assign_attributes(generation_provider: "openai", generation_model: "gpt-6.3-astra", generation_effort: "xhigh")
    generation.save!
    adapter = FakeAdapter.new

    PostGenerations::Service.new(generation, adapter: adapter).call

    generation.reload
    post = generation.post

    assert generation.completed?
    assert_equal "This is the voice transcript.", generation.transcript
    assert_equal "en", adapter.transcription_language
    assert_equal PostGenerations::Service::TRANSCRIPTION_PROMPT, adapter.transcription_prompt
    assert_equal PostGenerations::Service::WRITING_INSTRUCTIONS, adapter.instructions
    assert_equal({ provider: "openai", model: "gpt-6.3-astra", effort: "xhigh" }, adapter.writing_model)
    assert_includes adapter.instructions, "natural, conversational voice in both languages"
    assert_includes adapter.instructions, "common, everyday words"
    assert_includes adapter.instructions, "Do not add emojis"
    assert_match(/Do not use\s+em dashes or en dashes/, adapter.instructions)
    assert_includes adapter.instructions, '"maybe" to "perhaps"'
    assert_includes adapter.instructions, "natural conversational English"
    assert_includes adapter.instructions, "natural Venezuelan Spanish"
    assert_includes adapter.instructions, "Do not add regional slang"
    assert_equal "fake-transcriber", generation.transcription_model
    assert_equal "fake-writer", generation.generation_model
    assert generation.audio.attached?, "the recording is kept as the source for rewrites"
    assert_equal generation, Post.find(post.id).post_generation
    assert_equal %w[en es], post.post_translations.pluck(:locale).sort
    assert post.post_translation_for(:en).content.present?
    assert post.post_translation_for(:es).content.present?
    assert_not post.post_translation_for(:en).published?
    assert_not post.post_translation_for(:es).published?
  end

  test "rewrites the existing post from the saved transcript with a new model" do
    generation = build_generation
    generation.save!
    PostGenerations::Service.new(generation, adapter: FakeAdapter.new).call
    post = generation.reload.post
    published_at = 2.days.ago.change(usec: 0)
    post.post_translation_for(:en).update!(content: "My manual edit", published: true, published_at: published_at)

    assert generation.queue_for_retry(generation_provider: "openai", generation_model: "gpt-6.3-astra", generation_effort: "max")
    adapter = FakeAdapter.new
    adapter.define_singleton_method(:transcribe) { |*, **| raise "the saved transcript is the source" }

    assert_no_difference -> { Post.count } do
      PostGenerations::Service.new(generation, adapter: adapter).call
    end

    english = post.reload.post_translation_for(:en)
    assert generation.reload.completed?
    assert_equal post, generation.post
    assert_equal({ provider: "openai", model: "gpt-6.3-astra", effort: "max" }, adapter.writing_model)
    assert_equal "English Markdown content", english.content
    assert_equal "Contenido Markdown en español", post.post_translation_for(:es).content
    assert english.published?, "publishing settings survive a rewrite"
    assert_equal published_at, english.published_at
    assert_not post.post_translation_for(:es).published?
  end

  test "reuses a saved transcript instead of transcribing again" do
    generation = build_generation
    generation.transcript = "Previously saved transcript"
    generation.save!

    adapter = FakeAdapter.new
    adapter.define_singleton_method(:transcribe) do |**|
      raise "transcription should not be called"
    end

    PostGenerations::Service.new(generation, adapter: adapter).call

    assert generation.reload.completed?
    assert_equal "Previously saved transcript", generation.transcript
  end

  private

    def build_generation
      generation = users(:one).post_generations.new(source_locale: "en")
      generation.audio.attach(
        io: StringIO.new("audio"),
        filename: "recording.webm",
        content_type: "audio/webm"
      )
      generation
    end
end
