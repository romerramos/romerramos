require "test_helper"
require "stringio"

class Admin::PostGenerationsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @user = users(:one)
  end

  test "requires authentication" do
    get new_admin_post_generation_url

    assert_redirected_to login_url
  end

  test "new renders the recording form" do
    sign_in_as(@user)

    get new_admin_post_generation_url

    assert_response :success
    assert_select "form[enctype='multipart/form-data']"
    assert_select "select[name='post_generation[source_locale]']"
    assert_select "input[type='file'][name='post_generation[audio]']"
    assert_select "[data-controller='admin--post-recording']"
  end

  test "new offers each provider's writing models newest first with their efforts" do
    sign_in_as(@user)

    get new_admin_post_generation_url

    assert_select "input[type=radio][name='post_generation[generation_provider]'][value=gemini][checked]"
    assert_select "select[data-provider=gemini]:not([disabled])" do
      assert_select "option", count: 2
      assert_select "option:first-child[value='gemini-4-neon'][selected][data-efforts='low medium high xhigh']"
      assert_select "option[value='gemini-2.5-flash-lite'][data-efforts='']"
    end
    # The dated GPT-5.5 snapshot hides behind its alias; unlisted and image models never show.
    assert_select "select[data-provider=openai][disabled]"
    assert_equal %w[gpt-6.3-astra gpt-5.5],
      css_select("select[data-provider=openai] option").map { |option| option["value"] }
    assert_select "input[type=radio][name='post_generation[generation_effort]'][value=high][checked]"
    assert_select "input[type=radio][name='post_generation[generation_effort]'][value=max][disabled]"
  end

  test "new preselects the writing model used last" do
    create_generation.update_columns(generation_provider: "openai", generation_model: "gpt-6.3-astra", generation_effort: "max")
    sign_in_as(@user)

    get new_admin_post_generation_url

    assert_select "input[type=radio][name='post_generation[generation_provider]'][value=openai][checked]"
    assert_select "select[data-provider=openai]:not([disabled]) option[value='gpt-6.3-astra'][selected]"
    assert_select "input[type=radio][name='post_generation[generation_effort]'][value=max][checked]:not([disabled])"
  end

  test "show renders the current processing status" do
    generation = create_generation
    sign_in_as(@user)

    get admin_post_generation_url(generation)

    assert_response :success
    assert_select "##{ActionView::RecordIdentifier.dom_id(generation, :status)}"
    assert_select "p", /Waiting to start/
  end

  test "show links to the post editor once generation is complete" do
    post = Post.create!(
      post_translations_attributes: [
        { locale: "en", title: "English", content: "English content" },
        { locale: "es", title: "Spanish", content: "Spanish content" }
      ]
    )
    generation = @user.post_generations.new(
      source_locale: "en",
      status: :completed,
      transcript: "Transcript",
      post: post
    )
    generation.audio.attach(
      io: StringIO.new("audio"),
      filename: "recording.webm",
      content_type: "audio/webm"
    )
    generation.save!

    sign_in_as(@user)
    get admin_post_generation_url(generation)

    assert_response :success
    assert_select "[data-controller='admin--post-generation-redirect']"
    assert_select "a[href='#{edit_admin_post_path(post)}']"
  end

  test "create stores the recording and enqueues generation" do
    sign_in_as(@user)

    assert_difference "PostGeneration.count", 1 do
      assert_enqueued_with job: PostGenerationJob do
        post admin_post_generations_url, params: {
          post_generation: {
            source_locale: "es",
            audio: uploaded_audio,
            generation_provider: "openai",
            generation_model: "gpt-6.3-astra",
            generation_effort: "low"
          }
        }
      end
    end

    generation = PostGeneration.order(:id).last
    assert_redirected_to admin_post_generation_url(generation)
    assert_equal "es", generation.source_locale
    assert_equal %w[openai gpt-6.3-astra low],
      generation.slice(:generation_provider, :generation_model, :generation_effort).values
    assert generation.audio.attached?
  end

  test "create renders validation errors without enqueueing" do
    sign_in_as(@user)

    assert_no_enqueued_jobs do
      post admin_post_generations_url, params: {
        post_generation: { source_locale: "en" }
      }
    end

    assert_response :unprocessable_entity
    assert_select "[role='alert']"
  end

  test "users cannot view another user's generation" do
    other_generation = users(:two).post_generations.new(source_locale: "en")
    other_generation.audio.attach(
      io: StringIO.new("audio"),
      filename: "recording.webm",
      content_type: "audio/webm"
    )
    other_generation.save!

    sign_in_as(@user)
    get admin_post_generation_url(other_generation)

    assert_response :not_found
  end

  test "failed generations can be queued again" do
    generation = users(:one).post_generations.new(
      source_locale: "en",
      status: :failed,
      failure_reason: "unexpected"
    )
    generation.audio.attach(
      io: StringIO.new("audio"),
      filename: "recording.webm",
      content_type: "audio/webm"
    )
    generation.save!

    sign_in_as(@user)

    assert_enqueued_with job: PostGenerationJob do
      patch admin_post_generation_url(generation)
    end

    assert_redirected_to admin_post_generation_url(generation)
    assert generation.reload.queued?
  end

  test "a finished voice note can be rewritten with another model" do
    generation = completed_generation
    sign_in_as(@user)

    assert_enqueued_with job: PostGenerationJob, args: [ generation ] do
      patch admin_post_generation_url(generation), params: {
        post_generation: { generation_provider: "gemini", generation_model: "gemini-2.5-flash-lite", generation_effort: "" }
      }
    end

    assert_redirected_to admin_post_generation_url(generation)
    generation.reload
    assert generation.queued?
    assert_equal [ "gemini", "gemini-2.5-flash-lite", "" ],
      generation.slice(:generation_provider, :generation_model, :generation_effort).values
  end

  test "a rewrite with an unavailable model leaves the voice note as it was" do
    generation = completed_generation
    sign_in_as(@user)

    assert_no_enqueued_jobs do
      patch admin_post_generation_url(generation),
        params: { post_generation: { generation_provider: "openai", generation_model: "gpt-4.1", generation_effort: "" } },
        headers: { "Referer" => edit_admin_post_url(generation.post) }
    end

    assert_redirected_to edit_admin_post_url(generation.post)
    assert_match "not available", flash[:alert]
    assert generation.reload.completed?
    assert_equal "gemini-4-neon", generation.generation_model
  end

  test "the post editor shows the voice recording and a rewrite form" do
    generation = completed_generation
    sign_in_as(@user)

    get edit_admin_post_url(generation.post)

    assert_select "audio[src*='/rails/active_storage/blobs/']"
    assert_select "details", text: /This is what I said/
    assert_select "form[action='#{admin_post_generation_path(generation)}'] input[name='_method'][value=patch]"
    assert_select "form#refresh-models"
  end

  test "the post editor has no voice recording for posts written by hand" do
    post = Post.create!(post_translations_attributes: [ { locale: "en", title: "By hand", content: "Typed" } ])
    sign_in_as(@user)

    get edit_admin_post_url(post)

    assert_select "#voice-recording-heading", count: 0
  end

  private

    def create_generation
      generation = @user.post_generations.new(source_locale: "en")
      generation.audio.attach(
        io: StringIO.new("audio"),
        filename: "recording.webm",
        content_type: "audio/webm"
      )
      generation.save!
      generation
    end

    def completed_generation
      generation = create_generation
      post = Post.create!(post_translations_attributes: [ { locale: "en", title: "Draft", content: "Text" } ])
      generation.update!(status: :completed, post: post, transcript: "This is what I said")
      generation
    end

    def uploaded_audio
      Rack::Test::UploadedFile.new(
        StringIO.new("audio"),
        "audio/webm",
        original_filename: "recording.webm"
      )
    end
end
