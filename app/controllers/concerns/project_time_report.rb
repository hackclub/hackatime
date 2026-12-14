# frozen_string_literal: true

# Renders one user's time on named projects over a window, split into AI and
# Lapse time with Heartbeatable#project_time_breakdown. Shared by the admin
# API and the OAuth API so both answer with the same shape and limits.
module ProjectTimeReport
  extend ActiveSupport::Concern
  include RenderHelpers

  MAX_PROJECTS = 50
  MAX_RANGE_DAYS = 366

  private

  def render_project_time(user)
    projects = project_time_names or return
    range = project_time_range or return

    breakdown = user.heartbeats.where(time: range).project_time_breakdown(projects)
    rows = projects.map do |name|
      entry = breakdown[name] || { total: 0.0, ai: 0.0, clips: {} }
      {
        name:,
        total_seconds: seconds(entry[:total]),
        ai_seconds: seconds(entry[:ai]),
        lapse_seconds: seconds(entry[:clips].values.sum),
        lapse_clips: lapse_clips(entry[:clips])
      }
    end

    render json: {
      user_id: user.id,
      banned: user.trust_level == "red",
      start_time: Time.at(range.begin).utc.iso8601,
      end_time: Time.at(range.end).utc.iso8601,
      total_seconds: rows.sum { it[:total_seconds] },
      ai_seconds: rows.sum { it[:ai_seconds] },
      lapse_seconds: rows.sum { it[:lapse_seconds] },
      projects: rows
    }
  end

  # Half to even, like the ::integer cast behind duration_seconds.
  def seconds(value) = value.round(half: :even)

  # Rounds the running total, so the clips add up to lapse_seconds exactly
  # and each clip is still within a second of its exact time.
  def lapse_clips(clips)
    running = 0.0
    clips.sort.map do |clip_id, clip_seconds|
      before = seconds(running)
      running += clip_seconds
      { clip_id:, seconds: seconds(running) - before }
    end
  end

  def project_time_names
    raw = params[:projects]
    names = case raw
    when String then raw.split(",")
    when Array then raw.select { it.is_a?(String) }
    else []
    end
    names = names.map(&:strip).compact_blank.uniq

    return render_bad_request("projects is required") if names.empty?
    return render_bad_request("at most #{MAX_PROJECTS} projects per request") if names.size > MAX_PROJECTS
    names
  end

  # start_date and end_date are UTC days (YYYY-MM-DD, end day included) or
  # epoch seconds (end excluded). Returns a half-open range of epoch seconds.
  def project_time_range
    start_ts = project_time_ts(:start_date, end_of_day: false) or return
    end_ts = project_time_ts(:end_date, end_of_day: true) or return

    return render_bad_request("end_date must be after start_date") if end_ts <= start_ts
    return render_bad_request("the range may span at most #{MAX_RANGE_DAYS} days") if end_ts - start_ts > MAX_RANGE_DAYS.days.to_i
    start_ts...end_ts
  end

  def project_time_ts(key, end_of_day:)
    value = params[key]
    return render_bad_request("#{key} is required") if value.blank?
    return render_bad_request("invalid #{key}: use YYYY-MM-DD or epoch seconds") unless value.is_a?(String)

    if value.match?(/\A\d{4}-\d{2}-\d{2}\z/)
      day = Date.iso8601(value)
      (end_of_day ? day + 1 : day).to_time(:utc).to_i
    elsif value.match?(/\A\d{9,11}\z/)
      value.to_i
    else
      render_bad_request("invalid #{key}: use YYYY-MM-DD or epoch seconds")
    end
  rescue Date::Error
    render_bad_request("invalid #{key}: use YYYY-MM-DD or epoch seconds")
  end
end
