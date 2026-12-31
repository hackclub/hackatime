class LeaderboardsController < InertiaController
  layout "inertia"

  def index
    period_type = validated_period_type
    country = load_country_context
    leaderboard_scope = validated_leaderboard_scope(country)

    leaderboard = Leaderboard.current(period_type)

    use_og_page(:leaderboards)
    props = {
      page_title: @page_title,
      period_type: period_type.to_s,
      scope: leaderboard_scope.to_s,
      country: country,
      leaderboard: leaderboard_metadata(leaderboard),
      is_logged_in: current_user.present?,
      github_uid_blank: current_user.present? && current_user.github_uid.blank?,
      can_view_telescreen: current_user&.admin_level.in?(AuthHelpers::ADMIN_LEVELS) || false,
      lost_ai_time: lost_ai_time?(leaderboard),
      entries: InertiaRails.defer { entries_payload(leaderboard, leaderboard_scope, country) }
    }
    if leaderboard && PrivateExtension.call(:leaderboard_column?, viewer: current_user)
      props[:extra_column] = InertiaRails.defer(group: "extra_column") do
        user_ids = visible_entries(leaderboard, leaderboard_scope, country).pluck(:user_id)
        PrivateExtension.call(:leaderboard_column, leaderboard:, user_ids:)
      end
    end

    render inertia: "Leaderboards/Index", props:
  end

  private

  def validated_period_type
    p = (params[:period_type] || "daily").to_s
    %w[daily last_7_days].include?(p) ? p.to_sym : :daily
  end

  def validated_leaderboard_scope(country)
    requested = params[:scope].to_s
    requested = "global" unless %w[global country].include?(requested)
    requested = "global" if requested == "country" && !country[:available]
    requested.to_sym
  end

  def load_country_context
    code = current_user&.country_code.presence || country_code_from_request_ip
    c = ISO3166::Country.new(code)
    {
      code: c&.alpha2,
      name: c&.common_name,
      available: c&.alpha2.present? && c&.common_name.present?
    }
  end

  def country_code_from_request_ip
    ip = request.remote_ip
    return nil if ip.blank?

    Rails.cache.fetch([ "leaderboards", "ip_country", ip ], expires_in: 1.day) do
      User.country_code_from_ip(ip)
    end
  end

  def leaderboard_metadata(leaderboard)
    return nil unless leaderboard&.persisted?

    {
      date_range_text: leaderboard.date_range_text,
      updated_at: leaderboard.updated_at&.iso8601,
      finished_generating: leaderboard.finished_generating?,
      generation_duration_seconds: leaderboard.generation_duration_seconds
    }
  end

  def lost_ai_time?(leaderboard)
    return false unless current_user && leaderboard&.persisted?

    leaderboard.entries.find_by(user_id: current_user.id)&.lost_ai_time? || false
  end

  def visible_entries(leaderboard, scope, country)
    country_code = (scope == :country && country[:available]) ? country[:code] : nil
    payload = LeaderboardPageCache.fetch(
      leaderboard: leaderboard,
      scope: scope,
      country_code: country_code
    )

    hidden_user_ids = leaderboard.hidden_user_ids.to_set
    payload[:entries].reject do |e|
      e.dig(:user, :red) ||
        ((e.dig(:user, :shadowbanned) || hidden_user_ids.include?(e[:user_id])) && e[:user_id] != current_user&.id)
    end
  end

  def entries_payload(leaderboard, scope, country)
    return { entries: [], total: 0 } unless leaderboard&.persisted?

    active_projects = Cache::ActiveProjectsJob.perform_now

    entries = visible_entries(leaderboard, scope, country).map do |e|
      user = e[:user]
      proj = active_projects&.dig(e[:user_id])
      {
        user_id: e[:user_id],
        total_seconds: e[:total_seconds],
        streak_count: e[:streak_count],
        is_current_user: e[:user_id] == current_user&.id,
        user: {
          display_name: user[:display_name],
          avatar_url: user[:avatar_url],
          profile_path: user[:profile_path],
          verified: user[:verified],
          country_code: user[:country_code]
        },
        active_project: proj ? { name: proj.project_name, repo_url: proj.repo_url } : nil
      }
    end

    {
      entries: entries,
      total: entries.size
    }
  end
end
