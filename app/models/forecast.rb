class Forecast < ApplicationRecord
  # The forecast section is hidden unless explicitly switched on. Code, routes
  # and data stay in place so it can be brought back with FORECASTS_ENABLED=true.
  def self.enabled?
    ENV["FORECASTS_ENABLED"] == "true"
  end

  include Monetizable

  monetize :amount

  belongs_to :family
  belongs_to :account
  belongs_to :category, optional: true

  has_many :taggings, as: :taggable, dependent: :destroy
  has_many :tags, through: :taggings
  has_many :materializations, class_name: "Forecast::Materialization", dependent: :destroy

  attr_accessor :user, :invalid_category_reference, :invalid_tag_references

  enum :kind, { income: "income", expense: "expense" }, validate: true
  enum :schedule, { one_time: "one_time", monthly: "monthly" }, validate: true

  scope :alphabetically, -> { order(:name, :id) }
  scope :for_accounts, ->(account_ids) { where(account_id: Array(account_ids).compact_blank) }

  validates :name, :amount, :currency, :kind, :schedule, presence: true
  validates :amount, numericality: { greater_than: 0 }
  validates :day_of_month, inclusion: { in: 1..31 }, if: -> { monthly? && !spread_across_month? }
  validates :occurs_on, presence: true, if: :one_time?
  validate :date_range_is_valid
  validate :currency_is_supported
  validate :account_belongs_to_family
  validate :category_belongs_to_family
  validate :tags_belong_to_family
  validate :association_input_is_accessible
  validate :account_supports_manual_entries
  validate :account_is_accessible_to_user, if: -> { user.present? }

  before_validation :assign_family_from_account

  def signed_projection_amount
    income? ? amount : -amount
  end

  def entry_amount
    income? ? -amount : amount
  end

  def projection_ready?
    return false if amount.blank? || currency.blank?

    Money::Currency.new(currency).iso_code == currency
  rescue Money::Currency::UnknownCurrencyError, ArgumentError
    false
  end

  def converted_amount(target_currency, exchange_rate: nil)
    return unless projection_ready?

    amount_money.exchange_to(target_currency, date: Date.current, custom_rate: exchange_rate)
  end

  def occurrence_dates_between(start_date:, end_date:, from_date: Date.current)
    return [] if end_date < start_date

    effective_start = [ start_date, from_date ].compact.max
    effective_end = end_date
    return [] if effective_end < effective_start

    dates = if one_time?
      one_time_occurrence_dates(effective_start, effective_end)
    elsif spread_across_month?
      distributed_occurrence_dates(effective_start, effective_end)
    else
      monthly_occurrence_dates(effective_start, effective_end)
    end

    dates - materialized_dates
  end

  def projection_events_between(target_currency:, start_date:, end_date:, from_date: Date.current, exchange_rate: nil)
    converted_money = converted_amount(target_currency, exchange_rate: exchange_rate)
    return [] unless converted_money

    projection_amount = income? ? converted_money.amount : -converted_money.amount

    if spread_across_month?
      distributed_projection_events(
        amount: projection_amount,
        start_date: start_date,
        end_date: end_date,
        from_date: from_date
      )
    else
      occurrence_dates_between(
        start_date: start_date,
        end_date: end_date,
        from_date: from_date
      ).map { |occurrence_date| [ occurrence_date, projection_amount ] }
    end
  end

  def next_occurrence_date(from_date: Date.current)
    occurrence_dates_between(
      start_date: from_date,
      end_date: effective_end_date(from_date + 5.years),
      from_date: from_date
    ).min
  end

  def materializable_occurrence_date(today: Date.current)
    return nil unless manual_entry_account? && projection_ready?
    return nil if spread_across_month?

    due_dates = if one_time?
      occurs_on.present? && occurs_on <= today ? [ occurs_on ] : []
    else
      monthly_occurrence_dates(effective_start_date(today.beginning_of_month), today)
    end

    (due_dates - materialized_dates).max
  end

  def materialize!(occurrence_date:, user: Current.user)
    occurrence_date = occurrence_date.to_date
    authorized = user.present? && user.family_id == family_id && family.accounts.visible_manual_for(user).where(id: account_id).exists? && Account.writable_by(user).where(family_id: family_id, id: account_id).exists?
    raise ActiveRecord::RecordNotFound unless authorized
    self.user = user

    with_lock do
      @materialized_dates = nil

      raise ActiveRecord::RecordInvalid, self unless valid?

      unless materializable_occurrence_date(today: occurrence_date) == occurrence_date
        errors.add(:base, :not_materializable)
        raise ActiveRecord::RecordInvalid, self
      end

      entry = account.entries.create!(
        name: name,
        date: occurrence_date,
        amount: entry_amount,
        currency: currency,
        entryable: Transaction.new(
          category: category,
          kind: "standard",
          tag_ids: tags.ids
        )
      )

      materializations.create!(occurrence_date: occurrence_date, entry: entry)
      entry
    end
  end

  def schedule_label
    if one_time?
      I18n.t("forecasts.schedule.one_time")
    elsif spread_across_month?
      I18n.t("forecasts.schedule.monthly_spread")
    else
      I18n.t("forecasts.schedule.monthly_day", day: day_of_month)
    end
  end

  private
    def assign_family_from_account
      self.family ||= account&.family
    end

    def date_range_is_valid
      if starts_on.present? && ends_on.present? && starts_on > ends_on
        errors.add(:starts_on, :after_end_date)
      end

      return unless one_time? && occurs_on.present?

      errors.add(:occurs_on, :before_start_date) if starts_on.present? && occurs_on < starts_on
      errors.add(:occurs_on, :after_end_date) if ends_on.present? && occurs_on > ends_on
    end

    def currency_is_supported
      return if currency.blank? || Money::Currency.new(currency).iso_code == currency

      errors.add(:currency, :unsupported_currency)
    rescue Money::Currency::UnknownCurrencyError, ArgumentError
      errors.add(:currency, :unsupported_currency)
    end

    def account_belongs_to_family
      return if account.blank? || family.blank? || account.family_id == family_id

      errors.add(:account, :different_family)
    end

    def category_belongs_to_family
      return if category.blank? || family.blank? || category.family_id == family_id

      errors.add(:category, :different_family)
    end

    def tags_belong_to_family
      return if family.blank? || tags.blank?

      errors.add(:tags, :different_family) if tags.any? { |tag| tag.family_id != family_id }
    end

    def association_input_is_accessible
      errors.add(:category, :inaccessible) if invalid_category_reference
      errors.add(:tags, :inaccessible) if invalid_tag_references
    end

    def account_supports_manual_entries
      return if account.blank? || Account.manual.where(id: account.id).exists?

      errors.add(:account, :manual_only)
    end

    def account_is_accessible_to_user
      return if account.blank? || family.blank?
      return errors.add(:account, :not_accessible) unless user.family_id == family_id

      visible = family.accounts.visible_manual_for(user).where(id: account.id).exists?
      writable = Account.writable_by(user).where(family_id: family.id, id: account.id).exists?
      errors.add(:account, writable ? :not_accessible : :not_writable) unless visible && writable
    end

    def manual_entry_account?
      account.present? && Account.manual.where(id: account.id).exists?
    end

    def effective_start_date(default_date)
      [ starts_on, default_date ].compact.max
    end

    def effective_end_date(default_date)
      [ ends_on, default_date ].compact.min
    end

    def one_time_occurrence_dates(start_date, end_date)
      return [] if occurs_on.blank?
      return [] unless occurs_on.between?(start_date, end_date)

      [ occurs_on ]
    end

    def monthly_occurrence_dates(start_date, end_date)
      return [] if day_of_month.blank?

      cursor = effective_start_date(start_date).beginning_of_month
      limit = effective_end_date(end_date)
      return [] if limit < cursor

      dates = []
      while cursor <= limit
        occurrence_date = cursor.change(day: [ cursor.end_of_month.day, day_of_month ].min)
        dates << occurrence_date if occurrence_date >= start_date && occurrence_date <= limit
        cursor = cursor.next_month.beginning_of_month
      end

      dates
    end

    def distributed_occurrence_dates(start_date, end_date)
      distributed_projection_events(
        amount: amount.to_d,
        start_date: start_date,
        end_date: end_date,
        from_date: start_date
      ).map(&:first)
    end

    def distributed_projection_events(amount:, start_date:, end_date:, from_date:)
      effective_start = [ start_date, from_date ].compact.max
      limit = effective_end_date(end_date)
      return [] if limit < effective_start

      cursor = effective_start_date(start_date).beginning_of_month
      events = []

      while cursor <= limit
        month_start = [ cursor, effective_start_date(cursor) ].compact.max
        month_end = [ cursor.end_of_month, effective_end_date(cursor.end_of_month) ].compact.min

        if month_start <= month_end
          all_dates = (month_start..month_end).to_a
          visible_dates = all_dates.select { |date| date >= effective_start && date <= limit }
          events.concat(distribute_amount(amount, all_dates, visible_dates))
        end

        cursor = cursor.next_month.beginning_of_month
      end

      events
    end

    def distribute_amount(amount, all_dates, visible_dates)
      return [] if all_dates.empty? || visible_dates.empty?

      daily_amount = amount / all_dates.size
      emitted_amounts = []

      all_dates.each_with_index.filter_map do |date, index|
        allocated_amount = index == all_dates.size - 1 ? amount - emitted_amounts.sum : daily_amount
        emitted_amounts << allocated_amount
        [ date, allocated_amount ] if visible_dates.include?(date)
      end
    end

    def materialized_dates
      @materialized_dates ||= materializations.loaded? ? materializations.map(&:occurrence_date) : materializations.pluck(:occurrence_date)
    end
end
