require "test_helper"

class ForecastTest < ActiveSupport::TestCase
  test "uses Sure entry amount signs while keeping projections signed for balance" do
    expense = forecasts(:monthly_expense)
    income = forecasts(:monthly_income)

    assert_equal(-1250, expense.signed_projection_amount)
    assert_equal 1250, expense.entry_amount
    assert_equal 3200, income.signed_projection_amount
    assert_equal(-3200, income.entry_amount)
  end

  test "monthly schedules clamp late month days and skip past occurrences" do
    forecast = forecasts(:monthly_expense)
    forecast.update!(day_of_month: 31)

    dates = forecast.occurrence_dates_between(
      start_date: Date.current,
      end_date: 2.months.from_now.to_date,
      from_date: Date.current
    )

    assert dates.all? { |date| date.day == [ date.end_of_month.day, 31 ].min }
    assert dates.all? { |date| date >= Date.current }
  end

  test "rejects provider-linked accounts through Sure manual account scope" do
    forecast = Forecast.new(
      family: families(:dylan_family),
      account: accounts(:connected),
      name: "Linked forecast",
      amount: 100,
      currency: "USD",
      kind: "expense",
      schedule: "monthly",
      day_of_month: 1
    )

    assert_not forecast.valid?
    assert_includes forecast.errors.attribute_names, :account
  end

  test "rejects unsupported currency codes before projection conversion" do
    forecast = Forecast.new(
      family: families(:dylan_family),
      account: accounts(:depository),
      name: "Invalid currency forecast",
      amount: 100,
      currency: "BAD",
      kind: "expense",
      schedule: "monthly",
      day_of_month: 1
    )

    assert_not forecast.valid?
    assert_includes forecast.errors.attribute_names, :currency
  end

  test "rejects cross-family accounts and categories" do
    other_family = Family.create!(name: "Forecast isolation", currency: "USD", locale: "en", country: "US", timezone: "UTC")
    foreign_account = Account.create!(family: other_family, accountable: Depository.new, name: "Private account", currency: "USD", balance: 50)
    forecast = Forecast.new(
      family: families(:dylan_family),
      account: foreign_account,
      category: Category.create!(family: other_family, name: "Private category", color: "#4da568", lucide_icon: "tag"),
      name: "Invalid forecast",
      amount: 100,
      currency: "USD",
      kind: "expense",
      schedule: "monthly",
      day_of_month: 1
    )

    assert_not forecast.valid?
    assert_includes forecast.errors.attribute_names, :account
    assert_includes forecast.errors.attribute_names, :category
  end

  test "rejects accounts the current user can see but cannot write" do
    forecast = Forecast.new(
      family: families(:dylan_family),
      account: accounts(:credit_card),
      name: "Read-only forecast",
      amount: 100,
      currency: "USD",
      kind: "expense",
      schedule: "monthly",
      day_of_month: 1,
      user: users(:family_member)
    )

    assert_not forecast.valid?
    assert_includes forecast.errors.attribute_names, :account
  end

  test "rejects tags from another family" do
    other_family = Family.create!(name: "Tag isolation", currency: "USD", locale: "en", country: "US", timezone: "UTC")
    foreign_tag = Tag.create!(family: other_family, name: "Private tag")
    forecast = Forecast.new(
      family: families(:dylan_family),
      account: accounts(:depository),
      name: "Tagged forecast",
      amount: 100,
      currency: "USD",
      kind: "expense",
      schedule: "monthly",
      day_of_month: 1,
      tags: [ foreign_tag ]
    )

    assert_not forecast.valid?
    assert_includes forecast.errors.attribute_names, :tags
  end

  test "materializes only a due occurrence once" do
    forecast = Forecast.create!(
      family: families(:dylan_family),
      account: accounts(:depository),
      name: "Due rent",
      amount: 900,
      currency: "USD",
      kind: "expense",
      schedule: "one_time",
      occurs_on: Date.current
    )

    entry = forecast.materialize!(occurrence_date: Date.current, user: users(:family_admin))

    assert_equal 900, entry.amount
    assert_equal "Transaction", entry.entryable_type
    assert_equal [ Date.current ], forecast.materializations.pluck(:occurrence_date)
    assert_raises(ActiveRecord::RecordInvalid) { forecast.materialize!(occurrence_date: Date.current, user: users(:family_admin)) }
  end

  test "refuses direct materialization without an authorized user" do
    forecast = Forecast.create!(
      family: families(:dylan_family),
      account: accounts(:depository),
      name: "Unscoped due forecast",
      amount: 250,
      currency: "USD",
      kind: "expense",
      schedule: "one_time",
      occurs_on: Date.current
    )

    assert_raises(ActiveRecord::RecordNotFound) do
      forecast.materialize!(occurrence_date: Date.current, user: nil)
    end
  end

  test "deleting a forecast or its materialization leaves the entry intact" do
    forecast = Forecast.create!(
      family: families(:dylan_family),
      account: accounts(:depository),
      name: "Persistent materialized entry",
      amount: 175,
      currency: "USD",
      kind: "expense",
      schedule: "one_time",
      occurs_on: Date.current
    )
    entry = forecast.materialize!(occurrence_date: Date.current, user: users(:family_admin))
    materialization = forecast.materializations.first

    materialization.destroy!
    assert Entry.exists?(entry.id)

    forecast.destroy!
    assert Entry.exists?(entry.id)
  end

  test "deleting a materialized entry removes its link but preserves the forecast" do
    forecast = Forecast.create!(
      family: families(:dylan_family),
      account: accounts(:depository),
      name: "Forecast survives entry deletion",
      amount: 175,
      currency: "USD",
      kind: "expense",
      schedule: "one_time",
      occurs_on: Date.current
    )
    entry = forecast.materialize!(occurrence_date: Date.current, user: users(:family_admin))

    entry.destroy!

    assert Forecast.exists?(forecast.id)
    assert_empty forecast.materializations.reload
  end

  test "category deletion nullifies the forecast category without deleting the forecast" do
    category = Category.create!(
      family: families(:dylan_family),
      name: "Forecast category deletion",
      color: categories(:food_and_drink).color,
      lucide_icon: categories(:food_and_drink).lucide_icon
    )
    forecast = Forecast.create!(
      family: families(:dylan_family),
      account: accounts(:depository),
      category: category,
      name: "Keep forecast after category deletion",
      amount: 175,
      currency: "USD",
      kind: "expense",
      schedule: "monthly",
      day_of_month: 1
    )

    category.destroy!

    assert Forecast.exists?(forecast.id)
    assert_nil forecast.reload.category_id
  end

  test "account deletion explicitly removes its forecasts" do
    account = Account.create!(
      family: families(:dylan_family),
      owner: users(:family_admin),
      accountable: Depository.new,
      name: "Forecast cleanup account",
      currency: "USD",
      balance: 0
    )
    forecast = Forecast.create!(
      family: families(:dylan_family),
      account: account,
      name: "Account-bound forecast",
      amount: 175,
      currency: "USD",
      kind: "expense",
      schedule: "monthly",
      day_of_month: 1
    )

    account.destroy!

    assert_not Forecast.exists?(forecast.id)
  end
end
