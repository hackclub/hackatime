class AddLegacyApiKeysOwnerOnlyToOauthApplications < ActiveRecord::Migration[8.1]
  # When owners were emailed about the api_keys scope.
  NOTICE_SENT_AT = "2026-12-28 13:40:00"

  def up
    execute "SET LOCAL lock_timeout = '5s'"
    add_column :oauth_applications, :legacy_api_keys_owner_only, :boolean, null: false, default: false

    # Apps nobody but their owner had authorized when the notice went out only
    # keep old access for the owner, so the notice can't be used to collect
    # keys from new users.
    execute <<~SQL
      UPDATE oauth_applications a SET legacy_api_keys_owner_only = TRUE
      WHERE a.legacy_api_keys_access_until IS NOT NULL
        AND NOT EXISTS (
          SELECT 1 FROM oauth_access_tokens t
          WHERE t.application_id = a.id
            AND t.created_at < #{connection.quote(NOTICE_SENT_AT)}
            AND (t.revoked_at IS NULL OR t.revoked_at >= #{connection.quote(NOTICE_SENT_AT)})
            AND (a.owner_type IS DISTINCT FROM 'User' OR t.resource_owner_id IS DISTINCT FROM a.owner_id)
        )
    SQL
  end

  def down
    remove_column :oauth_applications, :legacy_api_keys_owner_only
  end
end
