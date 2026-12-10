class CreateForecasts < ActiveRecord::Migration[8.1]
  TABLES = {
    forecasts: {
      columns: [
        [ :family_id, :uuid, { null: false } ],
        [ :account_id, :uuid, { null: false } ],
        [ :category_id, :uuid, { null: true } ],
        [ :name, :string, { null: false } ],
        [ :amount, :decimal, { precision: 19, scale: 4, null: false } ],
        [ :currency, :string, { null: false } ],
        [ :kind, :string, { null: false } ],
        [ :schedule, :string, { null: false } ],
        [ :occurs_on, :date, { null: true } ],
        [ :day_of_month, :integer, { null: true } ],
        [ :starts_on, :date, { null: true } ],
        [ :ends_on, :date, { null: true } ],
        [ :spread_across_month, :boolean, { null: false, default: false } ],
        [ :created_at, :datetime, { null: false } ],
        [ :updated_at, :datetime, { null: false } ]
      ],
      indexes: [
        [ [ :family_id, :account_id ], { name: "index_forecasts_on_family_id_and_account_id" } ],
        [ [ :family_id, :schedule ], { name: "index_forecasts_on_family_id_and_schedule" } ],
        [ [ :account_id ], { name: "index_forecasts_on_account_id" } ],
        [ [ :category_id ], { name: "index_forecasts_on_category_id" } ],
        [ [ :family_id ], { name: "index_forecasts_on_family_id" } ]
      ],
      foreign_keys: [ [ :family_id, :families ], [ :account_id, :accounts ], [ :category_id, :categories ] ]
    },
    forecast_materializations: {
      columns: [
        [ :forecast_id, :uuid, { null: false } ],
        [ :entry_id, :uuid, { null: false } ],
        [ :occurrence_date, :date, { null: false } ],
        [ :created_at, :datetime, { null: false } ],
        [ :updated_at, :datetime, { null: false } ]
      ],
      indexes: [
        [ [ :forecast_id, :occurrence_date ], { unique: true, name: "index_forecast_materializations_on_forecast_and_occurrence" } ],
        [ [ :forecast_id ], { name: "index_forecast_materializations_on_forecast_id" } ],
        [ [ :entry_id ], { name: "index_forecast_materializations_on_entry_id" } ]
      ],
      foreign_keys: [ [ :forecast_id, :forecasts ], [ :entry_id, :entries ] ]
    },
    forecast_account_sets: {
      columns: [
        [ :family_id, :uuid, { null: false } ],
        [ :name, :string, { null: false } ],
        [ :account_ids, :jsonb, { null: false, default: [] } ],
        [ :created_at, :datetime, { null: false } ],
        [ :updated_at, :datetime, { null: false } ]
      ],
      indexes: [
        [ [ :family_id, :name ], { unique: true, name: "index_forecast_account_sets_on_family_id_and_name" } ],
        [ [ :family_id ], { name: "index_forecast_account_sets_on_family_id" } ]
      ],
      foreign_keys: [ [ :family_id, :families ] ]
    }
  }.freeze

  def up
    TABLES.each do |table, definition|
      unless table_exists?(table)
        create_table(table, id: :uuid) do |t|
          definition.fetch(:columns).each do |name, type, options|
            t.column(name, type, **options)
          end
        end
      end

      definition.fetch(:columns).each do |name, type, options|
        next if column_exists?(table, name)

        # Preserve partial-table rows by allowing unknown required fields to
        # remain null; defaults make additive boolean/JSON columns safe.
        missing_options = options.key?(:default) ? options : options.except(:null)
        add_column(table, name, type, **missing_options)
      end

      definition.fetch(:indexes).each do |columns, options|
        next if index_exists?(table, columns, name: options.fetch(:name))

        add_index(table, columns, **options)
      end

      definition.fetch(:foreign_keys).each do |column, target_table|
        next unless column_exists?(table, column)
        next if foreign_key_exists?(table, target_table, column: column)

        add_foreign_key(table, target_table, column: column)
      end
    end
  end

  def down
    # Forecast rows and their linked entries are user data; this migration is
    # intentionally irreversible to prevent an accidental data-dropping rollback.
    raise ActiveRecord::IrreversibleMigration, "Forecast data is preserved on rollback"
  end
end
