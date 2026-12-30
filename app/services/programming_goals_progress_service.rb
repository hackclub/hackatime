class ProgrammingGoalsProgressService
  def initialize(user:, goals: nil)
    @user = user
    @goals = goals || user.goals.order(:created_at)
  end

  def call
    return [] if goals.blank?

    Time.use_zone(user.timezone.presence || "UTC") do
      now = Time.zone.now
      goals.map { |goal| build_progress(goal, now: now) }
    end
  end

  private

  attr_reader :user, :goals

  def build_progress(goal, now:)
    tracked_seconds = tracked_seconds_for_goal(goal, now: now)
    completion_percent = [ ((tracked_seconds.to_f / goal.target_seconds) * 100).round, 100 ].min
    time_window = time_window_for(goal.period, now: now)

    {
      id: goal.id.to_s,
      period: goal.period,
      target_seconds: goal.target_seconds,
      tracked_seconds: tracked_seconds,
      completion_percent: completion_percent,
      complete: tracked_seconds >= goal.target_seconds,
      languages: goal.languages,
      projects: goal.projects,
      period_end: time_window.end.iso8601
    }
  end

  def tracked_seconds_for_goal(goal, now:)
    time_window = time_window_for(goal.period, now: now)
    scope = user.heartbeats_excluding_archived_projects.where(time: time_window.begin.to_i..time_window.end.to_i)
    if goal.projects.any?
      @merges ||= user.project_repo_mappings.merges
      scope = scope.where(project: goal.projects.map { |name| @merges.fetch(name, name) })
    end

    if goal.languages.any?
      grouped = scope.distinct.pluck(:language).each_with_object(Hash.new { |h, k| h[k] = [] }) do |lang, acc|
        category = lang.presence&.categorize_language
        acc[category] << lang if category.present?
      end
      matching_languages = goal.languages.flat_map { |language| grouped[language] }.compact_blank.uniq

      return 0 if matching_languages.empty?

      scope = scope.where(language: matching_languages)
    end

    scope.duration_seconds.to_i
  end

  def time_window_for(period, now:)
    case period
    when "day"
      now.beginning_of_day..now.end_of_day
    when "week"
      now.beginning_of_week(:monday)..now.end_of_week(:monday)
    when "month"
      now.beginning_of_month..now.end_of_month
    else
      now.beginning_of_day..now.end_of_day
    end
  end
end
