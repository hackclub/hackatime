class DashboardRollupRefreshService < ApplicationService
  GROUPED_DIMENSIONS = DashboardData::Snapshots::GROUPED_DIMENSIONS
  WEEKLY_PROJECT_DIMENSION = DashboardData::Snapshots::WEEKLY_PROJECT_DIMENSION

  def initialize(user:)
    @user = user
    @scope = user.heartbeats_excluding_archived_projects
  end

  def call
    DashboardRollup.with_refresh_lock(@user.id) { refresh }
  end

  def refresh
    now = Time.current
    source_generation = User.where(id: @user.id).pick(:dashboard_rollup_generation).to_i
    project_rollups = DashboardData::Snapshots.project_rollups_snapshot(scope: @scope, timezone: @user.timezone)
    attributed_snapshot = DashboardData::Snapshots.attributed_dashboard_snapshot(
      scope: @scope, fields: GROUPED_DIMENSIONS - [ :project ], timezone: @user.timezone
    )
    records = [
      build_record(dimension: DashboardRollup::TOTAL_DIMENSION, bucket: nil,
                   total_seconds: attributed_snapshot.fetch(:total_time), now:, source_generation:,
                   payload: { timezone: @user.timezone },
                   source_heartbeats_count: attributed_snapshot.fetch(:total_heartbeats),
                   source_max_heartbeat_time: attributed_snapshot.fetch(:source_max_heartbeat_time)),
      build_record(dimension: DashboardRollup::FILTER_OPTIONS_DIMENSION, bucket: nil,
                   total_seconds: 0, now:, payload: filter_options_payload),
      build_record(dimension: DashboardRollup::ACTIVITY_GRAPH_DIMENSION, bucket: nil,
                   total_seconds: 0, now:, payload: attributed_snapshot.fetch(:activity_graph)),
      build_record(dimension: DashboardRollup::TODAY_STATS_DIMENSION, bucket: nil,
                   total_seconds: 0, now:,
                   payload: DashboardData::Snapshots.today_stats_snapshot(user: @user, scope: @scope)),
      build_record(dimension: DashboardRollup::CODING_RHYTHM_DIMENSION, bucket: nil,
                   total_seconds: 0, now:, payload: attributed_snapshot.fetch(:coding_rhythm))
    ]

    grouped_durations = attributed_snapshot.fetch(:grouped_durations)
    grouped_durations[:project] = project_rollups.fetch(:durations)
    grouped_durations.each do |dimension, buckets|
      buckets.each do |bucket, total_seconds|
        records << build_record(dimension:, bucket:, total_seconds:, now:)
      end
    end
    project_rollups.fetch(:weekly_project_stats).each do |week_key, projects|
      projects.each do |project, total_seconds|
        records << build_record(dimension: WEEKLY_PROJECT_DIMENSION,
                                bucket: [ week_key, project ].to_json, total_seconds:, now:)
      end
    end
    project_rollups.fetch(:details).each do |project, details|
      records << build_record(
        dimension: DashboardRollup::PROJECT_DETAILS_DIMENSION, bucket: project,
        total_seconds: details.fetch(:total_seconds), now:,
        source_heartbeats_count: details.fetch(:total_heartbeats),
        source_max_heartbeat_time: details.fetch(:last_heartbeat),
        payload: {
          first_heartbeat: details.fetch(:first_heartbeat),
          last_heartbeat: details.fetch(:last_heartbeat),
          languages: details.fetch(:languages)
        }
      )
    end

    DashboardRollup.transaction do
      DashboardRollup.where(user_id: @user.id).delete_all
      DashboardRollup.insert_all!(records)
    end
  end

  private

  def build_record(
    dimension:,
    bucket:,
    total_seconds:,
    now:,
    source_generation: nil,
    source_heartbeats_count: nil,
    source_max_heartbeat_time: nil,
    payload: nil
  )
    {
      user_id: @user.id,
      dimension: dimension.to_s,
      bucket_value: bucket.to_s,
      bucket_value_present: !bucket.nil?,
      total_seconds: total_seconds.to_i,
      source_generation:,
      source_heartbeats_count:,
      source_max_heartbeat_time:,
      payload:,
      created_at: now,
      updated_at: now
    }
  end

  def filter_options_payload
    GROUPED_DIMENSIONS.index_with { |d| @scope.distinct_values(d).compact_blank.sort }
  end
end
