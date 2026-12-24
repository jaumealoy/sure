require "test_helper"

class Forecast::SimulatorTest < ActiveSupport::TestCase
  test "returns no account data without an explicit accessible user" do
    result = Forecast::Simulator.new(
      family: families(:dylan_family),
      user: nil,
      account_ids: [ accounts(:depository).id ],
      window: Forecast::Window.from_key("month")
    ).call

    assert_empty result.accounts
    assert_empty result.rows.map { |row| row.balances.keys }.flatten
  end

  test "does not expose an account to a user from another family" do
    result = Forecast::Simulator.new(
      family: families(:dylan_family),
      user: users(:empty),
      account_ids: [ accounts(:depository).id ],
      window: Forecast::Window.from_key("month")
    ).call

    assert_empty result.accounts
  end

  test "limits its balance work and forecast rows to the requested visible manual accounts" do
    result = Forecast::Simulator.new(
      family: families(:dylan_family),
      user: users(:family_member),
      account_ids: [ accounts(:depository).id, accounts(:other_asset).id, accounts(:connected).id ],
      window: Forecast::Window.new("month", custom_start_date: Date.current, custom_end_date: 3.days.from_now.to_date)
    ).call

    assert_equal [ accounts(:depository).id ], result.accounts.map(&:id)
    assert_equal Date.current.iso8601, result.chart_series.fetch(:forecast_start_date)
    assert_equal 4, result.rows.size
  end

  test "keeps long custom monthly checkpoints within the selected date range" do
    start_date = Date.current + 5.days
    end_date = Date.current + 180.days
    window = Forecast::Window.from_params(
      key: "month",
      start_date: start_date.iso8601,
      end_date: end_date.iso8601
    )

    result = Forecast::Simulator.new(
      family: families(:dylan_family),
      user: users(:family_admin),
      account_ids: [ accounts(:depository).id ],
      window: window
    ).call

    assert_equal start_date, result.rows.first.date
    assert_equal end_date, result.rows.last.date
    assert_equal start_date, result.chart_series.fetch(:values).first.fetch(:date)
  end

  test "falls back to a standard window for a single-date custom range" do
    date = Date.current.iso8601
    window = Forecast::Window.from_params(key: "week", start_date: date, end_date: date)

    assert_not window.custom?
    assert_equal "week", window.key
  end

  test "skips legacy forecasts without an amount instead of breaking the projection" do
    ActiveRecord::Base.connection.change_column_null(:forecasts, :amount, true)
    forecast = forecasts(:monthly_expense)
    forecast.update_column(:amount, nil)

    result = Forecast::Simulator.new(
      family: families(:dylan_family),
      user: users(:family_admin),
      account_ids: [ accounts(:depository).id ],
      window: Forecast::Window.from_key("month")
    ).call

    assert forecast.persisted?
    assert_nil forecast.amount
    assert result.chart_series
    assert_nil forecast.converted_amount("USD")
  end
end
