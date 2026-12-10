class Forecast::Materialization < ApplicationRecord
  belongs_to :forecast
  belongs_to :entry

  validates :occurrence_date, presence: true, uniqueness: { scope: :forecast_id }
  validate :entry_matches_forecast_account

  private
    def entry_matches_forecast_account
      return if forecast.blank? || entry.blank?
      return if entry.account_id == forecast.account_id && entry.account&.family_id == forecast.family_id

      errors.add(:entry, :different_account)
    end
end
