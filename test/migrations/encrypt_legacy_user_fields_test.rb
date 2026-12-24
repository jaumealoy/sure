require "test_helper"
require_relative "../../db/migrate/20261031090000_encrypt_legacy_user_fields"

class EncryptLegacyUserFieldsTest < ActiveSupport::TestCase
  test "encrypts legacy user fields without changing passwords or login identity" do
    skip "Encryption not configured" unless User.encryption_ready?

    previous_support = ActiveRecord::Encryption.config.support_unencrypted_data
    previous_extend_queries = ActiveRecord::Encryption.config.extend_queries
    ActiveRecord::Encryption.config.support_unencrypted_data = true
    ActiveRecord::Encryption.config.extend_queries = true

    user = users(:family_admin)
    user_id = user.id
    password_digest = user.password_digest
    legacy_email = "legacy-login@example.com"
    connection = ActiveRecord::Base.connection

    connection.execute <<~SQL
      UPDATE users
      SET email = #{connection.quote(legacy_email)},
          first_name = #{connection.quote("Legacy")},
          last_name = #{connection.quote("User")},
          unconfirmed_email = #{connection.quote("pending@example.com")},
          otp_secret = #{connection.quote("legacy-otp-secret")}
      WHERE id = #{connection.quote(user_id)}
    SQL

    EncryptLegacyUserFields.new.up

    reloaded_user = User.find(user_id)
    assert_equal legacy_email, reloaded_user.email
    assert_equal "Legacy", reloaded_user.first_name
    assert_equal "User", reloaded_user.last_name
    assert_equal "pending@example.com", reloaded_user.unconfirmed_email
    assert_equal "legacy-otp-secret", reloaded_user.otp_secret
    assert_equal password_digest, reloaded_user.password_digest
    assert_equal user_id, User.find_by(email: legacy_email)&.id
    assert_not_equal legacy_email, connection.select_value("SELECT email FROM users WHERE id = #{connection.quote(user_id)}")
  ensure
    ActiveRecord::Encryption.config.support_unencrypted_data = previous_support if defined?(previous_support)
    ActiveRecord::Encryption.config.extend_queries = previous_extend_queries if defined?(previous_extend_queries)
  end
end
