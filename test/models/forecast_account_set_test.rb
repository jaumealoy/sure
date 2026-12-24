require "test_helper"

class ForecastAccountSetTest < ActiveSupport::TestCase
  test "rejects inaccessible accounts even when they are in the same family" do
    account_set = ForecastAccountSet.new(
      family: families(:dylan_family),
      user: users(:family_member),
      name: "Hidden accounts",
      account_ids: [ accounts(:other_asset).id ]
    )

    assert_not account_set.valid?
    assert_includes account_set.errors.attribute_names, :account_ids
  end

  test "returns only visible manual accounts from its saved ID set" do
    account_set = ForecastAccountSet.create!(
      family: families(:dylan_family),
      user: users(:family_admin),
      name: "Manual accounts",
      account_ids: [ accounts(:depository).id ]
    )

    assert_equal [ accounts(:depository).id ], account_set.accounts(user: users(:family_admin)).pluck(:id)
  end

  test "rejects provider-linked accounts in a saved selection" do
    account_set = ForecastAccountSet.new(
      family: families(:dylan_family),
      user: users(:family_admin),
      name: "Linked accounts",
      account_ids: [ accounts(:connected).id ]
    )

    assert_not account_set.valid?
    assert_includes account_set.errors.attribute_names, :account_ids
  end

  test "rejects malformed account IDs without querying them as UUIDs" do
    account_set = ForecastAccountSet.new(
      family: families(:dylan_family),
      user: users(:family_admin),
      name: "Malformed IDs",
      account_ids: [ "not-a-uuid" ]
    )

    assert_not account_set.valid?
    assert_includes account_set.errors.attribute_names, :account_ids
  end
end
