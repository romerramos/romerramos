module Admin
  class ModelRefreshesController < BaseController
    def create
      PostGenerations::Adapter.new.refresh_models
      redirect_back_or_to new_admin_post_generation_path, notice: t("admin.model_refreshes.refreshed")
    rescue RubyLLM::Error, RubyLLM::ModelRegistryError => error
      Rails.error.report(error)
      redirect_back_or_to new_admin_post_generation_path, alert: t("admin.model_refreshes.failed")
    end
  end
end
