require "test_helper"
require_relative "../../db/migrate/20260412110000_remap_forecast_categories_before_duplicate_merge"

class RemapForecastCategoriesBeforeDuplicateMergeTest < ActiveSupport::TestCase
  test "preserves forecasts while moving duplicate category references to Sure's keeper" do
    connection = ActiveRecord::Base.connection
    if connection.index_exists?(:categories, [ :family_id, :name ], name: "index_categories_on_family_id_and_name")
      connection.remove_index(:categories, name: "index_categories_on_family_id_and_name")
    end

    family_id = families(:dylan_family).id
    now = Time.current
    category_attributes = {
      family_id: family_id,
      name: "Forecast migration duplicate",
      color: categories(:food_and_drink).color,
      lucide_icon: categories(:food_and_drink).lucide_icon,
      parent_id: nil,
      created_at: now,
      updated_at: now
    }
    keeper_id = SecureRandom.uuid
    duplicate_id = SecureRandom.uuid
    Category.insert_all!([ category_attributes.merge(id: keeper_id, created_at: now - 1.day), category_attributes.merge(id: duplicate_id) ])

    forecast = forecasts(:monthly_expense)
    forecast.update_column(:category_id, duplicate_id)
    forecast_count = Forecast.count

    RemapForecastCategoriesBeforeDuplicateMerge.new.up

    assert_equal forecast_count, Forecast.count
    assert_equal keeper_id, forecast.reload.category_id
  end
end
