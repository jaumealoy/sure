require "test_helper"

class ForecastsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @previous_forecasts_enabled = ENV["FORECASTS_ENABLED"]
    ENV["FORECASTS_ENABLED"] = "true"
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in_with_preview(@user)
    ensure_tailwind_build
  end

  teardown do
    ENV["FORECASTS_ENABLED"] = @previous_forecasts_enabled
  end

  test "forecast section is hidden unless enabled" do
    with_env_overrides("FORECASTS_ENABLED" => nil) do
      get forecasts_url
      assert_response :not_found

      get root_url
      assert_select "a[href='#{forecasts_path}']", count: 0
    end
  end

  test "all forecast routes require preview access" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => false))

    get forecasts_url

    assert_redirected_to root_path
    assert_match(/preview/i, flash[:alert])
  end

  test "index renders the selected manual account projection" do
    get forecasts_url(account_ids: [ accounts(:depository).id ])

    assert_response :success
    assert_select "#forecastChart[data-time-series-chart-data-value]"
    assert_match "Monthly household expense", response.body
  end

  test "new forecast form renders inside the Sure application layout" do
    get new_forecast_url

    assert_response :success
    assert_select "a[href='#main']"
    assert_select "form"
  end

  test "shows legacy forecasts with missing amounts without breaking index" do
    ActiveRecord::Base.connection.change_column_null(:forecasts, :amount, true)
    forecast = forecasts(:monthly_expense)
    forecast.update_column(:amount, nil)

    get forecasts_url(account_filter_present: "1", account_ids: [ forecast.account_id ])

    assert_response :success
    assert_includes response.body, I18n.t("forecasts.index.amount_required")
    assert_includes response.body, forecast.name
  end

  test "index does not reveal forecasts for same-family accounts the user cannot access" do
    create_forecast(account: accounts(:other_asset), name: "Private account forecast")
    sign_in_with_preview(users(:family_member))

    get forecasts_url

    assert_response :success
    assert_no_match "Private account forecast", response.body
  end

  test "tampered account filters cannot read inaccessible account forecasts" do
    create_forecast(account: accounts(:other_asset), name: "Filtered private forecast")
    sign_in_with_preview(users(:family_member))

    get forecasts_url(account_ids: [ accounts(:other_asset).id ])

    assert_response :success
    assert_no_match "Filtered private forecast", response.body
  end

  test "cannot create a saved selection with an inaccessible account" do
    sign_in_with_preview(users(:family_member))

    assert_no_difference "ForecastAccountSet.count" do
      post forecast_account_sets_url, params: {
        forecast_account_set: {
          name: "Tampered selection",
          account_ids: [ accounts(:other_asset).id ]
        }
      }
    end

    assert_redirected_to forecasts_path
  end

  test "does not expose or apply a saved selection outside the user's account access" do
    private_set = ForecastAccountSet.create!(
      family: families(:dylan_family),
      user: @user,
      name: "Private account selection",
      account_ids: [ accounts(:other_asset).id ]
    )
    create_forecast(account: accounts(:other_asset), name: "Saved-set private forecast")
    sign_in_with_preview(users(:family_member))

    get forecasts_url(account_set_id: private_set.id)

    assert_response :success
    assert_no_match "Private account selection", response.body
    assert_no_match "Saved-set private forecast", response.body
  end

  test "cannot delete a saved selection containing inaccessible accounts" do
    private_set = ForecastAccountSet.create!(
      family: families(:dylan_family),
      user: @user,
      name: "Private delete selection",
      account_ids: [ accounts(:other_asset).id ]
    )
    sign_in_with_preview(users(:family_member))

    assert_no_difference "ForecastAccountSet.count" do
      delete forecast_account_set_url(private_set)
    end

    assert_response :not_found
  end

  test "cannot materialize a forecast for a read-only shared account" do
    forecast = create_forecast(account: accounts(:credit_card), name: "Read-only due forecast", occurs_on: Date.current)
    sign_in_with_preview(users(:family_member))

    assert_no_difference "Entry.count" do
      post materialize_forecast_url(forecast)
    end

    assert_response :not_found
  end

  test "materialization creates a signed entry, locks it, and syncs its account" do
    forecast = create_forecast(
      account: accounts(:depository),
      name: "Forecasted income",
      amount: 725,
      kind: "income",
      schedule: "one_time",
      occurs_on: Date.current
    )

    assert_difference -> { Entry.count }, 1 do
      assert_difference -> { Sync.count }, 1 do
        post materialize_forecast_url(forecast)
      end
    end

    assert_redirected_to forecasts_path
    entry = Entry.find_by!(account: accounts(:depository), name: "Forecasted income")
    assert_equal(-725, entry.amount)
    assert entry.locked?(:amount)
    assert_equal [ Date.current ], forecast.materializations.pluck(:occurrence_date)
  end

  test "does not accept a tampered inaccessible account when creating a forecast" do
    sign_in_with_preview(users(:family_member))

    assert_no_difference "Forecast.count" do
      post forecasts_url, params: {
        forecast: {
          name: "Tampered forecast",
          account_id: accounts(:other_asset).id,
          amount: 100,
          currency: "USD",
          kind: "expense",
          schedule: "monthly",
          day_of_month: 1
        }
      }
    end

    assert_response :not_found
  end

  private
    def sign_in_with_preview(user)
      user.update!(preferences: (user.preferences || {}).merge("preview_features_enabled" => true))
      sign_in user
    end

    def create_forecast(account:, name:, amount: 100, kind: "expense", schedule: "monthly", occurs_on: nil)
      Forecast.create!(
        family: families(:dylan_family),
        account: account,
        category: categories(:food_and_drink),
        name: name,
        amount: amount,
        currency: account.currency,
        kind: kind,
        schedule: schedule,
        day_of_month: schedule == "monthly" ? 1 : nil,
        occurs_on: occurs_on
      )
    end
end
