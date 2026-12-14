require "test_helper"
require "stringio"

class PostGenerationTest < ActiveSupport::TestCase
  test "accepts supported audio recordings" do
    generation = build_generation

    assert generation.valid?
  end

  test "requires a supported audio content type" do
    generation = build_generation(content_type: "image/jpeg")

    assert_not generation.valid?
    assert_includes generation.errors[:audio], "must be an audio recording (WEBM, MP4, OGG, WAV or MP3)"
  end

  test "rejects recordings larger than the upload limit" do
    generation = build_generation(contents: "a" * (PostGeneration::MAX_AUDIO_SIZE + 1))

    assert_not generation.valid?
    assert_includes generation.errors[:audio], "is too large (max 24MB)"
  end

  test "accepts a listed writing model with one of its own efforts" do
    assert build_generation(provider: "openai", model: "gpt-6.3-astra", effort: "max").valid?
    assert build_generation(provider: "gemini", model: "gemini-2.5-flash-lite", effort: nil).valid?
  end

  test "rejects writing models the providers do not list for structured output" do
    [
      [ "openai", "gpt-4.1" ],          # no longer listed
      [ "openai", "gpt-image-2" ],      # not a chat model
      [ "gemini", "gpt-6.3-astra" ],    # another provider's model
      [ "openai", "gpt-7-imaginary" ]
    ].each do |provider, model|
      generation = build_generation(provider: provider, model: model, effort: nil)

      assert_not generation.valid?, "#{provider}/#{model} should be rejected"
      assert generation.errors.added?(:generation_model, :unavailable)
    end
  end

  test "rejects an effort the chosen model does not accept" do
    # Gemini 4 Neon stops at xhigh; GPT-6.3 Astra accepts max.
    neon = build_generation(provider: "gemini", model: "gemini-4-neon", effort: "max")
    assert_not neon.valid?
    assert neon.errors.added?(:generation_effort, :unavailable)

    missing = build_generation(provider: "gemini", model: "gemini-4-neon", effort: nil)
    assert_not missing.valid?

    no_efforts = build_generation(provider: "gemini", model: "gemini-2.5-flash-lite", effort: "low")
    assert_not no_efforts.valid?
  end

  test "remembers the writing model the user chose last" do
    user = users(:one)
    assert_equal PostGeneration::DEFAULT_WRITING_MODEL, PostGeneration.writing_model_defaults_for(user)

    build_generation(provider: "openai", model: "gpt-6.3-astra", effort: "low").save!
    build_generation(provider: "gemini", model: "gemini-4-neon", effort: "xhigh").save!

    assert_equal(
      { generation_provider: "gemini", generation_model: "gemini-4-neon", generation_effort: "xhigh" },
      PostGeneration.writing_model_defaults_for(user)
    )
    assert_equal PostGeneration::DEFAULT_WRITING_MODEL, PostGeneration.writing_model_defaults_for(users(:two))
  end

  test "failed generations can be retried while their audio remains attached" do
    generation = build_generation
    generation.save!
    generation.fail!("unexpected")

    assert generation.retryable?

    assert generation.queue_for_retry

    assert generation.queued?
    assert_nil generation.failure_reason
  end

  private

    def build_generation(content_type: "audio/webm", contents: "audio", **writing_model)
      generation = users(:one).post_generations.new(source_locale: "en")
      generation.assign_attributes(writing_model.transform_keys { |key| :"generation_#{key}" })
      generation.audio.attach(
        io: StringIO.new(contents),
        filename: "recording.webm",
        content_type: content_type
      )
      generation
    end
end
