# Profiles no longer show these. The columns stay until no running release loads
# them, because Rails names every known column when it inserts a user.
class ClearProfileBioAndSocialLinks < ActiveRecord::Migration[8.1]
  COLUMNS = %w[
    profile_bio profile_github_url profile_twitter_url profile_bluesky_url
    profile_linkedin_url profile_discord_url profile_website_url
  ].freeze

  def up
    execute <<~SQL.squish
      UPDATE users SET #{COLUMNS.map { |column| "#{column} = NULL" }.join(", ")}
      WHERE COALESCE(#{COLUMNS.join(", ")}) IS NOT NULL
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "The cleared bios and links cannot be recovered"
  end
end
