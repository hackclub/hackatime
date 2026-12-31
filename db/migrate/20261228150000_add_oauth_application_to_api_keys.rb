class AddOauthApplicationToApiKeys < ActiveRecord::Migration[8.1]
  def up
    execute "SET LOCAL lock_timeout = '5s'"
    # An app's keys go when the app does.
    add_reference :api_keys, :oauth_application, foreign_key: { on_delete: :cascade }
    add_index :api_keys, %i[user_id oauth_application_id], unique: true, where: "oauth_application_id IS NOT NULL"
    add_column :api_keys, :last_used_at, :datetime
  end

  def down
    remove_column :api_keys, :last_used_at
    remove_reference :api_keys, :oauth_application, foreign_key: true
  end
end
