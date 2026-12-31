class Api::V1::StatsController < ApplicationController
  USER_LOOKUP_ACTIONS = [ :user_stats, :user_spans, :user_projects, :user_project, :user_projects_details ].freeze
  # Boundary-aware totals leave these out because they are not time spent writing code.
  NON_CODING_CATEGORIES = [ "browsing", "meeting", "communicating" ].freeze
  AI_CODING_CATEGORY = "ai coding"
  # Unlike duration_seconds, which counts a longer gap as this much, a longer gap counts as nothing here.
  UNIQUE_SECONDS_MAX_GAP = 2.minutes

  before_action -> { authenticate_admin_api_key!(scope: "users:read") }, only: [ :show ], unless: -> { Rails.env.development? }
  before_action :set_user, only: USER_LOOKUP_ACTIONS
  before_action :ensure_public_stats_allowed!, only: USER_LOOKUP_ACTIONS

  def show
    # take either user_id with a start date & end date
    start_date = parse_date_param(:start_date, default: 10.years.ago, boundary: :start)
    return if performed?
    end_date = parse_date_param(:end_date, default: Date.today.end_of_day, boundary: :end)
    return if performed?

    query = Heartbeat.where(time: start_date..end_date)

    if params[:username].present?
      user = User.lookup_by_identifier(params[:username])
      return render_not_found_json("User not found") unless user
      query = query.where(user_id: user.id)
    end

    if params[:user_email].present?
      user_id = EmailAddress.find_by(email: params[:user_email])&.user_id
      if user_id.nil? && (slack_uid = slack_uid_for_email(params[:user_email]))
        user_id = User.find_by(slack_uid: slack_uid)&.id
      end
      return render_not_found_json("User not found") unless user_id
      query = query.where(user_id: user_id)
    end

    render plain: query.duration_seconds.to_s
  end

  def user_stats
    # Used by the github stats page feature
    start_date = parse_datetime_param(:start_date, default: 10.years.ago)
    return if performed?
    end_date = parse_datetime_param(:end_date, default: Date.today.end_of_day)
    return if performed?

    # /api/v1/users/current/stats?filter_by_project=harbor,high-seas
    filter_by_projects = params[:filter_by_project].presence&.split(",")
    # test_param=true selects the strict mode of the former TestWakatimeService: boundary-aware
    # totals over valid timestamps only, without NON_CODING_CATEGORIES. It stays opt-in so that
    # its rules can change without moving other callers' totals.
    strict_mode = params[:test_param] == "true"
    total_seconds_only = params[:total_seconds] == "true"

    if total_seconds_only && !strict_mode
      return render json: { total_seconds: plain_total_seconds(start_date, end_date, filter_by_projects) }
    end

    summary = WakatimeService.new(**summary_params(start_date, end_date, filter_by_projects, strict_mode:)).generate_summary
    return render json: { total_seconds: summary[:total_seconds] } if total_seconds_only

    if params[:features]&.include?("projects") && params[:filter_by_project].present?
      heartbeats = @user.heartbeats.coding_only.with_valid_timestamps
                                   .where(time: start_date..end_date, project: filter_by_projects)
      summary[:unique_total_seconds] = unique_heartbeat_seconds(heartbeats)
    end

    trust_level = @user.public_trust_level

    summary[:streak] = @user.streak_days
    render json: {
      data: summary,
      trust_factor: {
        trust_level: trust_level,
        trust_value: User.trust_levels[trust_level]
      }
    }
  end

  def user_spans
    start_date = parse_datetime_param(:start_date, default: 10.years.ago)
    return if performed?
    end_date = parse_datetime_param(:end_date, default: Date.today.end_of_day)
    return if performed?

    heartbeats = @user.heartbeats.where(time: start_date.to_f..end_date.to_f)
    heartbeats = heartbeats.where(project: params[:project]) if params[:project].present?
    heartbeats = heartbeats.where(project: params[:filter_by_project].split(",")) if params[:project].blank? && params[:filter_by_project].present?

    render json: { spans: heartbeats.to_span }
  end

  def trust_factor
    id = params[:username] || params[:username_or_id] || params[:user_id]
    return render_not_found_json("User not found") if id.blank?

    query = User.where(slack_uid: id).or(User.where(username: id))
    query = query.or(User.where(id: id)) if id.match?(/^\d+$/)
    raw_level = query.pick(:trust_level)
    return render_not_found_json("User not found") unless raw_level
    level = User.mask_trust_level(raw_level)
    render json: { trust_level: level, trust_value: User.trust_levels[level] }
  end

  def banned_users_counts
    now = Time.current
    count_for = ->(since) { TrustLevelAuditLog.where(new_trust_level: "red").where("created_at >= ?", since).distinct.count(:user_id) }
    render json: {
      day: count_for[now - 1.day],
      week: count_for[now - 1.week],
      month: count_for[now - 1.month]
    }
  end

  def user_projects
    render json: { projects: project_stats_query(include_archived: true).project_names }
  end

  def user_project
    return render_bad_request("whats the name?") unless params[:project_name].present?

    project_data = project_stats_query.project_details(names: [ params[:project_name] ]).first
    return render_not_found_json("found nuthin") unless project_data
    render json: project_data
  end

  def user_projects_details
    render json: { projects: project_stats_query.project_details(names: params[:projects]&.split(",")&.map(&:strip)) }
  end

  private

  def set_user
    identifier = params[:username] || params[:username_or_id] || params[:user_id]
    @api_caller_user = api_user_from_credentials(oauth_scopes: [ "read" ])

    if identifier == "my"
      @user = @api_caller_user
    else
      @user = User.lookup_by_identifier(identifier)
    end
  end

  def ensure_public_stats_allowed!
    return render_not_found_json("User not found") unless @user
    return if @user.allow_public_stats_lookup
    return if current_user == @user || @api_caller_user == @user
    render_forbidden("user has disabled public stats")
  end

  def slack_uid_for_email(email)
    # The key holds a Slack ID despite its name; renaming it would drop the cached lookups.
    cache_key = "user_id_by_email/#{email}"
    slack_id = Rails.cache.fetch(cache_key, expires_in: 1.week) do
      response = HTTP.auth("Bearer #{ENV["SLACK_USER_OAUTH_TOKEN"]}")
                     .get("https://slack.com/api/users.lookupByEmail", params: { email: email })
      JSON.parse(response.body)["user"]["id"]
    rescue => e
      report_error(e, message: "Error finding user by email")
      nil
    end
    Rails.cache.delete(cache_key) if slack_id.nil?
    slack_id
  end

  def summary_params(start_date, end_date, filter_by_projects, strict_mode:)
    service_params = {
      user: @user,
      specific_filters: params[:features]&.split(",")&.map(&:to_sym) || %i[languages],
      allow_cache: false,
      limit: params[:limit].to_i,
      start_date: start_date,
      end_date: end_date
    }
    service_params[:scope] = @user.heartbeats.where(project: filter_by_projects) if filter_by_projects

    if strict_mode
      service_params.merge!(boundary_aware: true, valid_timestamps_only: true, exclude_categories: strict_excluded_categories)
    elsif no_ai_coding?
      service_params[:exclude_categories] = [ AI_CODING_CATEGORY ]
    end
    service_params
  end

  # Only this path honours filter_by_category and boundary_aware.
  def plain_total_seconds(start_date, end_date, filter_by_projects)
    filter_by_categories = params[:filter_by_category].presence&.split(",")&.compact_blank&.map { Heartbeat.normalize_category(it) }
    query = Heartbeat.where(user_id: @user.id).where("time >= ? AND time < ?", start_date.to_f, end_date.to_f)
    query = query.where(project: filter_by_projects) if filter_by_projects
    query = query.where(category: filter_by_categories) if filter_by_categories

    if params[:boundary_aware] == "true"
      Heartbeat.duration_seconds_boundary_aware(query, start_date.to_f, end_date.to_f, excluded_categories: strict_excluded_categories) || 0
    else
      query = query.where.not(category: AI_CODING_CATEGORY) if no_ai_coding?
      query.duration_seconds || 0
    end
  end

  def strict_excluded_categories
    no_ai_coding? ? [ *NON_CODING_CATEGORIES, AI_CODING_CATEGORY ] : NON_CODING_CATEGORIES
  end

  def no_ai_coding? = params[:no_ai_coding] == "true"

  def project_stats_query(include_archived: false)
    @project_stats_queries ||= {}
    @project_stats_queries[include_archived] ||= ProjectStatsQuery.new(user: @user, params: params, include_archived: include_archived)
  end

  def unique_heartbeat_seconds(heartbeats)
    timestamps = heartbeats.order(:time, :id).pluck(:time)
    return 0 if timestamps.empty?

    total_seconds = 0
    timestamps.each_cons(2) do |prev_time, curr_time|
      gap = curr_time - prev_time
      total_seconds += gap if gap > 0 && gap <= UNIQUE_SECONDS_MAX_GAP
    end
    total_seconds.to_i
  end

  def parse_date_param(param_name, default:, boundary:)
    raw_value = params[param_name]
    return default if raw_value.blank?
    parsed_date = Date.iso8601(raw_value)
    boundary == :start ? parsed_date.beginning_of_day : parsed_date.end_of_day
  rescue ArgumentError, Date::Error, TypeError
    render_error("Invalid #{param_name}")
  end

  def parse_datetime_param(param_name, default:)
    raw_value = params[param_name]
    return default if raw_value.blank?
    parsed_time = Time.zone.parse(raw_value.to_s)
    raise ArgumentError if parsed_time.nil?
    parsed_time
  rescue ArgumentError, TypeError
    render_error("Invalid #{param_name}")
  end
end
