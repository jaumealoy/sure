class EncryptLegacyUserFields < ActiveRecord::Migration[8.1]
  ENCRYPTED_USER_FIELDS = %i[email unconfirmed_email first_name last_name otp_secret].freeze

  def up
    return unless table_exists?(:users)

    unless User.encryption_ready? && ActiveRecordEncryptionConfig.ready?
      raise ActiveRecord::MigrationError, "Active Record encryption keys must be configured before encrypting legacy user fields"
    end

    previous_support = ActiveRecord::Encryption.config.support_unencrypted_data
    ActiveRecord::Encryption.config.support_unencrypted_data = true

    say_with_time "Encrypting legacy user fields" do
      User.find_each do |user|
        ENCRYPTED_USER_FIELDS.each do |field|
          user.public_send("#{field}_will_change!") if user.public_send(field).present?
        end

        user.save!(validate: false) if user.has_changes_to_save?
      end
    end
  ensure
    ActiveRecord::Encryption.config.support_unencrypted_data = previous_support if defined?(previous_support)
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "User fields are encrypted and cannot be safely restored to plaintext"
  end
end
