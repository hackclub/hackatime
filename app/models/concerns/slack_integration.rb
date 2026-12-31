module SlackIntegration
  extend ActiveSupport::Concern

  STATUS_EMOJI_BUCKETS = [
    [ 30.minutes,  %w[thinking cat-on-the-laptop loading-tumbleweed rac-yap] ],
    [ 1.hour,      %w[working-parrot meow_code] ],
    [ 2.hours,     %w[working-parrot meow-code] ],
    [ 3.hours,     %w[working-parrot cat-typing bangbang] ],
    [ 5.hours,     %w[cat-typing meow-code laptop-fire bangbang] ],
    [ 8.hours,     %w[cat-typing laptop-fire hole-mantelpiece_clock keyboard-fire bangbang bangbang] ],
    [ 15.hours,    %w[laptop-fire bangbang bangbang rac_freaking rac_freaking hole-mantelpiece_clock] ],
    [ 20.hours,    %w[bangbang bangbang rac_freaking hole-mantelpiece_clock] ]
  ].freeze
  STATUS_EMOJI_OVERFLOW = %w[areyousure time-to-stop].freeze

  def update_from_cachet
    return unless slack_uid.present?
    user_data = Cachet.user(slack_uid)
    return unless user_data.present?

    self.slack_username = user_data["displayName"].presence || user_data["realName"].presence
    self.slack_avatar_url = user_data.fetch("imageUrl")
    self.slack_synced_at = Time.current
  end

  # Assigns profile attributes from the Slack OAuth sign-in payload.
  def apply_slack_profile_attributes(slack_user)
    profile = slack_user["profile"] || {}
    self.slack_avatar_url = profile["image_192"] || profile["image_72"]
    self.slack_username =
      profile["display_name_normalized"].presence ||
      profile["real_name_normalized"].presence ||
      slack_user["name"].presence
  end

  def update_slack_status
    return unless uses_slack_status?

    current_project, current_project_duration = Time.use_zone(timezone) do
      todays_heartbeats = heartbeats.today.where(time: ..Time.current.to_f)
        .where.not(project: [ nil, "", HeartbeatIngest::LAST_PROJECT_SENTINEL ])
      project = todays_heartbeats.order(time: :desc).pick(:project)
      [ project, project ? todays_heartbeats.where(project:).duration_seconds : 0 ]
    end
    return if current_project_duration.zero?

    current_status_response = HTTP.timeout(10).auth("Bearer #{slack_access_token}")
      .get("https://slack.com/api/users.profile.get")
    current_status = JSON.parse(current_status_response.body.to_s)
    # Without the current status, a custom one could be overwritten.
    return unless current_status["ok"]

    status_text = current_status.dig("profile", "status_text")
    return if status_text.present? && !status_text.match?(/ spent on .+ today\z/)

    current_project_duration_formatted = ApplicationController.helpers.short_time_simple(current_project_duration)

    bucket = STATUS_EMOJI_BUCKETS.find { |threshold, _| current_project_duration < threshold }
    status_emoji = (bucket ? bucket.last : STATUS_EMOJI_OVERFLOW).sample

    status_emoji = ":#{status_emoji}:"
    status_text = "#{current_project_duration_formatted} spent on #{current_project} today"

    HTTP.timeout(10).auth("Bearer #{slack_access_token}")
      .post("https://slack.com/api/users.profile.set", form: {
        profile: {
          status_text:,
          status_emoji:,
          status_expiration: (Time.now + 10.minutes).to_i
        }
      })
  end
end
