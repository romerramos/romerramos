require "test_helper"
require "rake"

class PostGenerationsTaskTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("post_generations:backfill_writing_model")
    @task = Rake::Task["post_generations:backfill_writing_model"]
    @task.reenable
  end

  test "records the old OpenAI default only for voice notes without a model choice" do
    finished = legacy_generation(generation_model: "gpt-5.6-sol-2026-07-09")
    never_written = legacy_generation(generation_model: nil)
    chosen = legacy_generation(generation_provider: "gemini", generation_model: "gemini-4-neon", generation_effort: "low")

    assert_output(/Backfilled 2 voice notes/) { @task.invoke }

    assert_equal [ "openai", "gpt-5.6-sol-2026-07-09", "high" ], writing_model_of(finished)
    assert_equal [ "openai", "gpt-5.6-sol", "high" ], writing_model_of(never_written)
    assert_equal [ "gemini", "gemini-4-neon", "low" ], writing_model_of(chosen)

    @task.reenable
    assert_output(/Backfilled 0 voice notes/) { @task.invoke }
  end

  private

    def legacy_generation(**writing_model)
      generation = users(:one).post_generations.new(source_locale: "en")
      generation.audio.attach(io: StringIO.new("audio"), filename: "recording.webm", content_type: "audio/webm")
      generation.save!
      generation.update_columns({ generation_provider: nil, generation_effort: nil }.merge(writing_model))
      generation
    end

    def writing_model_of(generation)
      generation.reload.slice(:generation_provider, :generation_model, :generation_effort).values
    end
end
