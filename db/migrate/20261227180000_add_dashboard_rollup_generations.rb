class AddDashboardRollupGenerations < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :dashboard_rollup_generation, :bigint, default: 0, null: false
    add_column :dashboard_rollups, :source_generation, :bigint
  end
end
