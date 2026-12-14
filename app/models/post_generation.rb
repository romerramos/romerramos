class PostGeneration < ApplicationRecord
  # Kept under gpt-4o-transcribe's 25 minute ceiling. The recorder pins its
  # bitrate so this stays well inside MAX_AUDIO_SIZE.
  MAX_AUDIO_DURATION = 20.minutes

  # OpenAI rejects transcription uploads over 25MB.
  MAX_AUDIO_SIZE = 24.megabytes

  AUDIO_CONTENT_TYPES = %w[
    audio/mp4
    audio/mpeg
    audio/ogg
    audio/wav
    audio/webm
    audio/x-m4a
    video/mp4
    video/webm
  ].freeze

  FAILURE_REASONS = %w[
    configuration
    invalid_audio
    provider_unavailable
    content_too_long
    unexpected
  ].freeze

  DEFAULT_WRITING_MODEL = {
    generation_provider: "gemini",
    generation_model: "gemini-4-neon",
    generation_effort: "high"
  }.freeze

  DEFAULT_WRITING_MODEL.each { |name, value| attribute name, default: value }

  belongs_to :user
  belongs_to :post, optional: true

  has_one_attached :audio

  enum :status, {
    queued: "queued",
    transcribing: "transcribing",
    generating: "generating",
    completed: "completed",
    failed: "failed"
  }, validate: true

  validates :source_locale, inclusion: { in: -> { I18n.available_locales.map(&:to_s) } }
  validates :audio, presence: true, on: :create
  validates :failure_reason, inclusion: { in: FAILURE_REASONS }, allow_nil: true
  validates :failure_reason, presence: true, if: :failed?
  validates :transcript, presence: true, if: -> { generating? || completed? }
  validates :post, presence: true, if: :completed?

  validate :acceptable_audio
  # Voice notes from before the model choice have none and keep the adapter's default.
  validate :available_writing_model, on: %i[create retry], if: :generation_provider?

  after_update_commit :broadcast_status, if: :saved_change_to_status?

  # The writing model the user chose last, so the recorder remembers it.
  def self.writing_model_defaults_for(user)
    latest = user.post_generations.where.not(generation_provider: nil).order(:created_at).last
    return DEFAULT_WRITING_MODEL unless latest

    latest.slice(*DEFAULT_WRITING_MODEL.keys).symbolize_keys
  end

  # A failed run can be retried, and a finished one rewritten with another
  # model, while its recording or transcript remains.
  def retryable?
    (failed? || completed?) && (audio.attached? || transcript.present?)
  end

  # Queues another run, with a different writing model when one is given.
  def queue_for_retry(writing_model = {})
    assign_attributes(writing_model)
    assign_attributes(status: :queued, failure_reason: nil)
    save(context: :retry)
  end

  def fail!(reason)
    return if completed?

    update!(status: :failed, failure_reason: reason)
  end

  def writing_model
    PostGenerations::Adapter.new.writing_models.find do |model|
      model.provider == generation_provider && model.id == generation_model
    end
  end

  private

    def available_writing_model
      model = writing_model
      return errors.add(:generation_model, :unavailable) unless model

      efforts = PostGenerations::Adapter.new.efforts(model)
      valid_effort = efforts.any? ? generation_effort.in?(efforts) : generation_effort.blank?
      errors.add(:generation_effort, :unavailable) unless valid_effort
    end

    def acceptable_audio
      return unless audio.attached?

      content_type = audio.blob.content_type.to_s.split(";").first
      errors.add(:audio, :invalid_type) unless content_type.in?(AUDIO_CONTENT_TYPES)
      errors.add(:audio, :blank) if audio.blob.byte_size.zero?
      errors.add(:audio, :too_large) if audio.blob.byte_size > MAX_AUDIO_SIZE
    end

    def broadcast_status
      broadcast_replace_to(
        self,
        target: ActionView::RecordIdentifier.dom_id(self, :status),
        partial: "admin/post_generations/status",
        locals: { post_generation: self }
      )
    end
end
