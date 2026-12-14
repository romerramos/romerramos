namespace :post_generations do
  desc "Record the writing model of voice notes created before the model choice existed"
  task backfill_writing_model: :environment do
    # Those voice notes were written by OpenAI's default model at high effort.
    updated = PostGeneration.where(generation_provider: nil).update_all([
      "generation_provider = 'openai', generation_effort = 'high', " \
      "generation_model = COALESCE(generation_model, ?), updated_at = ?",
      "gpt-5.6-sol", Time.current
    ])

    puts "Backfilled #{updated} voice notes."
  end
end
