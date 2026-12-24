class RemapForecastCategoriesBeforeDuplicateMerge < ActiveRecord::Migration[8.1]
  def up
    return unless table_exists?(:forecasts) && column_exists?(:forecasts, :category_id) && table_exists?(:categories)

    # Keep Forecast category foreign keys valid before Sure's later category merge.
    execute <<~SQL.squish
      WITH category_candidates AS (
        SELECT categories.id,
               categories.family_id,
               categories.name,
               categories.parent_id,
               categories.created_at,
               EXISTS (
                 SELECT 1
                 FROM categories matching_categories
                 JOIN categories child_categories ON child_categories.parent_id = matching_categories.id
                 WHERE matching_categories.family_id = categories.family_id
                   AND matching_categories.name = categories.name
               ) AS group_has_children
        FROM categories
      ),
      duplicate_categories AS (
        SELECT category_candidates.id,
               FIRST_VALUE(category_candidates.id) OVER (
                 PARTITION BY category_candidates.family_id, category_candidates.name
                 ORDER BY CASE
                            WHEN category_candidates.group_has_children AND category_candidates.parent_id IS NULL THEN 0
                            WHEN category_candidates.group_has_children THEN 1
                            ELSE 0
                          END,
                          category_candidates.created_at,
                          category_candidates.id
               ) AS keeper_id
        FROM category_candidates
      ),
      category_map AS (
        SELECT id AS duplicate_id, keeper_id
        FROM duplicate_categories
        WHERE id <> keeper_id
      )
      UPDATE forecasts
      SET category_id = category_map.keeper_id
      FROM category_map
      WHERE forecasts.category_id = category_map.duplicate_id
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Duplicate forecast categories cannot be restored safely"
  end
end
