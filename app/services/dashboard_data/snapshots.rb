module DashboardData
  module Snapshots
    GROUPED_DIMENSIONS = %i[project language editor operating_system category].freeze
    WEEKLY_PROJECT_DIMENSION = "weekly_project".freeze
    # Keep indexed predecessor probes bounded; broad selections favour one scan.
    PREDECESSOR_LOOKUP_LIMIT = 1_000

    module_function

    def grouped_durations_snapshot(scope)
      { project: project_grouped_durations(scope) }.merge(
        attributed_durations_by_dimensions(scope, GROUPED_DIMENSIONS - [ :project ])
      )
    end

    # These four dimensions share the same global heartbeat timeline and gap
    # attribution. Calculate the window once, then aggregate with GROUPING SETS
    # instead of sorting and scanning the user's full heartbeat history once
    # per dimension.
    def attributed_durations_by_dimensions(scope, fields)
      fields = fields.map(&:to_sym)
      raise ArgumentError, "unsupported heartbeat dimensions" unless (fields - GROUPED_DIMENSIONS).empty? && !fields.include?(:project)
      return {} if fields.empty?

      selected_fields = fields.map { |field| Heartbeat.connection.quote_column_name(field.to_s) }
      timeline = scope.with_valid_timestamps.unscope(:group, :select, :order)
        .select(:id, :time, *fields)
      grouping_sets = fields.map { |field| "(#{Heartbeat.connection.quote_column_name(field.to_s)})" }.join(", ")
      dimension_case = fields.each_with_index.map do |field, index|
        "WHEN GROUPING(#{selected_fields[index]}) = 0 THEN '#{field}'"
      end.join(" ")
      bucket_case = fields.each_with_index.map do |field, index|
        "WHEN GROUPING(#{selected_fields[index]}) = 0 THEN #{selected_fields[index]}::text"
      end.join(" ")
      timeout = Heartbeat.heartbeat_timeout_duration.to_i

      sql = <<~SQL.squish
        WITH attributed AS (
          SELECT #{selected_fields.join(', ')},
                 CASE WHEN previous_time IS NULL THEN 0
                      ELSE LEAST(time - previous_time, #{timeout}) END AS duration
          FROM (
            SELECT #{selected_fields.join(', ')}, time,
                   LAG(time) OVER (ORDER BY time, id) AS previous_time
            FROM (#{timeline.to_sql}) dashboard_dimension_timeline
          ) heartbeat_gaps
        ), grouped AS (
          SELECT CASE #{dimension_case} END AS dimension,
                 CASE #{bucket_case} END AS bucket,
                 COALESCE(SUM(duration), 0) AS duration
          FROM attributed
          GROUP BY GROUPING SETS (#{grouping_sets})
        )
        SELECT dimension, bucket, duration
        FROM grouped
        WHERE bucket IS NOT NULL AND bucket <> ''
        ORDER BY dimension, bucket
      SQL

      result = fields.index_with { {} }
      running_duration = Hash.new(0.0)
      Heartbeat.connection.select_all(sql).each do |row|
        field = row.fetch("dimension").to_sym
        previous_total = running_duration[field].round(half: :even)
        running_duration[field] += row.fetch("duration").to_f
        result.fetch(field)[row.fetch("bucket")] = running_duration[field].round(half: :even) - previous_total
      end
      result
    end

    # One ordered pass provides the globally-attributed dimensions, all-time
    # totals, coding rhythm, and daily activity graph. The global and daily
    # gaps share one chronological LAG(time) timeline.
    def attributed_dashboard_snapshot(scope:, fields:, timezone:)
      fields = fields.map(&:to_sym)
      raise ArgumentError, "unsupported heartbeat dimensions" unless (fields - GROUPED_DIMENSIONS).empty? && !fields.include?(:project)
      raise ArgumentError, "at least one dimension is required" if fields.empty?

      connection = Heartbeat.connection
      selected_fields = fields.map { |field| connection.quote_column_name(field.to_s) }
      grouping_sets = fields.map { |field| "(#{connection.quote_column_name(field.to_s)})" }
      grouping_sets.concat([ "(weekday, hour)", "(local_date)", "()" ])
      dimension_case = fields.each_with_index.map do |field, index|
        "WHEN GROUPING(#{selected_fields[index]}) = 0 THEN '#{field}'"
      end
      dimension_case << "WHEN GROUPING(weekday) = 0 THEN 'coding_rhythm'"
      dimension_case << "WHEN GROUPING(local_date) = 0 THEN 'activity_graph'"
      bucket_case = fields.each_with_index.map do |field, index|
        "WHEN GROUPING(#{selected_fields[index]}) = 0 THEN #{selected_fields[index]}::text"
      end
      bucket_case << "WHEN GROUPING(weekday) = 0 THEN CONCAT(weekday, '-', hour)"
      bucket_case << "WHEN GROUPING(local_date) = 0 THEN local_date::text"
      quoted_timezone = connection.quote(timezone)
      local_time = "to_timestamp(time) AT TIME ZONE #{quoted_timezone}"
      timeout = Heartbeat.heartbeat_timeout_duration.to_i
      activity_start_time, activity_end_time = Time.use_zone(timezone) { [ 365.days.ago, Time.current ] }
      activity_start = connection.quote(activity_start_time.to_f)
      activity_end = connection.quote(activity_end_time.to_f)
      timeline = scope.with_valid_timestamps.where.not(time: nil)
        .unscope(:group, :select, :order).select(:id, :time, *fields)

      sql = <<~SQL.squish
        WITH heartbeat_rows AS (
          SELECT #{selected_fields.join(', ')}, id, time,
                 (#{local_time})::date AS local_date,
                 EXTRACT(ISODOW FROM #{local_time})::integer AS weekday,
                 EXTRACT(HOUR FROM #{local_time})::integer AS hour
          FROM (#{timeline.to_sql}) dashboard_timeline
        ), timeline AS (
          SELECT #{selected_fields.join(', ')}, time, local_date, weekday, hour,
                 LAG(time) OVER (ORDER BY time, id) AS previous_time
          FROM heartbeat_rows
        ), attributed AS (
          SELECT #{selected_fields.join(', ')}, weekday, hour, local_date, time,
                 CASE WHEN previous_time IS NULL THEN 0
                      ELSE LEAST(time - previous_time, #{timeout}) END AS duration,
                 CASE WHEN previous_time IS NULL OR previous_time < #{activity_start} THEN 0
                      ELSE LEAST(time - previous_time, #{timeout}) END AS activity_duration
          FROM timeline
        ), grouped AS (
          SELECT CASE #{dimension_case.join(' ')} ELSE 'total' END AS dimension,
                 CASE #{bucket_case.join(' ')} ELSE NULL::text END AS bucket,
                 CASE WHEN GROUPING(local_date) = 0
                      THEN COALESCE(SUM(activity_duration) FILTER (WHERE time BETWEEN #{activity_start} AND #{activity_end}), 0)
                      ELSE COALESCE(SUM(duration), 0) END AS duration,
                 COUNT(*)::integer AS heartbeats,
                 MAX(time) AS max_time,
                 MIN(time) FILTER (WHERE duration > 0) AS first_contribution
          FROM attributed
          GROUP BY GROUPING SETS (#{grouping_sets.join(', ')})
          HAVING GROUPING(local_date) = 1 OR BOOL_OR(time BETWEEN #{activity_start} AND #{activity_end})
        )
        SELECT dimension, bucket, duration, heartbeats, max_time, first_contribution
        FROM grouped
        WHERE dimension = 'total' OR (bucket IS NOT NULL AND bucket <> '')
        ORDER BY dimension, first_contribution NULLS LAST, bucket
      SQL

      result = {
        grouped_durations: fields.index_with { {} },
        total_time: 0,
        total_heartbeats: 0,
        source_max_heartbeat_time: nil,
        coding_rhythm: { timezone:, duration_by_slot: {} },
        activity_graph: {
          timezone:,
          start_date: activity_start_time.to_date.iso8601,
          end_date: activity_end_time.to_date.iso8601,
          duration_by_date: {}
        }
      }
      running_duration = Hash.new(0.0)
      connection.select_all(sql).each do |row|
        case row.fetch("dimension")
        when "total"
          result[:total_time] = row.fetch("duration").round
          result[:total_heartbeats] = row.fetch("heartbeats").to_i
          result[:source_max_heartbeat_time] = row["max_time"]
        when "coding_rhythm"
          result[:coding_rhythm][:duration_by_slot][row.fetch("bucket")] = row.fetch("duration").round
        when "activity_graph"
          result[:activity_graph][:duration_by_date][row.fetch("bucket")] = row.fetch("duration").round
        else
          field = row.fetch("dimension").to_sym
          previous_total = running_duration[field].round(half: :even)
          running_duration[field] += row.fetch("duration").to_f
          result[:grouped_durations].fetch(field)[row.fetch("bucket")] =
            running_duration[field].round(half: :even) - previous_total
        end
      end
      result
    end

    def project_grouped_durations(scope)
      non_null = scope.where.not(project: nil).group(:project).duration_seconds
      return non_null if scope.where(project: nil).none?

      null_duration = scope.where(project: nil).duration_seconds
      return non_null if null_duration.zero?

      non_null.merge(nil => null_duration)
    end

    def project_rollups_snapshot(scope:, timezone: nil)
      connection = Heartbeat.connection
      timeout = Heartbeat.heartbeat_timeout_duration.to_i
      relation_sql = scope.with_valid_timestamps.where.not(time: nil)
        .select(:id, :time, :project, :language).to_sql
      weekly_ranges = timezone.present? ? week_ranges(timezone) : nil
      weekly_start = connection.quote(weekly_ranges.last[1]) if weekly_ranges
      weekly_end = connection.quote(weekly_ranges.first[2]) if weekly_ranges
      quoted_timezone = connection.quote(timezone) if weekly_ranges
      week_group_sql = if weekly_ranges
        "CASE WHEN time BETWEEN #{weekly_start} AND #{weekly_end} THEN DATE_TRUNC('week', to_timestamp(time) AT TIME ZONE #{quoted_timezone}) END"
      else
        "NULL::timestamp"
      end
      grouping_sets = weekly_ranges ? "(grouped_time), (grouped_time, week_group)" : "(grouped_time)"
      week_key_sql = weekly_ranges ? "TO_CHAR(week_group, 'YYYY-MM-DD')" : "NULL::text"
      weekly_grouping = weekly_ranges ? "GROUPING(week_group)" : "1"
      duration_sql = weekly_ranges ?
        "CASE WHEN GROUPING(week_group) = 0 THEN COALESCE(SUM(weekly_diff), 0) ELSE COALESCE(SUM(diff), 0) END" :
        "COALESCE(SUM(diff), 0)"
      having_sql = if weekly_ranges
        "HAVING GROUPING(week_group) = 1 OR BOOL_OR(time BETWEEN #{weekly_start} AND #{weekly_end})"
      else
        ""
      end

      rows = connection.select_all(<<~SQL.squish)
        WITH heartbeat_rows AS (
          SELECT project AS grouped_time, id, time, language,
                 #{week_group_sql} AS week_group
          FROM (#{relation_sql}) project_rollup_heartbeats
        ), project_timeline AS (
          SELECT grouped_time, time, language, week_group,
                 LAG(time) OVER (PARTITION BY grouped_time ORDER BY time, id) AS previous_time
          FROM heartbeat_rows
        ), project_durations AS (
          SELECT grouped_time, time, language, week_group,
                 CASE WHEN previous_time IS NULL THEN 0
                      ELSE LEAST(time - previous_time, #{timeout}) END AS diff,
                 CASE WHEN previous_time IS NULL OR week_group IS NULL THEN 0
                      ELSE LEAST(time - previous_time, #{timeout}) END AS weekly_diff
          FROM project_timeline
        )
        SELECT grouped_time,
               #{week_key_sql} AS week_key,
               #{weekly_grouping} AS weekly_grouping,
               COUNT(*)::integer AS heartbeat_count,
               MIN(time) AS first_heartbeat,
               MAX(time) AS last_heartbeat,
               ARRAY_REMOVE(ARRAY_AGG(DISTINCT NULLIF(language, '')), NULL) AS languages,
               (#{duration_sql})::integer AS duration
        FROM project_durations
        GROUP BY GROUPING SETS (#{grouping_sets})
        #{having_sql}
      SQL

      result = {
        durations: {},
        details: {},
        weekly_project_stats: weekly_ranges&.to_h { |week_key, *_| [ week_key, {} ] }
      }
      rows.each do |row|
        project = row["grouped_time"]
        duration = row["duration"].to_i
        if weekly_ranges && row["weekly_grouping"].to_i.zero?
          result[:weekly_project_stats].fetch(row["week_key"])[project] = duration
          next
        end

        next if project.nil? && duration.zero?

        result[:durations][project] = duration
        next if project.blank?

        result[:details][project] = {
          total_seconds: duration,
          total_heartbeats: row["heartbeat_count"].to_i,
          first_heartbeat: row["first_heartbeat"],
          last_heartbeat: row["last_heartbeat"],
          languages: pg_array(row["languages"]).compact_blank
        }
      end
      result
    end

    def project_details_snapshot(scope:)
      project_rollups_snapshot(scope:).fetch(:details)
    end

    def pg_array(value)
      return value if value.is_a?(Array)
      return [] if value.blank?

      PG::TextDecoder::Array.new.decode(value.to_s)
    end

    def weekly_project_stats(user:, scope:)
      ranges = week_ranges(user.timezone)
      result = ranges.to_h { |week_key, *_| [ week_key, {} ] }

      timeline_scope = scope.with_valid_timestamps.where.not(time: nil).unscope(:group, :select, :order)
      predecessor_sql = timeline_scope.where("time < ?", ranges.last[1])
        .select("DISTINCT ON (project) id, time, project")
        .order(:project, time: :desc, id: :desc)
        .to_sql
      in_range_sql = timeline_scope.where(time: ranges.last[1]..ranges.first[2])
        .select(:id, :time, :project)
        .to_sql
      relation_sql = "(#{predecessor_sql}) UNION ALL (#{in_range_sql})"

      quoted_timezone = Heartbeat.connection.quote(user.timezone)
      weekly_start = Heartbeat.connection.quote(ranges.last[1])
      weekly_end = Heartbeat.connection.quote(ranges.first[2])
      week_group_sql = "CASE WHEN time BETWEEN #{weekly_start} AND #{weekly_end} THEN DATE_TRUNC('week', to_timestamp(time) AT TIME ZONE #{quoted_timezone}) END"

      rows = Heartbeat.connection.select_all(<<~SQL.squish)
        SELECT TO_CHAR(week_group, 'YYYY-MM-DD') AS week_key,
               grouped_time,
               COALESCE(SUM(diff), 0)::integer AS duration
        FROM (
          SELECT project AS grouped_time,
                 #{week_group_sql} AS week_group,
                 CASE
                   WHEN LAG(time) OVER (PARTITION BY project ORDER BY time, id) IS NULL THEN 0
                   ELSE LEAST(
                     time - LAG(time) OVER (PARTITION BY project ORDER BY time, id),
                     #{Heartbeat.heartbeat_timeout_duration.to_i}
                   )
                 END AS diff
          FROM (#{relation_sql}) dashboard_heartbeats
        ) diffs
        WHERE week_group IS NOT NULL
        GROUP BY week_group, grouped_time
        ORDER BY week_key DESC, grouped_time
      SQL

      rows.each do |row|
        result[row["week_key"]][row["grouped_time"]] = row["duration"].to_i
      end

      result
    end

    def today_stats_snapshot(user:, scope:)
      Time.use_zone(user.timezone) do
        timeout = Heartbeat.heartbeat_timeout_duration.to_i
        today_scope = scope.today
        today_sql = today_scope.to_sql
        heartbeat_scope = scope.with_valid_timestamps.where.not(time: nil).unscope(:group, :select, :order)
        previous_heartbeat = heartbeat_scope.where("time < ?", Time.current.beginning_of_day.to_f)
          .order(time: :desc, id: :desc).limit(1).select(:id, :time)
        today_heartbeats = today_scope.with_valid_timestamps.where.not(time: nil)
          .unscope(:group, :select, :order).select(:id, :time)
        heartbeat_sql = "(#{previous_heartbeat.to_sql}) UNION ALL (#{today_heartbeats.to_sql})"

        rows = Heartbeat.connection.select_all(<<~SQL.squish).to_a
          WITH heartbeat_rows AS (#{heartbeat_sql}),
               timeline AS (
                 SELECT id, time, LAG(time) OVER (ORDER BY time, id) AS previous_time
                 FROM heartbeat_rows
               ),
               today_rows AS (#{today_sql}),
               duration_calc AS (
                 SELECT
                   CASE WHEN timeline.previous_time IS NULL THEN 0
                        ELSE LEAST(timeline.time - timeline.previous_time, #{timeout}) END AS diff
                 FROM timeline
                 INNER JOIN today_rows ON today_rows.id = timeline.id
                 WHERE timeline.time >= 0 AND timeline.time <= 253402300799
               ),
               total_duration AS (SELECT COALESCE(SUM(diff), 0)::integer AS total FROM duration_calc)
          SELECT DISTINCT
            language,
            editor,
            COUNT(*) OVER (PARTITION BY language) AS language_count,
            COUNT(*) OVER (PARTITION BY editor) AS editor_count,
            (SELECT total FROM total_duration) AS total_duration
          FROM today_rows
        SQL

        language_categories = rows
          .map { |row| [ row["language"], row["language_count"].to_i ] }
          .reject { |language, _| language.blank? }
          .uniq
          .group_by { |language, _| language.categorize_language }
          .transform_values { |pairs| pairs.sum { |_, count| count } }
          .reject { |category, _| category.blank? }
          .sort_by { |_, count| -count }
          .map(&:first)

        editor_keys = rows
          .map { |row| [ row["editor"], row["editor_count"].to_i ] }
          .reject { |editor, _| editor.blank? }
          .uniq
          .sort_by { |_, count| -count }
          .map(&:first)

        {
          timezone: user.timezone,
          today_date: Date.current.iso8601,
          todays_duration_seconds: rows.first&.fetch("total_duration").to_i,
          todays_language_categories: language_categories,
          todays_editor_keys: editor_keys
        }
      end
    end

    def activity_graph_snapshot(user:, scope:)
      start_date, end_date = activity_graph_date_range(user.timezone)
      durations = Time.use_zone(user.timezone) { scope.daily_durations(user_timezone: user.timezone).to_h }

      {
        timezone: user.timezone,
        start_date: start_date,
        end_date: end_date,
        duration_by_date: durations.transform_keys { |date| date.to_date.iso8601 }.transform_values(&:to_i)
      }
    end

    def activity_graph_result(start_date:, end_date:, duration_by_date:, timezone:)
      {
        start_date: start_date,
        end_date: end_date,
        duration_by_date: duration_by_date.to_h.transform_keys { |date| date.to_s }.transform_values(&:to_i),
        busiest_day_seconds: 8.hours.to_i,
        timezone_label: ActiveSupport::TimeZone[timezone]&.to_s || timezone
      }
    end

    def coding_rhythm_snapshot(user:, scope:)
      relation_sql = scope.with_valid_timestamps.where.not(time: nil).select(:id, :time).to_sql
      quoted_timezone = Heartbeat.connection.quote(user.timezone)
      local_time_sql = "to_timestamp(time) AT TIME ZONE #{quoted_timezone}"
      timeout = Heartbeat.heartbeat_timeout_duration.to_i

      rows = Heartbeat.connection.select_all(<<~SQL.squish)
        SELECT weekday, hour, COALESCE(SUM(diff), 0)::integer AS duration
        FROM (
          SELECT EXTRACT(ISODOW FROM #{local_time_sql})::integer AS weekday,
                 EXTRACT(HOUR FROM #{local_time_sql})::integer AS hour,
                 CASE
                   WHEN LAG(time) OVER (ORDER BY time, id) IS NULL THEN 0
                   ELSE LEAST(time - LAG(time) OVER (ORDER BY time, id), #{timeout})
                 END AS diff
          FROM (#{relation_sql}) coding_rhythm_heartbeats
        ) diffs
        GROUP BY weekday, hour
        ORDER BY weekday, hour
      SQL

      {
        timezone: user.timezone,
        duration_by_slot: rows.to_h { |row| [ "#{row['weekday']}-#{row['hour']}", row["duration"].to_i ] }
      }
    end

    def coding_rhythm_result(payload, timezone:)
      durations = payload&.fetch("duration_by_slot", nil) || payload&.fetch(:duration_by_slot, nil) || {}
      {
        duration_by_slot: durations.transform_values(&:to_i),
        timezone_label: ActiveSupport::TimeZone[timezone]&.to_s || timezone
      }
    end

    def week_ranges(timezone)
      Time.use_zone(timezone) do
        (0..11).map do |week_offset|
          week_start = week_offset.weeks.ago.beginning_of_week
          # Float timestamps can round end_of_week up to the next Monday midnight.
          [ week_start.to_date.iso8601, week_start.to_f, week_start.next_week.beginning_of_week.to_f.prev_float ]
        end
      end
    end

    def activity_graph_date_range(timezone)
      Time.use_zone(timezone) do
        [ 365.days.ago.to_date.iso8601, Date.current.iso8601 ]
      end
    end

    def adaptive_filtered_snapshot(user:, scope:)
      matches = yield scope.with_valid_timestamps
      attributed = if matches.reorder(nil).limit(PREDECESSOR_LOOKUP_LIMIT + 1).count <= PREDECESSOR_LOOKUP_LIMIT
        predecessor_dashboard_scope(timeline: scope, matches: matches)
      else
        yield attributed_dashboard_scope(scope)
      end
      filtered_query_snapshot(user: user, scope: attributed)
    end

    def predecessor_dashboard_scope(timeline:, matches:)
      current_sql = matches.reorder(nil).select(:id, :time, *GROUPED_DIMENSIONS).to_sql
      previous_sql = timeline.with_valid_timestamps
        .where("(heartbeats.time, heartbeats.id) < (current_heartbeat.time, current_heartbeat.id)")
        .reorder(time: :desc, id: :desc).limit(1).select(:time).to_sql
      timeout = Heartbeat.heartbeat_timeout_duration.to_i
      attributed_sql = <<~SQL.squish
        SELECT current_heartbeat.*,
               LEAST(COALESCE(current_heartbeat.time - previous_heartbeat.time, 0), #{timeout}) AS duration
        FROM (#{current_sql}) current_heartbeat
        LEFT JOIN LATERAL (#{previous_sql}) previous_heartbeat ON TRUE
      SQL
      Heartbeat.unscoped.from("(#{attributed_sql}) heartbeats")
    end

    # Date range and archive eligibility belong inside this window; dashboard
    # dimension filters belong outside it. Each gap belongs to the current row.
    def attributed_dashboard_scope(scope)
      timeout = Heartbeat.heartbeat_timeout_duration.to_i
      timeline = scope.with_valid_timestamps.reorder(nil).select(
        :id, :time, *GROUPED_DIMENSIONS,
        Arel.sql("LEAST(COALESCE(time - LAG(time) OVER (ORDER BY time, id), 0), #{timeout}) AS duration")
      )
      Heartbeat.unscoped.from(timeline, :heartbeats)
    end

    def filtered_query_snapshot(user:, scope:)
      # Materialize after filtering so every aggregate reuses the same small set
      # of attributed rows instead of sorting/windowing the full timeline again.
      relation_sql = scope.select(:time, *GROUPED_DIMENSIONS, :duration).to_sql
      timezone = Heartbeat.connection.quote(user.timezone)
      local_time = "to_timestamp(time) AT TIME ZONE #{timezone}"
      ranges = week_ranges(user.timezone)
      week = "TO_CHAR(DATE_TRUNC('week', #{local_time}), 'YYYY-MM-DD')"
      slot = "CONCAT(EXTRACT(ISODOW FROM #{local_time})::integer, '-', EXTRACT(HOUR FROM #{local_time})::integer)"
      aggregates = [ <<~SQL.squish ]
        SELECT 'total' AS dimension, NULL::text AS bucket, NULL::text AS week_key,
               COALESCE(SUM(duration), 0) AS duration, COUNT(*) AS heartbeats,
               NULL::double precision AS first_contribution
        FROM filtered
      SQL
      GROUPED_DIMENSIONS.each do |field|
        aggregates << <<~SQL.squish
          SELECT '#{field}', #{field}::text, NULL::text, SUM(duration), NULL::bigint,
                 MIN(time) FILTER (WHERE duration > 0)
          FROM filtered GROUP BY #{field}
        SQL
      end
      aggregates << <<~SQL.squish
        SELECT 'weekly_project', project::text, #{week}, SUM(duration), NULL::bigint,
               MIN(time) FILTER (WHERE duration > 0)
        FROM filtered
        WHERE time BETWEEN #{Heartbeat.connection.quote(ranges.last[1])} AND #{Heartbeat.connection.quote(ranges.first[2])}
        GROUP BY #{week}, project
      SQL
      aggregates << <<~SQL.squish
        SELECT 'coding_rhythm', #{slot}, NULL::text, SUM(duration), NULL::bigint,
               MIN(time) FILTER (WHERE duration > 0)
        FROM filtered GROUP BY #{slot}
      SQL

      rows = Heartbeat.connection.select_all(<<~SQL.squish)
        WITH filtered AS MATERIALIZED (#{relation_sql})
        #{aggregates.join(' UNION ALL ')}
        ORDER BY dimension, first_contribution NULLS LAST, bucket
      SQL
      snapshot = {
        total_time: 0,
        total_heartbeats: 0,
        grouped_durations: GROUPED_DIMENSIONS.index_with { {} },
        weekly_project_stats: ranges.to_h { |key, *_| [ key, {} ] },
        coding_rhythm: { timezone: user.timezone, duration_by_slot: {} }
      }
      running_duration = Hash.new(0.0)
      rows.each do |row|
        duration = row["duration"].to_f
        case row["dimension"]
        when "total"
          snapshot[:total_time] = duration.round
          snapshot[:total_heartbeats] = row["heartbeats"].to_i
        when "weekly_project"
          snapshot[:weekly_project_stats].fetch(row["week_key"])[row["bucket"]] = duration.round
        when "coding_rhythm"
          snapshot[:coding_rhythm][:duration_by_slot][row["bucket"]] = duration.round
        else
          field = row["dimension"].to_sym
          previous_total = running_duration[field].round(half: :even)
          running_duration[field] += duration
          snapshot[:grouped_durations].fetch(field)[row["bucket"]] =
            running_duration[field].round(half: :even) - previous_total
        end
      end
      snapshot
    end

    # Live aggregate snapshot used by the unfiltered non-rollup dashboard path.
    # Returns the same shape as the rollup-derived aggregate snapshot.
    def aggregate_query_snapshot(user:, scope:)
      attributed = attributed_dashboard_snapshot(
        scope:, fields: GROUPED_DIMENSIONS - [ :project ], timezone: user.timezone
      )
      projects = project_rollups_snapshot(scope:, timezone: user.timezone)
      {
        total_time: attributed.fetch(:total_time),
        total_heartbeats: attributed.fetch(:total_heartbeats),
        grouped_durations: attributed.fetch(:grouped_durations).merge(
          project: projects.fetch(:durations)
        ),
        weekly_project_stats: projects.fetch(:weekly_project_stats),
        coding_rhythm: attributed.fetch(:coding_rhythm)
      }
    end

    # Reject project entries that should not appear in dashboard summaries.
    def grouped_durations_for(grouped_durations, field, archived)
      stats = grouped_durations.fetch(field, {})
      return stats unless field == :project

      stats.reject { |project, _| archived.include?(project) || ProjectNameUtils.broken?(project) }
    end

    # Fill aggregate display fields onto `result` from a snapshot.
    # `snapshot` must respond to fetch for: total_time, total_heartbeats, grouped_durations,
    # weekly_project_stats, and coding_rhythm.
    def fill_aggregate_result(result:, snapshot:, archived:, helpers:)
      grouped_durations = snapshot.fetch(:grouped_durations)
      weekly = snapshot.fetch(:weekly_project_stats)

      result[:total_time] = snapshot.fetch(:total_time)
      result[:total_heartbeats] = snapshot.fetch(:total_heartbeats)

      project_durations = grouped_durations_for(grouped_durations, :project, archived)
      result["top_project"] = project_durations.max_by { |_, duration| duration }&.first

      unless result["singular_project"]
        result[:project_durations] = project_durations.sort_by { |_, duration| -duration }.first(10).to_h
      end

      %i[language editor operating_system category].each do |field|
        # Chart and card totals must share display buckets because raw aliases collapse to one label.
        bucket_key = case field
        when :language then ->(raw) { raw.to_s.categorize_language }
        when :editor then ->(raw) { helpers.display_editor_name(raw) }
        when :operating_system then ->(raw) { helpers.display_os_name(raw) }
        else ->(raw) { raw.to_s }
        end

        stats = grouped_durations.fetch(field, {}).each_with_object({}) do |(raw, duration), agg|
          next if raw.to_s.blank?

          key = bucket_key.call(raw)
          next if key.to_s.blank?

          agg[key] = (agg[key] || 0) + duration
        end
        result[:coding_category_stats] = stats.slice("ai coding", "coding") if field == :category

        display_stats = stats.sort_by { |_, duration| -duration }.first(10).map { |key, value|
          label = field == :language ? helpers.display_language_name(key) : key
          [ label, value ]
        }.to_h
        result["top_#{field}"] = display_stats.keys.first
        result["#{field}_stats"] = display_stats unless result["singular_#{field}"]
      end

      if result["language_stats"].present?
        result[:language_colors] = LanguageUtils.colors_for(result["language_stats"].keys)
      end

      result[:weekly_project_stats] = weekly.transform_values do |stats|
        stats.reject { |project, _| archived.include?(project) || ProjectNameUtils.broken?(project) }
      end
      rhythm = snapshot.fetch(:coding_rhythm)
      result[:coding_rhythm] = coding_rhythm_result(
        rhythm,
        timezone: rhythm[:timezone] || rhythm["timezone"]
      )
    end

    def today_stats_display(snapshot_or_payload, helpers:)
      payload = snapshot_or_payload || {}
      duration = (payload[:todays_duration_seconds] || payload["todays_duration_seconds"]).to_i
      language_categories = payload[:todays_language_categories] || payload["todays_language_categories"]
      editor_keys = payload[:todays_editor_keys] || payload["todays_editor_keys"]

      todays_languages = Array(language_categories).filter_map do |language|
        helpers.display_language_name(language) if language.present?
      end
      todays_editors = Array(editor_keys).filter_map do |editor|
        helpers.display_editor_name(editor) if editor.present?
      end

      {
        show_logged_time_sentence: duration > 1.minute && (todays_languages.any? || todays_editors.any?),
        todays_duration_display: helpers.short_time_detailed(duration),
        todays_languages: todays_languages,
        todays_editors: todays_editors
      }
    end
  end
end
