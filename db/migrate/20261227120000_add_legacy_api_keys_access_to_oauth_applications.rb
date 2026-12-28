class AddLegacyApiKeysAccessToOauthApplications < ActiveRecord::Migration[8.1]
  # Apps created before the api_keys scope keep reading API keys without it
  # until the start of 31 January 2027 (UK time, which is UTC in winter).
  LEGACY_ACCESS_ENDS_AT = "2027-01-31 00:00:00"

  def up
    execute "SET LOCAL lock_timeout = '5s'"
    add_column :oauth_applications, :legacy_api_keys_access_until, :datetime
    add_column :oauth_applications, :api_keys_scope_notice_sent_at, :datetime
    add_column :oauth_applications, :api_keys_scope_final_notice_sent_at, :datetime

    execute "UPDATE oauth_applications SET legacy_api_keys_access_until = #{connection.quote(LEGACY_ACCESS_ENDS_AT)}"
  end

  def down
    remove_column :oauth_applications, :api_keys_scope_final_notice_sent_at
    remove_column :oauth_applications, :api_keys_scope_notice_sent_at
    remove_column :oauth_applications, :legacy_api_keys_access_until
  end
end
