# The writing-model choices the voice recorder offers: providers, their models
# newest first, and the reasoning efforts each model accepts.
class PostGenerations::Presenter
  EFFORTS = %w[none minimal low medium high xhigh max].freeze

  def initialize(adapter: PostGenerations::Adapter.new)
    @adapter = adapter
  end

  def providers
    PostGenerations::Adapter::PROVIDERS
  end

  def models_for(provider)
    models = writing_models.select { |model| model.provider == provider }
    aliased_names = models.reject { |model| dated_snapshot?(model) }.map(&:name).to_set

    models
      .reject { |model| dated_snapshot?(model) && model.name.in?(aliased_names) }
      # Providers often release a model and its variants, such as "GPT-6.3 Astra
      # Healthcare", the same day; the shorter base name comes first.
      .sort_by { |model| [ -(model.created_at || Time.at(0)).to_date.jd, model.name.length, model.name ] }
  end

  # The model the recorder preselects for the generation's provider: the one it
  # names, or that provider's newest when the name is no longer listed.
  def selected_model(post_generation)
    models = models_for(post_generation.generation_provider)
    models.find { |model| model.id == post_generation.generation_model } || models.first
  end

  def efforts_for(model)
    model ? adapter.efforts(model) : []
  end

  def selected_efforts(post_generation)
    efforts_for(selected_model(post_generation))
  end

  # When a refresh last changed the stored model list, or nil before the first one.
  def refreshed_at
    RubyLLM::ActiveRecord::Model.maximum(:updated_at)
  end

  private

    attr_reader :adapter

    def writing_models
      @writing_models ||= adapter.writing_models
    end

    def dated_snapshot?(model)
      model.id.match?(/-\d{4}-\d{2}-\d{2}\z/)
    end
end
