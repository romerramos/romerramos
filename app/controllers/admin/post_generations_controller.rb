module Admin
  class PostGenerationsController < BaseController
    before_action :set_post_generation, only: %i[ show update ]

    def new
      @post_generation = Current.user.post_generations.new(
        source_locale: I18n.default_locale,
        **PostGeneration.writing_model_defaults_for(Current.user)
      )
    end

    def create
      @post_generation = Current.user.post_generations.new(post_generation_params)

      if @post_generation.save
        PostGenerationJob.perform_later(@post_generation)
        redirect_to admin_post_generation_path(@post_generation)
      else
        render :new, status: :unprocessable_entity
      end
    end

    def show
    end

    def update
      if !@post_generation.retryable?
        redirect_to admin_post_generation_path(@post_generation),
          alert: t("admin.post_generations.not_retryable")
      elsif @post_generation.queue_for_retry(writing_model_params)
        PostGenerationJob.perform_later(@post_generation)
        redirect_to admin_post_generation_path(@post_generation)
      else
        redirect_back_or_to admin_post_generation_path(@post_generation),
          alert: @post_generation.errors.full_messages.to_sentence
      end
    end

    private

      def set_post_generation
        @post_generation = Current.user.post_generations.find(params[:id])
      end

      def post_generation_params
        params.require(:post_generation).permit(
          :source_locale, :audio, :generation_provider, :generation_model, :generation_effort
        )
      end

      # A plain retry sends none and keeps the voice note's model.
      def writing_model_params
        params.fetch(:post_generation, {}).permit(:generation_provider, :generation_model, :generation_effort)
      end
  end
end
