module Heartbeatable
  extend ActiveSupport::Concern

  # macos-wakatime reports the app name with spaces removed, such as GoogleChrome or BraveBrowser.
  BROWSER_EDITORS = %w[
    arc brave bravebrowser chatgptatlas chrome chromium comet dia duckduckgo edge firefox
    firefoxdeveloperedition firefoxnightly floorp googlechrome googlechromebeta googlechromecanary
    googlechromedev helium librewolf microsoft-edge microsoftedge microsoftedgebeta microsoftedgedev
    opera opera-gx operagx orion safari safaritechnologypreview thorium vivaldi waterfox zen zenbrowser
  ].freeze
  # durations_by_day returns one column per day, which keeps the rows in the
  # window's user_id order so Postgres aggregates them without sorting
  # millions of gaps again.
  DURATION_MAX_DAYS = 7
  AI_DAY_COLUMNS = <<~SQL.squish.freeze
    COALESCE(SUM(duration) FILTER (WHERE ai AND day = 0), 0), COALESCE(SUM(duration) FILTER (WHERE ai AND day = 1), 0),
    COALESCE(SUM(duration) FILTER (WHERE ai AND day = 2), 0), COALESCE(SUM(duration) FILTER (WHERE ai AND day = 3), 0),
    COALESCE(SUM(duration) FILTER (WHERE ai AND day = 4), 0), COALESCE(SUM(duration) FILTER (WHERE ai AND day = 5), 0),
    COALESCE(SUM(duration) FILTER (WHERE ai AND day = 6), 0)
  SQL
  # ari-webhooks' isAiCoding and lapseClipIdOf: "ai coding" in any case with _
  # or - for spaces, and the clip id Lapse writes as "<clip name> (<clip id>)"
  # on beats typed timelapse or categorised timelapsing.
  # BTRIM strips the whitespace Go's strings.TrimSpace does, not only spaces.
  PROJECT_TIME_BEAT_COLUMNS = <<~'SQL'.squish.freeze
    REPLACE(REPLACE(LOWER(BTRIM(category, E' \t\n\r\f\x0B')), '_', ' '), '-', ' ') = 'ai coding' AS ai,
    CASE WHEN LOWER(BTRIM(type, E' \t\n\r\f\x0B')) = 'timelapse' OR LOWER(BTRIM(category, E' \t\n\r\f\x0B')) = 'timelapsing'
      THEN NULLIF(BTRIM(SUBSTRING(BTRIM(entity, E' \t\n\r\f\x0B') FROM '\(([^(]*)\)$'), E' \t\n\r\f\x0B'), '') END AS clip
  SQL
  STREAK_DAY_SECONDS = 15.minutes.to_i
  # Far above any real streak, so heartbeats backdated by years cannot make
  # one streak lookup walk thousands of days.
  STREAK_MAX_DAYS = 1000
  STREAK_DAY_CONDITION = <<~SQL.squish.freeze
    heartbeats.user_id = walk.user_id
    AND heartbeats.time >= EXTRACT(EPOCH FROM walk.day::timestamp AT TIME ZONE walk.timezone)
    AND heartbeats.time < EXTRACT(EPOCH FROM (walk.day + 1)::timestamp AT TIME ZONE walk.timezone)
  SQL

  included do
    # Filter heartbeats to only include those with category equal to "coding"
    scope :coding_only, -> { where(category: "coding") }
    scope :excluding_browser_time, -> {
      where("editor IS NULL OR LOWER(editor) NOT IN (?)", BROWSER_EDITORS)
    }
    scope :leaderboard_eligible, -> {
      where(category: [ "coding", "ai coding" ])
        .excluding_browser_time
        .where("project IS DISTINCT FROM ?", "<<LAST_PROJECT>>")
        .with_valid_timestamps
    }

    # This is to prevent PG timestamp overflow errors if someones gives us a
    # heartbeat with a time that is enormously far in the future.
    scope :with_valid_timestamps, -> { where("time >= 0 AND time <= ?", 253402300799) }
  end

  class_methods do
    def heartbeat_timeout_duration(duration = nil)
      duration ? (@heartbeat_timeout_duration = duration) : (@heartbeat_timeout_duration || 2.minutes)
    end

    # Each project's seconds, with the AI and Lapse share, counted the way
    # hackclub/ari-webhooks' SpansFromHeartbeats does: gaps are measured per
    # project across all categories, each worth at most the timeout. A gap
    # within the timeout belongs to the heartbeat that opens it; a longer gap
    # starts a session whose capped re-entry credit belongs to the heartbeat
    # that opens the session. Unlike durations_by_day, which gives every gap
    # to the heartbeat that closes it, AI and non-AI seconds add up to the
    # project's duration_seconds.
    # Returns { project => { total:, ai:, clips: { clip_id => seconds } } }.
    def project_time_breakdown(projects)
      timeout = heartbeat_timeout_duration.to_i
      beats = where(project: projects).with_valid_timestamps.unscope(:select, :order)
                                      .select(:project, :time, :id, Arel.sql(PROJECT_TIME_BEAT_COLUMNS))

      rows = connection.select_rows(<<~SQL.squish, "Project Time Breakdown")
        SELECT project, clip, COALESCE(SUM(seconds), 0), COALESCE(SUM(seconds) FILTER (WHERE ai), 0)
        FROM (
          SELECT project,
                 LEAST(gap, #{timeout}) AS seconds,
                 CASE WHEN gap > #{timeout} THEN ai ELSE prev_ai END AS ai,
                 CASE WHEN gap > #{timeout} THEN clip ELSE prev_clip END AS clip
          FROM (
            SELECT project, ai, clip,
                   time - LAG(time) OVER w AS gap,
                   LAG(ai) OVER w AS prev_ai,
                   LAG(clip) OVER w AS prev_clip
            FROM (#{beats.to_sql}) AS beats
            WINDOW w AS (PARTITION BY project ORDER BY time, id)
          ) AS gaps
          WHERE gap IS NOT NULL
        ) AS credits
        GROUP BY project, clip
      SQL

      rows.each_with_object({}) do |(project, clip, seconds, ai), result|
        entry = result[project] ||= { total: 0.0, ai: 0.0, clips: {} }
        entry[:total] += seconds.to_f
        entry[:ai] += ai.to_f
        entry[:clips][clip] = seconds.to_f if clip
      end
    end

    # Durations per user, split into non-AI seconds and AI seconds for each
    # 24 hour slice of range: { user_id => [other, [ai_day_0, ...]] }. Each
    # gap belongs to the heartbeat that ends it, so a user's seconds add up to
    # where(time: range).group(:user_id).duration_seconds.
    def durations_by_day(range)
      gaps = where(time: range).with_valid_timestamps.select(<<~SQL.squish)
        user_id,
        category = 'ai coding' AS ai,
        FLOOR((time - #{connection.quote(range.begin.to_f)}) / 86400)::integer AS day,
        LEAST(COALESCE(time - LAG(time) OVER (PARTITION BY user_id ORDER BY time, #{quoted_table_name}.id), 0), #{heartbeat_timeout_duration.to_i}) AS duration
      SQL
      days = ((range.end - range.begin) / 1.day).ceil
      raise ArgumentError, "range spans more than #{DURATION_MAX_DAYS} days" if days > DURATION_MAX_DAYS

      connection.select_rows(<<~SQL.squish, "Heartbeat Durations").to_h do |user_id, other, *ai|
        SELECT user_id, COALESCE(SUM(duration) FILTER (WHERE NOT ai), 0), #{AI_DAY_COLUMNS}
        FROM (#{gaps.to_sql}) AS gaps GROUP BY user_id
      SQL
        [ user_id.to_i, [ other.to_f, ai.first(days).map(&:to_f) ] ]
      end
    end

    # The relation's distinct non-null values of column, in column order. A
    # loose index scan steps through a (user_id, column, ...) index one value
    # per probe instead of reading every heartbeat.
    def distinct_values(column)
      probe = unscope(:select, :order).select(column).order(column).limit(1)
      connection.select_values(<<~SQL)
        WITH RECURSIVE distinct_values(value) AS (
          (#{probe.where.not(column => nil).to_sql})
          UNION ALL
          SELECT (#{probe.where(arel_table[column].gt(Arel.sql("distinct_values.value"))).to_sql})
          FROM distinct_values WHERE distinct_values.value IS NOT NULL
        )
        SELECT value FROM distinct_values WHERE value IS NOT NULL
      SQL
    end

    def to_span(timeout_duration: nil)
      timeout_duration ||= heartbeat_timeout_duration.to_i

      heartbeats = with_valid_timestamps.order(time: :asc, id: :asc)
      return [] if heartbeats.empty?

      sql = <<~SQL
        SELECT
          time,
          LEAD(time) OVER (ORDER BY time, id) as next_time
        FROM (#{heartbeats.to_sql}) AS heartbeats
      SQL

      results = connection.select_all(sql)
      return [] if results.empty?

      spans = []
      current_span_start = results.first["time"]

      results.each do |row|
        current_time = row["time"]
        next_time = row["next_time"]

        if next_time.nil? || (next_time - current_time) > timeout_duration
          base_duration = (current_time - current_span_start).round

          if next_time
            gap_duration = [ next_time - current_time, timeout_duration ].min
            total_duration = base_duration + gap_duration
            end_time = current_time + gap_duration
          else
            total_duration = base_duration
            end_time = current_time
          end

          if total_duration > 0
            spans << {
              start_time: current_span_start,
              end_time: end_time,
              duration: total_duration
            }
          end

          current_span_start = next_time if next_time
        end
      end

      spans
    end

    def duration_formatted(scope = all)
      seconds = duration_seconds(scope)
      format("%02d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
    end

    def duration_simple(scope = all)
      # 3 hours 10 min => "3 hrs" / 1 hour 10 min => "1 hr" / 10 min => "10 min"
      seconds = duration_seconds(scope)
      hours = seconds / 3600
      return "#{hours} hrs" if hours > 1
      return "1 hr" if hours == 1
      "#{(seconds % 3600) / 60} min" # 0 min if minutes is 0
    end

    # Consecutive local days with at least STREAK_DAY_SECONDS of activity,
    # ending today if today already counts and yesterday otherwise. Walks back
    # one day at a time (back 0 is today) and stops reading a day once it
    # reaches the threshold, so a long streak reads a few heartbeats per day
    # rather than every heartbeat in the streak.
    def daily_streaks_for_users(user_ids, exclude_browser_time: false)
      return {} if user_ids.empty?

      days = where.not(category: "browsing").with_valid_timestamps
      days = days.excluding_browser_time if exclude_browser_time
      active_day = streak_day_sql(days)

      sql = sanitize_sql_array([ <<~SQL.squish, { now: Time.current.to_f, user_ids: } ])
        WITH RECURSIVE walk AS (
          SELECT id AS user_id, timezone, (to_timestamp(:now) AT TIME ZONE timezone)::date AS day, 0 AS back
          FROM users WHERE id IN (:user_ids)
          UNION ALL
          SELECT user_id, timezone, day - 1, back + 1 FROM walk
          WHERE back < #{STREAK_MAX_DAYS} AND CASE WHEN back = 0 THEN TRUE ELSE #{active_day} END
        )
        SELECT user_id, MAX(back) - 1 + MAX(CASE WHEN back = 0 AND #{active_day} THEN 1 ELSE 0 END)
        FROM walk GROUP BY user_id
      SQL
      streaks = connection.select_rows(sql, "Heartbeat Streaks").to_h { |id, streak| [ id.to_i, streak.to_i ] }

      user_ids.index_with { |id| streaks.fetch(id, 0) }
    end

    def daily_durations(user_timezone:, start_date: 365.days.ago, end_date: Time.current)
      timezone = user_timezone
      unless TZInfo::Timezone.all_identifiers.include?(timezone)
        Rails.logger.warn "Invalid timezone provided to daily_durations: #{timezone}. Defaulting to UTC."
        timezone = "UTC"
      end

      connection = Heartbeat.connection
      quoted_timezone = connection.quote(timezone)
      heartbeat_scope = with_valid_timestamps.where.not(time: nil).unscope(:group, :select, :order)
      previous_heartbeat = heartbeat_scope.where("time < ?", start_date.to_f)
        .order(time: :desc, id: :desc).limit(1).select(:id, :time)
      period_heartbeats = heartbeat_scope.where(time: start_date..end_date).select(:id, :time)
      heartbeat_rows = "(#{previous_heartbeat.to_sql}) UNION ALL (#{period_heartbeats.to_sql})"
      start_time = connection.quote(start_date.to_f)
      end_time = connection.quote(end_date.to_f)
      timeout = Heartbeat.heartbeat_timeout_duration.to_i

      rows = connection.select_all(<<~SQL.squish)
        WITH timeline AS (
          SELECT id, time,
                 DATE_TRUNC('day', to_timestamp(time) AT TIME ZONE #{quoted_timezone}) AS day_group,
                 LAG(time) OVER (ORDER BY time, id) AS previous_time
          FROM (#{heartbeat_rows}) daily_heartbeats
        ), attributed AS (
          SELECT day_group, time,
                 CASE WHEN previous_time IS NULL OR previous_time < #{start_time} THEN 0
                      ELSE LEAST(time - previous_time, #{timeout}) END AS duration
          FROM timeline
          WHERE time BETWEEN #{start_time} AND #{end_time}
        )
        SELECT day_group, COALESCE(SUM(duration), 0)::integer AS duration
        FROM attributed
        GROUP BY day_group
      SQL

      rows.map { |row| [ row.fetch("day_group").to_date, row.fetch("duration").to_i ] }
    end

    def daily_activity_summary_rows(scope:, timezone:)
      quoted_timezone = connection.quote(timezone)
      local_date_sql = "(to_timestamp(daily_summary_heartbeats.time) AT TIME ZONE #{quoted_timezone})::date"
      summary_heartbeats = scope.with_valid_timestamps
        .where.not(time: nil)
        .select(:id, :time, :project, :ai_model, :ai_input_tokens, :ai_output_tokens, :ai_line_changes)
      heartbeat_gaps = unscoped.from(summary_heartbeats, :daily_summary_heartbeats).select(<<~SQL.squish)
        daily_summary_heartbeats.project,
        daily_summary_heartbeats.ai_model,
        daily_summary_heartbeats.ai_input_tokens,
        daily_summary_heartbeats.ai_output_tokens,
        daily_summary_heartbeats.ai_line_changes,
        daily_summary_heartbeats.time AS duration_start,
        #{local_date_sql} AS local_date,
        LEAD(daily_summary_heartbeats.time) OVER (
          PARTITION BY #{local_date_sql}
          ORDER BY daily_summary_heartbeats.time, daily_summary_heartbeats.id
        ) AS duration_end
      SQL
      capped_durations = with_capped_duration(heartbeat_gaps)

      connection.select_all(<<~SQL.squish)
        SELECT local_date,
               project,
               ai_model,
               COALESCE(SUM(duration), 0) AS duration,
               COALESCE(SUM(ai_input_tokens), 0)::bigint AS ai_input_tokens,
               COUNT(ai_input_tokens)::integer AS ai_input_token_count,
               COALESCE(SUM(ai_output_tokens), 0)::bigint AS ai_output_tokens,
               COUNT(ai_output_tokens)::integer AS ai_output_token_count,
               COALESCE(SUM(ai_line_changes), 0)::bigint AS ai_line_changes
        FROM (#{capped_durations.to_sql}) daily_durations
        GROUP BY local_date, project, ai_model
        ORDER BY local_date, project, ai_model
      SQL
    end

    def attributed_durations_by(scope, field)
      scope = scope.with_valid_timestamps
      field_expr = connection.quote_column_name(field.to_s)
      attribution_heartbeats = scope.unscope(:group, :select, :order).select(:id, :time, field)
      heartbeat_gaps = unscoped.from(attribution_heartbeats, :attribution_heartbeats).select(<<~SQL.squish)
        attribution_heartbeats.#{field_expr} AS bucket,
        LAG(attribution_heartbeats.time) OVER (
          ORDER BY attribution_heartbeats.time, attribution_heartbeats.id
        ) AS duration_start,
        attribution_heartbeats.time AS duration_end
      SQL
      capped_durations = with_capped_duration(heartbeat_gaps)

      sql = <<~SQL.squish
        SELECT bucket, COALESCE(SUM(duration), 0) AS duration,
               MIN(duration_end) FILTER (WHERE duration > 0) AS first_contribution
        FROM (#{capped_durations.to_sql}) attributed_durations
        WHERE bucket IS NOT NULL AND bucket <> ''
        GROUP BY bucket
        ORDER BY first_contribution NULLS LAST, bucket
      SQL

      # Round cumulative durations in first-contribution order, not alphabetic
      # bucket order, so any fractional remainder follows the event timeline
      # instead of systematically favoring a language/project name.
      running_duration = 0.0
      connection.select_all(sql).each_with_object({}) do |row, hash|
        previous_total = running_duration.round(half: :even)
        running_duration += row["duration"].to_f
        hash[row["bucket"]] = running_duration.round(half: :even) - previous_total
      end
    end

    # With async: true, a grouped scope's query runs on the async query
    # executor and an ActiveRecord::Promise of the durations is returned.
    def duration_seconds(scope = all, async: false)
      scope = scope.with_valid_timestamps

      if scope.group_values.any?
        raise NotImplementedError, "Multiple group values are not supported" if scope.group_values.length > 1

        group_column = scope.group_values.first
        # Don't quote if it's a SQL function (contains parentheses)
        group_expr = group_column.to_s.include?("(") ? group_column : connection.quote_column_name(group_column)

        heartbeat_gaps = scope.select("#{group_expr} as grouped_time, LAG(time) OVER (PARTITION BY #{group_expr} ORDER BY time, #{quoted_table_name}.id) as duration_start, time as duration_end")
          .where.not(time: nil).unscope(:group)
        capped_durations = with_capped_duration(heartbeat_gaps)

        # Async queries need the executor's query session and are not allowed
        # inside a transaction, so elsewhere (console, transactions) the query
        # runs in the foreground and the promise is already complete.
        background = async && Rails.application.executor.active? && !connection.current_transaction.joinable?
        durations = connection.select_all(
          "SELECT grouped_time, COALESCE(SUM(duration), 0)::integer as duration FROM (#{capped_durations.to_sql}) AS durations GROUP BY grouped_time",
          "Heartbeat Durations", async: background
        )
        to_hash = ->(rows) { rows.each_with_object({}) { |row, hash| hash[row["grouped_time"]] = row["duration"].to_i } }
        return durations.then(&to_hash) if background

        async ? ActiveRecord::Promise::Complete.new(to_hash.call(durations)) : to_hash.call(durations)
      else
        # when not grouped, return a single value
        heartbeat_gaps = scope.select("LAG(time) OVER (ORDER BY time, #{quoted_table_name}.id) as duration_start, time as duration_end").where.not(time: nil)
        capped_durations = with_capped_duration(heartbeat_gaps)
        connection.select_value("SELECT COALESCE(SUM(duration), 0)::integer FROM (#{capped_durations.to_sql}) AS durations").to_i
      end
    end

    def duration_seconds_boundary_aware(scope, start_time, end_time, excluded_categories: [])
      scope = scope.with_valid_timestamps
      base_scope = scope.model.all.with_valid_timestamps
      base_scope = base_scope.where.not("LOWER(category) IN (?)", excluded_categories) if excluded_categories.present?

      where_values = scope.where_values_hash
      %w[user_id category project deleted_at].each do |key|
        base_scope = base_scope.where(key => where_values[key]) if where_values[key]
      end

      # get the heartbeat before the start_time
      boundary_heartbeat = base_scope.where("time < ?", start_time).order(time: :desc, id: :desc).limit(1).first

      # if it's not NULL, we'll use it
      combined_scope = boundary_heartbeat ?
        base_scope.where("time >= ? OR time = ?", start_time, boundary_heartbeat.time).where("time <= ?", end_time) :
        base_scope.where(time: start_time..end_time)

      # we calc w/ the boundary heartbeat, but we only sum within the orignal constraint
      heartbeat_gaps = combined_scope
        .select("LAG(time) OVER (ORDER BY time, #{quoted_table_name}.id) as duration_start, time as duration_end")
        .where.not(time: nil).order(time: :asc, id: :asc)
      capped_durations = with_capped_duration(heartbeat_gaps)

      connection.select_value("SELECT COALESCE(SUM(duration), 0)::integer FROM (#{capped_durations.to_sql}) AS durations WHERE duration_end >= #{connection.quote(start_time)}").to_i
    end

    private

    # True when the walk row's user reached STREAK_DAY_SECONDS on its local
    # day, to the nearest second. EXISTS stops the index scan at the first
    # heartbeat over the line.
    def streak_day_sql(days)
      gaps = days.where(STREAK_DAY_CONDITION).select(<<~SQL.squish)
        #{quoted_table_name}.time, #{quoted_table_name}.id,
        LEAST(COALESCE(#{quoted_table_name}.time - LAG(#{quoted_table_name}.time) OVER (ORDER BY #{quoted_table_name}.time, #{quoted_table_name}.id), 0), #{heartbeat_timeout_duration.to_i}) AS gap
      SQL

      <<~SQL.squish
        EXISTS (SELECT 1 FROM (
          SELECT SUM(gap) OVER (ORDER BY time, id ROWS UNBOUNDED PRECEDING) AS active FROM (#{gaps.to_sql}) AS gaps
        ) AS running WHERE ROUND(active) >= #{STREAK_DAY_SECONDS})
      SQL
    end

    def with_capped_duration(heartbeat_intervals)
      timeout = heartbeat_timeout_duration.to_i

      unscoped.from(heartbeat_intervals, :heartbeat_intervals).select(<<~SQL.squish)
        heartbeat_intervals.*,
        CASE WHEN heartbeat_intervals.duration_start IS NULL OR heartbeat_intervals.duration_end IS NULL THEN 0
             ELSE LEAST(heartbeat_intervals.duration_end - heartbeat_intervals.duration_start, #{timeout}) END AS duration
      SQL
    end
  end
end
