class AddMergedIntoToProjectRepoMappings < ActiveRecord::Migration[8.1]
  def change
    add_column :project_repo_mappings, :merged_into, :string
  end
end
