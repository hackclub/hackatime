require "test_helper"

class DashboardRollupRefreshServiceTest < ActiveSupport::TestCase
  test "rebuilds dashboard rollups from current heartbeat aggregates" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user)

      create_heartbeat(user, "2026-04-07 09:00:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-07 09:01:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-13 10:00:00 UTC", project: nil, language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-13 10:01:00 UTC", project: nil, language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-13 10:03:00 UTC", project: "beta", language: "javascript", editor: "zed", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-04-13 10:05:00 UTC", project: "beta", language: "javascript", editor: "zed", operating_system: "linux", category: "browsing")
      create_heartbeat(user, "2026-04-14 09:00:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-14 09:01:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")

      DashboardRollupRefreshService.new(user: user).call

      total_row = DashboardRollup.find_by!(user: user, dimension: DashboardRollup::TOTAL_DIMENSION)
      filter_options_row = DashboardRollup.find_by!(user: user, dimension: DashboardRollup::FILTER_OPTIONS_DIMENSION)
      activity_graph_row = DashboardRollup.find_by!(user: user, dimension: DashboardRollup::ACTIVITY_GRAPH_DIMENSION)
      today_stats_row = DashboardRollup.find_by!(user: user, dimension: DashboardRollup::TODAY_STATS_DIMENSION)
      coding_rhythm_row = DashboardRollup.find_by!(user: user, dimension: DashboardRollup::CODING_RHYTHM_DIMENSION)

      assert_equal user.heartbeats.duration_seconds, total_row.total_seconds
      assert_equal user.heartbeats.count, total_row.source_heartbeats_count
      assert_equal user.heartbeats.maximum(:time), total_row.source_max_heartbeat_time

      assert_equal(
        user.heartbeats.group(:project).duration_seconds,
        DashboardRollup.where(user: user, dimension: "project").to_h { |row| [ row.bucket, row.total_seconds ] }
      )

      language_buckets = DashboardRollup.where(user: user, dimension: "language")
        .to_h { |row| [ row.bucket, row.total_seconds ] }
      assert_equal Heartbeat.attributed_durations_by(user.heartbeats, :language), language_buckets
      assert_equal user.heartbeats.duration_seconds, language_buckets.values.sum
      assert_not_includes language_buckets.keys, "Unknown"

      %i[editor operating_system category].each do |dimension|
        actual = DashboardRollup.where(user: user, dimension: dimension.to_s).to_h do |row|
          [ row.bucket, row.total_seconds ]
        end
        assert_equal Heartbeat.attributed_durations_by(user.heartbeats, dimension), actual
      end

      assert_equal [ "alpha", "beta" ], filter_options_row.payload["project"]
      assert_equal [ "javascript", "ruby" ], filter_options_row.payload["language"]
      assert_equal [ "vscode", "zed" ], filter_options_row.payload["editor"]
      assert_equal [ "linux", "macos" ], filter_options_row.payload["operating_system"]
      assert_equal [ "browsing", "coding" ], filter_options_row.payload["category"]

      assert_equal "UTC", activity_graph_row.payload["timezone"]
      assert_equal "2025-04-14", activity_graph_row.payload["start_date"]
      assert_equal "2026-04-14", activity_graph_row.payload["end_date"]
      assert_equal 180, activity_graph_row.payload.fetch("duration_by_date").fetch("2026-04-14")

      assert_equal "UTC", today_stats_row.payload["timezone"]
      assert_equal "2026-04-14", today_stats_row.payload["today_date"]
      assert_equal 180, today_stats_row.payload["todays_duration_seconds"]
      assert_equal [ "Ruby" ], today_stats_row.payload["todays_language_categories"]
      assert_equal [ "vscode" ], today_stats_row.payload["todays_editor_keys"]

      assert_equal "UTC", coding_rhythm_row.payload["timezone"]
      assert_equal 420, coding_rhythm_row.payload.dig("duration_by_slot", "1-10")
      assert_equal 240, coding_rhythm_row.payload.dig("duration_by_slot", "2-9")
    end
  end

  test "project rollups retain independent project time even when streams overlap" do
    user = create(:user, timezone: "UTC")
    base = Time.utc(2026, 12, 28, 9).to_f
    [ [ "alpha", 0 ], [ "beta", 30 ], [ "alpha", 60 ], [ "beta", 90 ] ].each do |project, offset|
      create(:heartbeat, user:, time: base + offset, project:, category: "coding",
        entity: "src/main.rb", type: "file", source_type: :test_entry)
    end

    DashboardRollupRefreshService.new(user:).call

    total = DashboardRollup.find_by!(user:, dimension: DashboardRollup::TOTAL_DIMENSION).total_seconds
    projects = DashboardRollup.where(user:, dimension: "project").to_h { |row| [ row.bucket, row.total_seconds ] }

    assert_equal 90, total
    assert_equal({ "alpha" => 60, "beta" => 60 }, projects)
    assert_equal 120, projects.values.sum
    assert_operator projects.values.sum, :>, total
  end

  test "weekly project stats omit gaps that cross the local week boundary" do
    travel_to Time.utc(2026, 12, 28, 12, 0, 0) do
      user = create(:user, timezone: "UTC")
      create_heartbeat(user, "2026-12-27 23:59:30 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-12-28 00:00:30 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")

      snapshot = DashboardData::Snapshots.project_rollups_snapshot(scope: user.heartbeats, timezone: user.timezone)
      fallback_weekly_stats = DashboardData::Snapshots.weekly_project_stats(user:, scope: user.heartbeats)
      activity_snapshot = DashboardData::Snapshots.attributed_dashboard_snapshot(
        scope: user.heartbeats, fields: [ :language ], timezone: user.timezone
      )

      assert_equal 60, snapshot[:durations].fetch("alpha")
      assert_equal 0, snapshot[:weekly_project_stats].fetch("2026-12-21").fetch("alpha")
      assert_equal 60, snapshot[:weekly_project_stats].fetch("2026-12-28").fetch("alpha")
      assert_equal 60, snapshot[:weekly_project_stats].values.sum { |week| week.fetch("alpha", 0) }
      assert_equal 60, fallback_weekly_stats.values.sum { |week| week.fetch("alpha", 0) }
      assert_equal 60, activity_snapshot.fetch(:total_time)
      assert_equal 60, activity_snapshot.fetch(:activity_graph).fetch(:duration_by_date).fetch("2026-12-28")
      assert_equal 60, activity_snapshot.fetch(:activity_graph).fetch(:duration_by_date).values.sum
    end
  end

  test "attributes local midnight and week-boundary gaps using the closing heartbeat timezone" do
    travel_to Time.utc(2026, 12, 29, 12, 0, 0) do
      user = create(:user, timezone: "America/Los_Angeles")
      create_heartbeat(user, "2026-12-28 07:59:30 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-12-28 08:00:30 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")

      weekly = DashboardData::Snapshots.project_rollups_snapshot(scope: user.heartbeats, timezone: user.timezone)
      fallback = DashboardData::Snapshots.weekly_project_stats(user:, scope: user.heartbeats)
      activity = DashboardData::Snapshots.attributed_dashboard_snapshot(scope: user.heartbeats, fields: [ :language ], timezone: user.timezone)

      assert_equal 60, weekly[:weekly_project_stats].fetch("2026-12-28").fetch("alpha")
      assert_equal 60, fallback.fetch("2026-12-28").fetch("alpha")
      assert_equal 60, activity.fetch(:activity_graph).fetch(:duration_by_date).fetch("2026-12-28")
      assert_equal 60, activity.fetch(:activity_graph).fetch(:duration_by_date).values.sum
    end
  end

  test "attributes spring-forward DST intervals as elapsed seconds" do
    travel_to Time.utc(2026, 3, 9, 12, 0, 0) do
      user = create(:user, timezone: "America/New_York")
      create_heartbeat(user, "2026-03-08 06:59:30 UTC", project: "dst-spring", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-03-08 07:00:30 UTC", project: "dst-spring", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")

      weekly = DashboardData::Snapshots.project_rollups_snapshot(scope: user.heartbeats, timezone: user.timezone)
      activity = DashboardData::Snapshots.attributed_dashboard_snapshot(scope: user.heartbeats, fields: [ :language ], timezone: user.timezone)

      assert_equal 60, weekly[:weekly_project_stats].fetch("2026-03-02").fetch("dst-spring")
      assert_equal 60, activity.fetch(:activity_graph).fetch(:duration_by_date).fetch("2026-03-08")
      assert_equal 60, activity.fetch(:total_time)
    end
  end

  test "attributes fall-back DST intervals as elapsed seconds across the repeated hour" do
    travel_to Time.utc(2026, 11, 2, 12, 0, 0) do
      user = create(:user, timezone: "America/New_York")
      create_heartbeat(user, "2026-11-01 05:59:30 UTC", project: "dst-fall", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-11-01 06:00:30 UTC", project: "dst-fall", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")

      weekly = DashboardData::Snapshots.project_rollups_snapshot(scope: user.heartbeats, timezone: user.timezone)
      activity = DashboardData::Snapshots.attributed_dashboard_snapshot(scope: user.heartbeats, fields: [ :language ], timezone: user.timezone)

      assert_equal 60, weekly[:weekly_project_stats].fetch("2026-10-26").fetch("dst-fall")
      assert_equal 60, activity.fetch(:activity_graph).fetch(:duration_by_date).fetch("2026-11-01")
      assert_equal 60, activity.fetch(:total_time)
    end
  end

  test "builds weekly project stats in the project rollup query" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user, timezone: "America/New_York")
      create_heartbeat(user, "2026-04-06 03:59:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-04-06 04:01:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-04-06 04:02:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-04-13 03:59:00 UTC", project: "beta", language: "python", editor: "zed", operating_system: "windows", category: "coding")
      create_heartbeat(user, "2026-04-13 04:01:00 UTC", project: "beta", language: "python", editor: "zed", operating_system: "windows", category: "coding")
      create_heartbeat(user, "2026-04-13 04:02:00 UTC", project: "beta", language: "python", editor: "zed", operating_system: "windows", category: "coding")
      create_heartbeat(user, "2026-04-13 04:03:00 UTC", project: nil, language: "javascript", editor: "vim", operating_system: "macos", category: "coding")

      queries = []
      subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |_name, _started, _finished, _id, payload|
        queries << payload[:sql] unless payload[:name] == "SCHEMA" || payload[:cached]
      end
      snapshot = DashboardData::Snapshots.project_rollups_snapshot(
        scope: user.heartbeats, timezone: user.timezone
      )
      ActiveSupport::Notifications.unsubscribe(subscriber)

      assert_equal 1, queries.length
      assert_equal DashboardData::Snapshots.weekly_project_stats(user:, scope: user.heartbeats),
        snapshot[:weekly_project_stats]
      assert_equal 180, snapshot[:weekly_project_stats]["2026-04-06"]["alpha"]
      assert_equal 180, snapshot[:weekly_project_stats]["2026-04-13"]["beta"]
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
    end
  end

  test "aggregate dashboard snapshots preserve fractional seconds across totals and calendar buckets" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user, timezone: "UTC")
      create_heartbeat(user, "2026-04-14 09:00:00.000 UTC", project: "fractional", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-04-14 09:00:00.750 UTC", project: "fractional", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")

      scope = user.heartbeats
      snapshot = DashboardData::Snapshots.attributed_dashboard_snapshot(scope:, fields: [ :language ], timezone: user.timezone)

      assert_equal 1, scope.duration_seconds
      assert_equal 1, snapshot[:total_time]
      assert_equal 1, snapshot[:grouped_durations].fetch(:language).fetch("ruby")
      assert_equal 1, snapshot[:coding_rhythm][:duration_by_slot].fetch("2-9")
      assert_equal 1, snapshot[:activity_graph][:duration_by_date].fetch("2026-04-14")
    end
  end

  test "dashboard dimension rounding follows the first positive heartbeat contribution" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user, timezone: "UTC")
      base = Time.utc(2026, 4, 14, 9, 0, 0).to_f
      [ [ "ruby", 0.0 ], [ "ruby", 0.5 ], [ "python", 1.0 ] ].each do |language, offset|
        create(:heartbeat, user:, time: base + offset, project: "rounding", language:, editor: "vscode",
          operating_system: "linux", category: "coding", source_type: :test_entry)
      end

      scope = user.heartbeats
      expected = Heartbeat.attributed_durations_by(scope, :language)
      snapshot = DashboardData::Snapshots.attributed_dashboard_snapshot(scope:, fields: [ :language ], timezone: user.timezone)

      assert_equal({ "ruby" => 0, "python" => 1 }, expected)
      assert_equal expected, snapshot[:grouped_durations].fetch(:language)
    end
  end

  test "filtered dashboard snapshots preserve fractional seconds and chronological bucket rounding" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user, timezone: "UTC")
      base = Time.utc(2026, 4, 14, 9, 0, 0).to_f
      [ [ "ruby", 0.0 ], [ "ruby", 0.5 ], [ "python", 1.0 ] ].each do |language, offset|
        create(:heartbeat, user:, time: base + offset, project: "rounding", language:, editor: "vscode",
          operating_system: "linux", category: "coding", source_type: :test_entry)
      end

      attributed = DashboardData::Snapshots.attributed_dashboard_scope(user.heartbeats)
      filtered = attributed.where(editor: "vscode")
      snapshot = DashboardData::Snapshots.filtered_query_snapshot(user:, scope: filtered)

      assert_equal 1, snapshot[:total_time]
      assert_equal({ "ruby" => 0, "python" => 1 }, snapshot[:grouped_durations].fetch(:language))
      assert_equal 1, snapshot[:coding_rhythm][:duration_by_slot].fetch("2-9")
      assert_equal 1, snapshot[:weekly_project_stats].fetch("2026-04-13").fetch("rounding")
    end
  end
  test "weekly rollups exclude the next Monday midnight" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user, timezone: "UTC")
      next_week_start = Time.utc(2026, 4, 20, 0, 0, 0).to_f
      create(:heartbeat, user:, time: next_week_start, project: "next-week", language: "ruby", editor: "vscode",
        operating_system: "linux", category: "coding", source_type: :test_entry)

      scope = user.heartbeats
      rollup_snapshot = DashboardData::Snapshots.project_rollups_snapshot(scope:, timezone: user.timezone)
      fallback_stats = DashboardData::Snapshots.weekly_project_stats(user:, scope:)

      assert_equal 12, rollup_snapshot[:weekly_project_stats].length
      assert rollup_snapshot[:weekly_project_stats].values.none? { |projects| projects.key?("next-week") }
      assert_equal 12, fallback_stats.length
      assert fallback_stats.values.none? { |projects| projects.key?("next-week") }
    end
  end
  test "weekly fallback retains the predecessor before the oldest displayed week" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user, timezone: "UTC")
      oldest_week_key, oldest_week_start, = DashboardData::Snapshots.week_ranges(user.timezone).last

      [ oldest_week_start - 30, oldest_week_start + 30 ].each do |timestamp|
        create(:heartbeat, user:, time: timestamp, project: "oldest-week", language: "ruby", editor: "vscode",
          operating_system: "linux", category: "coding", source_type: :test_entry)
      end

      scope = user.heartbeats
      rollup_snapshot = DashboardData::Snapshots.project_rollups_snapshot(scope:, timezone: user.timezone)
      fallback_stats = DashboardData::Snapshots.weekly_project_stats(user:, scope:)

      assert_equal 60, rollup_snapshot[:weekly_project_stats].fetch(oldest_week_key).fetch("oldest-week")
      assert_equal 60, fallback_stats.fetch(oldest_week_key).fetch("oldest-week")
    end
  end
  test "attributes dashboard dimensions, total, coding rhythm, and activity graph in one query" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user, timezone: "America/New_York")
      create_heartbeat(user, "2025-11-02 05:59:00 UTC", project: "dst", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2025-11-02 06:01:00 UTC", project: "dst", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2025-11-02 06:02:00 UTC", project: "dst", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2025-04-14 11:59:00 UTC", project: "boundary", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2025-04-14 12:01:00 UTC", project: "boundary", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2025-04-14 12:02:00 UTC", project: "boundary", language: "ruby", editor: "vscode", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-04-14 09:00:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-14 09:01:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-14 09:03:00 UTC", project: "beta", language: "javascript", editor: "zed", operating_system: "linux", category: "browsing")

      scope = user.heartbeats
      queries = []
      subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |_name, _started, _finished, _id, payload|
        queries << payload[:sql] unless payload[:name] == "SCHEMA" || payload[:cached]
      end
      snapshot = DashboardData::Snapshots.attributed_dashboard_snapshot(
        scope:, fields: %i[language editor operating_system category], timezone: user.timezone
      )
      ActiveSupport::Notifications.unsubscribe(subscriber)

      assert_equal 1, queries.length
      assert_equal scope.duration_seconds, snapshot[:total_time]
      assert_equal scope.count, snapshot[:total_heartbeats]
      assert_equal scope.maximum(:time), snapshot[:source_max_heartbeat_time]
      %i[language editor operating_system category].each do |dimension|
        assert_equal Heartbeat.attributed_durations_by(scope, dimension), snapshot[:grouped_durations].fetch(dimension)
      end
      assert_equal DashboardData::Snapshots.coding_rhythm_snapshot(user:, scope:), snapshot[:coding_rhythm]
      assert_equal DashboardData::Snapshots.activity_graph_snapshot(user:, scope:), snapshot[:activity_graph]
      assert_equal 60, snapshot[:activity_graph][:duration_by_date]["2025-04-14"]
      assert_equal 300, snapshot[:activity_graph][:duration_by_date]["2025-11-02"]
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
    end
  end

  test "keeps a newer heartbeat generation dirty after publishing an older snapshot" do
    user = create(:user)
    DashboardRollup.mark_dirty(user.id)
    original_insert_all = DashboardRollup.method(:insert_all!)
    DashboardRollup.define_singleton_method(:insert_all!) do |*args, **kwargs|
      DashboardRollup.mark_dirty(user.id)
      original_insert_all.call(*args, **kwargs)
    end

    DashboardRollupRefreshService.new(user: user).call

    total_row = DashboardRollup.find_by!(user: user, dimension: DashboardRollup::TOTAL_DIMENSION)
    assert_equal 1, total_row.source_generation
    assert_equal 2, user.reload.dashboard_rollup_generation
    assert DashboardRollup.dirty?(user.id)
  ensure
    DashboardRollup.define_singleton_method(:insert_all!, original_insert_all) if original_insert_all
  end

  test "keeps rollups dirty when snapshot publication fails" do
    original_cache = Rails.cache
    original_insert_all = DashboardRollup.method(:insert_all!)
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    user = create(:user)
    DashboardRollup.mark_dirty(user.id)
    DashboardRollup.define_singleton_method(:insert_all!) { |*args, **kwargs| raise "simulated rollup publication failure" }

    assert_raises(RuntimeError) { DashboardRollupRefreshService.new(user: user).call }
    assert DashboardRollup.dirty?(user.id)
  ensure
    DashboardRollup.define_singleton_method(:insert_all!, original_insert_all) if original_insert_all
    Rails.cache = original_cache if original_cache
  end

  test "groups coding rhythm in the user's local weekday and hour" do
    user = create(:user, timezone: "America/Los_Angeles")
    create_heartbeat(user, "2026-04-13 01:00:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
    create_heartbeat(user, "2026-04-13 01:01:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")

    DashboardRollupRefreshService.new(user: user).call

    payload = DashboardRollup.find_by!(user: user, dimension: DashboardRollup::CODING_RHYTHM_DIMENSION).payload
    assert_equal({ "7-18" => 60 }, payload["duration_by_slot"])
  end

  test "excludes archived projects from every rollup dimension" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user)
      create_heartbeat(user, "2026-04-14 09:00:00 UTC", project: "active", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-14 09:01:00 UTC", project: "active", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-14 10:00:00 UTC", project: "archived", language: "python", editor: "zed", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-04-14 10:01:00 UTC", project: "archived", language: "python", editor: "zed", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-04-14 11:00:00 UTC", project: nil, language: "go", editor: "vim", operating_system: "linux", category: "coding")
      create(:project_repo_mapping, user: user, project_name: "archived").archive!

      DashboardRollupRefreshService.new(user: user).call

      total_row = DashboardRollup.find_by!(user: user, dimension: DashboardRollup::TOTAL_DIMENSION)
      filter_options = DashboardRollup.find_by!(user: user, dimension: DashboardRollup::FILTER_OPTIONS_DIMENSION).payload
      today_stats = DashboardRollup.find_by!(user: user, dimension: DashboardRollup::TODAY_STATS_DIMENSION).payload

      assert_equal 180, total_row.total_seconds
      assert_equal 3, total_row.source_heartbeats_count
      assert_equal [ "active" ], filter_options["project"]
      assert_equal [ "go", "ruby" ], filter_options["language"]
      assert_equal 180, today_stats["todays_duration_seconds"]
      assert_equal [ "active" ], DashboardRollup.where(user: user, dimension: "project").pluck(:bucket_value)
      assert_equal [ "go", "ruby" ], DashboardRollup.where(user: user, dimension: "language").order(:bucket_value).pluck(:bucket_value)
    end
  end

  private

  def create_heartbeat(user, timestamp, project:, language:, editor:, operating_system:, category:)
    create(:heartbeat,
      user: user,
      time: Time.parse(timestamp).to_f,
      project: project,
      language: language,
      editor: editor,
      operating_system: operating_system,
      category: category,
      source_type: :test_entry
    )
  end
end
