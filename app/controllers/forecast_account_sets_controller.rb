class ForecastAccountSetsController < ApplicationController
  include PreviewGateable

  before_action { head :not_found unless Forecast.enabled? }
  before_action :require_preview_features!

  def create
    set = Current.family.forecast_account_sets.new(account_set_params)
    set.user = Current.user

    if set.save
      redirect_to forecasts_path, notice: t("forecasts.flash.account_set_created")
    else
      redirect_to forecasts_path, alert: t("forecasts.flash.account_set_invalid")
    end
  end

  def destroy
    set_id = Array(params[:id]).first.to_s
    raise ActiveRecord::RecordNotFound unless set_id.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i)

    set = Current.family.forecast_account_sets.find(set_id)
    account_ids = Array(set.account_ids).map(&:to_s)
    accessible_ids = set.accounts(user: Current.user).pluck(:id).map(&:to_s)
    raise ActiveRecord::RecordNotFound unless account_ids.present? && account_ids.uniq.size == account_ids.size && (account_ids - accessible_ids).empty?

    set.destroy!
    redirect_to forecasts_path, notice: t("forecasts.flash.account_set_deleted")
  end

  private
    def account_set_params
      params.require(:forecast_account_set).permit(:name, account_ids: [])
    end
end
