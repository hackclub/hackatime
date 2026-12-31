class Api::V1::LeaderboardController < ApplicationController
  def daily = render_period(:daily)
  def weekly = render_period(:last_7_days)

  private

  def render_period(period)
    leaderboard = Leaderboard.current(period)
    if leaderboard.nil?
      render json: { error: "Leaderboard is being generated" }, status: :service_unavailable
    else
      render json: format_leaderboard(leaderboard)
    end
  end

  def format_leaderboard(leaderboard)
    entries = leaderboard.entries.participating
      .joins(:user)
      .where(users: { leaderboard_shadowbanned: false })
      .where.not(user_id: leaderboard.hidden_user_ids)
      .preload(:user)
      .order(total_seconds: :desc)
      .to_a
    # User#display_name and #avatar_url fall back to the first email address,
    # the lowest id when not loaded.
    ActiveRecord::Associations::Preloader.new(records: entries.map(&:user), associations: :email_addresses, scope: EmailAddress.order(:id)).call
    entries = entries.map.with_index do |entry, idx|
      { rank: idx + 1,
        user: { id: entry.user.id, username: entry.user.display_name, avatar_url: entry.user.avatar_url },
        total_seconds: entry.total_seconds }
    end

    {
      period: leaderboard.period_type,
      start_date: leaderboard.start_date.iso8601,
      date_range: leaderboard.date_range_text,
      generated_at: leaderboard.finished_generating_at&.iso8601,
      entries: entries
    }
  end
end
