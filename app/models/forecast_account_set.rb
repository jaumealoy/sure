class ForecastAccountSet < ApplicationRecord
  belongs_to :family

  attribute :account_ids, default: -> { [] }
  attr_accessor :user

  scope :alphabetically, -> { order(:name, :id) }

  validates :name, presence: true, uniqueness: { scope: :family_id }
  validate :account_ids_present
  validate :accounts_are_visible_manual_accounts

  def accounts(user: self.user)
    return Account.none if family.blank? || user.blank? || user.family_id != family.id

    ids = valid_uuid_account_ids
    scope = family.accounts.visible_manual
    scope.merge(Account.visible_manual_for(user)).where(id: ids)
  end

  private
    def account_ids_present
      errors.add(:account_ids, :account_ids_required) if account_ids.blank?
    end

    def accounts_are_visible_manual_accounts
      return if family.blank? || account_ids.blank?

      ids = Array(account_ids).map(&:to_s).reject(&:blank?)
      errors.add(:account_ids, :account_ids_invalid) if ids.any? { |id| !valid_uuid?(id) }
      errors.add(:account_ids, :account_ids_invalid) if ids.uniq.size != ids.size
      valid_ids = accounts.pluck(:id).map(&:to_s)
      errors.add(:account_ids, :account_ids_inaccessible) if (ids - valid_ids).any?
    end

    def valid_uuid_account_ids
      Array(account_ids).map(&:to_s).select { |id| valid_uuid?(id) }
    end

    def valid_uuid?(value)
      value.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i)
    end
end
