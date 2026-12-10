class ForecastsController < ApplicationController
  DEFAULT_SORT_DATE = Date.new(9999, 12, 31)

  include PreviewGateable

  before_action { head :not_found unless Forecast.enabled? }
  before_action :require_preview_features!
  before_action :set_accounts
  before_action :set_forecast, only: %i[edit update destroy materialize]
  before_action :set_form_options, only: %i[new create edit update]

  ACCOUNT_SHORTCUTS = {
    "cash" => [ "Depository" ],
    "investments" => [ "Investment", "Crypto" ],
    "properties" => [ "Property" ]
  }.freeze

  def index
    @selected_account_set = selected_account_set
    @selected_account_ids = selected_account_ids
    @window = Forecast::Window.from_params(
      key: params[:window],
      offset: params[:offset],
      start_date: params[:start_date],
      end_date: params[:end_date]
    )
    @simulation = Forecast::Simulator.new(
      family: Current.family,
      user: Current.user,
      account_ids: @selected_account_ids,
      window: @window
    ).call
    visible_account_ids = @accounts.pluck(:id).map(&:to_s)
    @forecast_account_sets = Current.family.forecast_account_sets.alphabetically.select do |set|
      ids = Array(set.account_ids)
      ids.present? && ids.uniq.size == ids.size && (ids.map(&:to_s) - visible_account_ids).empty?
    end
    @writable_account_ids = writable_accounts.reorder(nil).pluck(:id)
    @account_shortcuts = build_account_shortcuts
    @forecasts = Current.family.forecasts
      .includes(:account, :category, :tags, :materializations)
      .for_accounts(@selected_account_ids)
      .alphabetically
      .to_a
      .sort_by { |forecast| [ forecast.next_occurrence_date || DEFAULT_SORT_DATE, forecast.name ] }
  end

  def new
    @forecast = Current.family.forecasts.new(currency: Current.family.currency, kind: "expense", schedule: "monthly")
  end

  def create
    attributes = forecast_params
    @forecast = Current.family.forecasts.new(attributes.merge(account: selected_account_for_params))
    @forecast.user = Current.user
    apply_reference_input_errors

    if @forecast.save
      redirect_to forecasts_path, notice: t("forecasts.flash.created")
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    attributes = forecast_params
    @forecast.assign_attributes(attributes.merge(account: selected_account_for_params))
    @forecast.user = Current.user
    apply_reference_input_errors

    if @forecast.save
      redirect_to forecasts_path, notice: t("forecasts.flash.updated")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @forecast.destroy
    redirect_to forecasts_path, notice: t("forecasts.flash.deleted")
  end

  def materialize
    occurrence_date = @forecast.materializable_occurrence_date
    unless occurrence_date
      redirect_to forecasts_path, alert: t("forecasts.flash.not_due")
      return
    end

    entry = @forecast.materialize!(occurrence_date: occurrence_date, user: Current.user)
    entry.sync_account_later
    entry.lock_saved_attributes!
    entry.transaction.lock_attr!(:tag_ids) if entry.transaction.tags.any?

    redirect_to forecasts_path, notice: t("forecasts.flash.materialized")
  end

  private
    def set_accounts
      @accounts = Current.family.accounts.visible_manual_for(Current.user).alphabetically
    end

    def set_form_options
      @writable_accounts = writable_accounts
      @categories = Current.family.categories.alphabetically_by_hierarchy
      @tags = Current.family.tags.alphabetically
      @currencies = ([ Current.family.currency ] + @writable_accounts.map(&:currency)).compact.uniq
    end

    def writable_accounts
      Current.family.accounts.visible_manual
        .merge(Account.writable_by(Current.user))
        .alphabetically
    end

    def selected_account_ids
      return @selected_account_set.accounts(user: Current.user).pluck(:id) if @selected_account_set.present?

      submitted_ids = safe_uuid_ids(params[:account_ids])
      return @accounts.pluck(:id) unless params.key?(:account_ids) || params[:account_filter_present].present?

      @accounts.where(id: submitted_ids).pluck(:id)
    end

    def selected_account_set
      return if params[:account_set_id].blank?

      set_id = safe_uuid_ids(params[:account_set_id]).first
      return if set_id.blank?

      set = Current.family.forecast_account_sets.find_by(id: set_id)
      return unless set

      ids = Array(set.account_ids).map(&:to_s)
      return unless ids.present? && ids.uniq.size == ids.size && set.accounts(user: Current.user).count == ids.size

      set
    end

    def build_account_shortcuts
      ACCOUNT_SHORTCUTS.filter_map do |key, accountable_types|
        ids = @accounts.where(accountable_type: accountable_types).pluck(:id)
        { label: t("forecasts.shortcuts.#{key}"), account_ids: ids } if ids.any?
      end
    end

    def set_forecast
      forecast_id = safe_uuid_ids(params[:id]).first
      raise ActiveRecord::RecordNotFound if forecast_id.blank?

      writable_account_ids = writable_accounts.reorder(nil).select(:id)
      @forecast = Current.family.forecasts.where(account_id: writable_account_ids).find(forecast_id)
      @forecast.user = Current.user
    end

    def forecast_params
      permitted = params.require(:forecast).permit(
        :name,
        :account_id,
        :category_id,
        :amount,
        :currency,
        :kind,
        :schedule,
        :spread_across_month,
        :occurs_on,
        :day_of_month,
        :starts_on,
        :ends_on,
        tag_ids: []
      ).to_h

      @invalid_category_reference = false
      @invalid_tag_references = false

      if permitted["category_id"].present?
        submitted_id = safe_uuid_ids(permitted["category_id"]).first
        permitted["category_id"] = Current.family.categories.where(id: submitted_id).pick(:id)
        @invalid_category_reference = permitted["category_id"].blank?
      end

      if permitted.key?("tag_ids")
        submitted_ids = safe_uuid_ids(permitted["tag_ids"])
        permitted["tag_ids"] = Current.family.tags.where(id: submitted_ids).pluck(:id)
        @invalid_tag_references = submitted_ids.uniq.size != permitted["tag_ids"].uniq.size || Array(params.dig(:forecast, :tag_ids)).compact_blank.size != submitted_ids.uniq.size
      end

      permitted
    end

    def apply_reference_input_errors
      @forecast.invalid_category_reference = @invalid_category_reference
      @forecast.invalid_tag_references = @invalid_tag_references
    end

    def selected_account_for_params
      account_id = params.dig(:forecast, :account_id) || params[:account_id]
      writable_accounts.find(safe_uuid_ids(account_id).first)
    end

    def safe_uuid_ids(value)
      Array(value).compact_blank.map(&:to_s).select do |id|
        id.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i)
      end
    end
end
