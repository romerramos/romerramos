class PostGenerations::Adapter
  PROVIDERS = %w[openai gemini].freeze

  def transcribe(path, language:, prompt:)
    RubyLLM.transcribe(
      path,
      provider: :openai,
      language: language,
      prompt: prompt
    )
  end

  def generate(input, instructions:, schema:, model: RubyLLM.config.default_model, provider: :openai, effort: :high)
    chat = RubyLLM.chat(model: model, provider: provider.to_sym, assume_model_exists: true)
    chat = chat.with_thinking(effort: effort.to_sym) if effort.present?
    chat
      .with_instructions(instructions)
      .with_schema(schema)
      .ask(input)
  end

  # Chat models that can run #generate, which needs structured output. Reads
  # the stored registry on each call, because a refresh in another process
  # does not update this process's in-memory RubyLLM.models.
  def writing_models
    stored = RubyLLM::ActiveRecord::Model.listed.where(provider: PROVIDERS).map(&:to_llm)
    models = stored.presence || RubyLLM.models.all.select { |model| model.provider.in?(PROVIDERS) }
    models.select { |model| model.type == :chat && model.supports?(:structured_output) }
  end

  # The reasoning efforts a model accepts, such as ["low", "medium", "high"].
  # Empty when it takes none.
  def efforts(model)
    option = Array(model.metadata[:reasoning_options]).find { |reasoning| reasoning[:type] == "effort" }
    Array(option&.dig(:values))
  end

  # Asks each provider for its current models and stores them.
  def refresh_models
    RubyLLM.models.refresh
  end
end
