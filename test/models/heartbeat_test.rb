require "test_helper"

class HeartbeatTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    Rails.cache.clear
    clear_enqueued_jobs
    @original_queue_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
  end

  teardown do
    Rails.cache.clear
    clear_enqueued_jobs
    ActiveJob::Base.queue_adapter = @original_queue_adapter
  end

  test "interleaved project streams can exceed the user's overall sequential duration" do
    user = create(:user)
    base = Time.utc(2026, 12, 28, 9).to_f
    [ [ "alpha", 0 ], [ "beta", 30 ], [ "alpha", 60 ], [ "beta", 90 ] ].each do |project, offset|
      create(:heartbeat, user:, time: base + offset, project:, category: "coding",
        entity: "src/main.rb", type: "file", source_type: :test_entry)
    end

    scope = user.heartbeats
    grouped_projects = scope.group(:project).duration_seconds
    breakdown = scope.project_time_breakdown(%w[alpha beta])

    assert_equal 90, scope.duration_seconds
    assert_equal({ "alpha" => 60, "beta" => 60 }, grouped_projects)
    assert_equal 60.0, breakdown.fetch("alpha").fetch(:total)
    assert_equal 60.0, breakdown.fetch("beta").fetch(:total)
    assert_equal 120, grouped_projects.values.sum
    assert_operator grouped_projects.values.sum, :>, scope.duration_seconds
  end

  test "project_time_breakdown gives each gap to the beat that opens it" do
    user = create(:user)
    t0 = Time.utc(2026, 3, 2, 12).to_f
    beat = ->(offset, category, project: "app", type: "file", entity: "main.rb") {
      create(:heartbeat, user:, time: t0 + offset, category:, project:, type:, entity:)
    }
    beat.(0, "coding")
    beat.(30, "ai coding")       # 0 -> 30 is human: the coding beat opens it
    beat.(90, "AI_Coding")       # 30 -> 90 is AI
    beat.(400, "coding")         # 310s break: 120s re-entry for the coding beat
    beat.(500, "ai coding")      # 400 -> 500 is human
    beat.(1000, "timelapsing", type: "timelapse", entity: "Build (day 2) (clip-1)") # 500s break: 120s re-entry for clip-1
    beat.(1060, " Timelapsing", type: "timelapse", entity: "Build (day 2) ( clip-1 )\n") # 1000 -> 1060 is clip-1
    beat.(1100, "ai coding")     # 1060 -> 1100 is clip-1
    beat.(1220, "coding")        # exactly 120s stays in the session and is AI
    beat.(10, "ai coding", project: "other")

    breakdown = user.heartbeats.project_time_breakdown(%w[app other])

    assert_equal({ total: 650.0, ai: 180.0, clips: { "clip-1" => 220.0 } }, breakdown["app"])
    assert_nil breakdown["other"]
    assert_equal user.heartbeats.where(project: "app").duration_seconds, breakdown["app"][:total]
  end

  test "last 7 and 30 day filters include exactly their named number of calendar days" do
    Time.use_zone("UTC") do
      travel_to Time.utc(2026, 12, 27, 12) do
        { last_7_days: 6, last_30_days: 29 }.each do |interval, days_before|
          range = TimeRangeFilterable::RANGES.fetch(interval)[:calculate].call

          assert_equal (Time.current - days_before.days).beginning_of_day, range.begin, interval
          assert range.exclude_end?, interval
          assert_equal Time.current.to_date, (range.end - 1.second).to_date, interval
          assert_equal Time.current.tomorrow.beginning_of_day.to_f, range.end.to_f, interval
        end
      end
    end
  end

  test "today scope includes the final fractional second and excludes the next midnight" do
    Time.use_zone("UTC") do
      travel_to Time.utc(2026, 12, 27, 12) do
        user = create(:user, timezone: "UTC")
        last_fractional_second = create(:heartbeat, user:, time: Time.utc(2026, 12, 27, 23, 59, 59.5).to_f)
        next_day = create(:heartbeat, user:, time: Time.utc(2026, 12, 28, 0, 0, 0).to_f)
        next_month = create(:heartbeat, user:, time: Time.utc(2027, 1, 1, 0, 0, 0).to_f)

        today = Heartbeat.today

        assert_includes today, last_fractional_second
        assert_not_includes today, next_day
      end
    end
  end

  test "today scope uses the user's local calendar day across daylight saving time" do
    Time.use_zone("America/New_York") do
      travel_to Time.zone.parse("2026-03-08 12:00:00") do
        user = create(:user, timezone: "America/New_York")
        last_fractional_second = create(:heartbeat, user:, time: Time.zone.parse("2026-03-08 23:59:59.5").to_f)
        next_day = create(:heartbeat, user:, time: Time.zone.parse("2026-03-09 00:00:00").to_f)

        today = Heartbeat.today

        assert_includes today, last_fractional_second
        assert_not_includes today, next_day
      end
    end
  end
  test "named calendar scopes include the final fractional second but exclude the next midnight" do
    Time.use_zone("UTC") do
      travel_to Time.utc(2026, 12, 27, 12) do
        user = create(:user, timezone: "UTC")
        yesterday_last = create(:heartbeat, user:, time: Time.utc(2026, 12, 26, 23, 59, 59.5).to_f)
        today_last = create(:heartbeat, user:, time: Time.utc(2026, 12, 27, 23, 59, 59.5).to_f)
        next_day = create(:heartbeat, user:, time: Time.utc(2026, 12, 28, 0, 0, 0).to_f)
        next_month = create(:heartbeat, user:, time: Time.utc(2027, 1, 1, 0, 0, 0).to_f)

        assert_includes Heartbeat.yesterday, yesterday_last
        assert_not_includes Heartbeat.yesterday, today_last
        assert_includes Heartbeat.last_7_days, today_last
        assert_not_includes Heartbeat.last_7_days, next_day
        assert_includes Heartbeat.this_week, today_last
        assert_not_includes Heartbeat.this_week, next_day
        assert_includes Heartbeat.this_month, today_last
        assert_not_includes Heartbeat.this_month, next_month
        assert_includes Heartbeat.last_30_days, today_last
        assert_not_includes Heartbeat.last_30_days, next_day
        assert_includes Heartbeat.this_year, today_last
        assert_not_includes Heartbeat.this_year, next_month
        assert_includes Heartbeat.last_12_months, today_last
        assert_not_includes Heartbeat.last_12_months, next_day
      end
    end
  end
  test "event ranges include the final fractional second but exclude the next midnight" do
    Time.use_zone("UTC") do
      user = create(:user, timezone: "UTC")
      last_fractional_second = create(:heartbeat, user:, time: Time.utc(2026, 12, 27, 23, 59, 59.5).to_f)
      next_day = create(:heartbeat, user:, time: Time.utc(2026, 12, 28, 0, 0, 0).to_f)
      range = TimeRangeFilterable.event_range("2026-12-27", "2026-12-27", timezone: "UTC")

      assert range.exclude_end?
      assert_includes Heartbeat.where(time: range), last_fractional_second
      assert_not_includes Heartbeat.where(time: range), next_day
    end
  end
  test "humanize_range displays the final included day for exclusive calendar ranges" do
    Time.use_zone("UTC") do
      range = Time.zone.parse("2026-12-01").beginning_of_day...Time.zone.parse("2026-12-28").beginning_of_day

      assert_equal "December 01, 2026 - December 27, 2026", Heartbeat.humanize_range(range)
    end
  end
  test "custom date filters retain fractional timestamps at the end of the selected day" do
    Time.use_zone("UTC") do
      user = create(:user)
      last_fractional_second = create(:heartbeat, user: user, time: Time.utc(2026, 12, 27, 23, 59, 59.5).to_f)
      next_day = create(:heartbeat, user: user, time: Time.utc(2026, 12, 28, 0, 0, 0).to_f)

      filtered = user.heartbeats.filter_by_time_range(:custom, "2026-12-27", "2026-12-27")

      assert_includes filtered, last_fractional_second
      assert_not_includes filtered, next_day
    end
  end

  test "custom date filters use local calendar boundaries across daylight saving time" do
    Time.use_zone("America/New_York") do
      user = create(:user, timezone: "America/New_York")
      last_fractional_second = create(:heartbeat, user: user,
        time: Time.zone.parse("2026-03-08 23:59:59.5").to_f)
      next_day = create(:heartbeat, user: user,
        time: Time.zone.parse("2026-03-09 00:00:00").to_f)

      filtered = user.heartbeats.filter_by_time_range(:custom, "2026-03-08", "2026-03-08")

      assert_includes filtered, last_fractional_second
      assert_not_includes filtered, next_day
    end
  end

  test "home_folder_project_root finds projects named after a home folder" do
    found = {
      [ "C:/Users/kevin/Desktop/Code/game/main.py", "kevin", 3 ] => "C:/Users/kevin",
      [ "C:\\Users\\kevin\\Desktop\\main.py", "Kevin", 3 ] => "C:/Users/kevin",
      [ "C:/Users/kevin/Desktop/main.py", "Users", 2 ] => "C:/Users",
      [ "/Users/kevin/code/app.rb", "kevin", 3 ] => "/Users/kevin",
      [ "/home/kevin/code/app.rb", "kevin", 3 ] => "/home/kevin",
      [ "/mnt/c/Users/kevin/code/app.rb", "kevin", 5 ] => "/mnt/c/Users/kevin",
      [ "/root/code/app.rb", "root", 2 ] => "/root"
    }
    found.each do |(entity, project, project_root_count), folder|
      assert_equal folder, Heartbeat.home_folder_project_root(entity:, project:, project_root_count:), entity
    end

    ignored = [
      [ "/home/kevin/code/app/app.rb", "app", 5 ],
      [ "C:/Code/game/main.py", "game", 3 ],
      [ "/home/kevin/code/app.rb", "dotfiles", 3 ],
      [ "/home/kevin/.zshrc", "kevin", 3 ],
      [ "C:/Users/kevin/AppData/Local/Temp/x.py", "kevin", 3 ],
      [ "/Users/kevin/Library/Application Support/x.json", "kevin", 3 ],
      [ "/home/kevin", "kevin", 3 ],
      [ "C:/Users/kevin/script.py", "kevin", 3 ],
      [ "C:/Users/kevin/Desktop/", "kevin", 3 ],
      [ "/home/kevin/code/app.rb", "kevin", nil ],
      [ "/home/kevin/code/app.rb", "", 3 ]
    ]
    ignored.each do |entity, project, project_root_count|
      assert_nil Heartbeat.home_folder_project_root(entity:, project:, project_root_count:), entity
    end
  end

  test "soft delete hides record from default scope and restore brings it back" do
    user = create(:user)
    heartbeat = create(:heartbeat, user: user,
      entity: "src/main.rb",
      type: "file",
      category: "coding",
      time: Time.current.to_f,
      project: "heartbeat-test",
      source_type: :test_entry
    )

    assert_includes Heartbeat.all, heartbeat

    heartbeat.soft_delete

    assert_not_includes Heartbeat.all, heartbeat
    assert_includes Heartbeat.with_deleted, heartbeat

    heartbeat.restore

    assert_includes Heartbeat.all, heartbeat
  end

  test "daily streaks only drop browser time when asked" do
    user = create(:user, username: "hb_streak_cache")
    create_heartbeat_sequence(user: user, started_at: 1.day.ago.beginning_of_day + 9.hours, editor: "firefox")

    assert_equal 1, Heartbeat.daily_streaks_for_users([ user.id ])[user.id]
    assert_equal 0, Heartbeat.daily_streaks_for_users([ user.id ], exclude_browser_time: true)[user.id]
  end

  test "daily streaks preserve each user's day boundaries" do
    travel_to Time.utc(2026, 10, 18, 2) do
      utc_user = create(:user, timezone: "UTC")
      new_york_user = create(:user, timezone: "America/New_York")
      users = [ utc_user, new_york_user ]

      users.each do |user|
        # This session qualifies on 16 October in New York, but splits into
        # two sessions shorter than 15 minutes across midnight in UTC.
        create_heartbeat_sequence(user: user, started_at: Time.utc(2026, 10, 16, 23, 50), editor: "vscode")
        create_heartbeat_sequence(user: user, started_at: Time.utc(2026, 10, 17, 12), editor: "vscode")
      end

      assert_equal({ utc_user.id => 1, new_york_user.id => 2 },
        Heartbeat.daily_streaks_for_users(users.map(&:id)))
    end
  end

  test "daily streaks count today once it reaches 15 minutes and stop at the first short day" do
    travel_to Time.utc(2026, 10, 18, 20) do
      waiting = create(:user, timezone: "UTC")
      done = create(:user, timezone: "UTC")

      [ waiting, done ].each do |user|
        create_heartbeat_sequence(user: user, started_at: Time.utc(2026, 10, 14, 9), editor: "vscode")
        create_heartbeat_sequence(user: user, started_at: Time.utc(2026, 10, 15, 9), editor: "vscode", count: 8)
        create_heartbeat_sequence(user: user, started_at: Time.utc(2026, 10, 16, 9), editor: "vscode")
        create_heartbeat_sequence(user: user, started_at: Time.utc(2026, 10, 17, 9), editor: "vscode")
      end
      # Eight heartbeats two minutes apart are 14 minutes; nine are 16.
      create_heartbeat_sequence(user: waiting, started_at: Time.utc(2026, 10, 18, 9), editor: "vscode", count: 8)
      create_heartbeat_sequence(user: done, started_at: Time.utc(2026, 10, 18, 9), editor: "vscode")

      assert_equal({ waiting.id => 2, done.id => 3 }, Heartbeat.daily_streaks_for_users([ waiting.id, done.id ]))
    end
  end

  test "daily streaks round a day's activity to the nearest second" do
    travel_to Time.utc(2026, 10, 18, 20) do
      user = create(:user, timezone: "UTC")
      # 14 minutes from eight heartbeats, then 59.6 seconds more.
      create_heartbeat_sequence(user: user, started_at: Time.utc(2026, 10, 17, 9), editor: "vscode", count: 8)
      create(:heartbeat, user: user, entity: "src/vscode.rb", type: "file", category: "coding", editor: "vscode",
        time: (Time.utc(2026, 10, 17, 9, 14) + 59.6.seconds).to_f, project: "heartbeat-test", source_type: :test_entry)

      assert_equal 1, user.streak_days
    end
  end

  test "daily streaks count every day back to the first short one" do
    travel_to Time.utc(2026, 10, 18, 20) do
      user = create(:user, timezone: "UTC")
      40.times { |days_ago| create_heartbeat_sequence(user: user, started_at: Time.utc(2026, 10, 18, 9) - days_ago.days, editor: "vscode") }

      assert_equal 40, user.streak_days
    end
  end

  test "attributed_durations_by sums to total duration when every heartbeat has the field" do
    user = create(:user)
    base = Time.current.to_i.to_f
    languages = %w[ruby ruby python python javascript]
    languages.each_with_index do |lang, i|
      create(:heartbeat, user: user,
        entity: "src/#{lang}.rb",
        type: "file",
        category: "coding",
        editor: "vscode",
        language: lang,
        time: base + (i * 60),
        project: "attribution-full",
        source_type: :test_entry
      )
    end

    scope = user.heartbeats.where(project: "attribution-full")
    buckets = Heartbeat.attributed_durations_by(scope, :language)
    total = scope.duration_seconds

    assert_equal 240, total
    assert_equal({ "ruby" => 60, "python" => 120, "javascript" => 60 }, buckets)
    assert_equal total, buckets.values.sum
    assert_not_includes buckets.keys, "Unknown"
    assert_not_includes buckets.keys, nil
    assert_not_includes buckets.keys, ""
  end

  test "identical timestamps preserve distinct heartbeats without adding duplicate duration" do
    user = create(:user)
    base = Time.utc(2026, 12, 27, 12).to_f
    rows = [
      [ "ruby", 0.0, 100 ],
      [ "python", 0.0, 200 ],
      [ "ruby", 0.5, 300 ],
      [ "python", 1.0, 400 ]
    ]
    rows.each do |language, offset, output_tokens|
      create(:heartbeat, user:, time: base + offset, language:, ai_output_tokens: output_tokens,
        category: "ai coding", project: "same-time-events", source_type: :test_entry)
    end

    scope = user.heartbeats.where(project: "same-time-events")
    buckets = Heartbeat.attributed_durations_by(scope, :language)
    project_breakdown = user.heartbeats.project_time_breakdown([ "same-time-events" ])
    project_total = scope.group(:project).duration_seconds.fetch("same-time-events")

    assert_equal 4, scope.count
    assert_equal [ 100, 200, 300, 400 ], scope.order(:time, :id).pluck(:ai_output_tokens)
    assert_equal 1, scope.duration_seconds
    assert_equal 1.0, project_breakdown.fetch("same-time-events").fetch(:total)
    assert_equal scope.duration_seconds, project_total
    assert_equal scope.duration_seconds, buckets.values.sum
    assert_equal({ "python" => 1, "ruby" => 0 }, buckets)
  end

  test "attributed_durations_by rounds fractional buckets without exceeding the rounded total" do
    user = create(:user)
    base = Time.utc(2026, 12, 27, 12).to_f
    [ [ "ruby", 0.0 ], [ "python", 0.6 ], [ "ruby", 1.2 ] ].each do |language, offset|
      create(:heartbeat, user: user,
        entity: "src/file.rb", type: "file", category: "coding", editor: "vscode",
        language: language, time: base + offset, project: "fractional-attribution", source_type: :test_entry
      )
    end

    scope = user.heartbeats.where(project: "fractional-attribution")
    buckets = Heartbeat.attributed_durations_by(scope, :language)

    assert_equal scope.duration_seconds, buckets.values.sum
  end

  test "attributed_durations_by excludes NULL/blank field values without inventing an Unknown bucket" do
    user = create(:user)
    base = Time.current.to_i.to_f
    rows = [
      { language: "ruby",   offset: 0   },
      { language: "ruby",   offset: 60  },
      { language: nil,      offset: 120 }, # NULL — excluded from buckets
      { language: "",       offset: 180 }, # blank — excluded from buckets
      { language: "python", offset: 240 }
    ]
    rows.each do |r|
      create(:heartbeat, user: user,
        entity: "src/file.rb",
        type: "file",
        category: "coding",
        editor: "vscode",
        language: r[:language],
        time: base + r[:offset],
        project: "attribution-nulls",
        source_type: :test_entry
      )
    end

    scope = user.heartbeats.where(project: "attribution-nulls")
    buckets = Heartbeat.attributed_durations_by(scope, :language)
    total = scope.duration_seconds

    assert_equal 240, total
    assert_equal({ "ruby" => 60, "python" => 60 }, buckets)
    assert_equal total - 120, buckets.values.sum
    assert_not_includes buckets.keys, "Unknown"
    assert_not_includes buckets.keys, nil
    assert_not_includes buckets.keys, ""
  end

  test "distinct_values lists a relation's distinct non-null values like DISTINCT" do
    user = create(:user)
    other = create(:user)
    base = Time.current.to_i.to_f
    [ [ user, "Ruby", "a" ], [ user, "ruby", "a" ], [ user, nil, "b" ], [ user, "", "b" ], [ user, "Go", "b" ],
      [ user, "Rust", "c" ], [ other, "Elixir", "a" ] ].each_with_index do |(owner, language, project), index|
      create(:heartbeat, user: owner, language:, project:, entity: "f#{index}.rb", time: base + index, source_type: :test_entry)
    end
    user.heartbeats.find_by!(language: "Rust").soft_delete
    scope = user.heartbeats.where(project: %w[a b c])

    assert_equal scope.distinct.pluck(:language).compact.sort, scope.distinct_values(:language).sort
    assert_equal [ "", "Go" ], user.heartbeats.where(project: "b").distinct_values(:language).sort
  end

  test "creating a heartbeat schedules a dashboard rollup refresh" do
    user = create(:user)

    assert_enqueued_with(job: DashboardRollupRefreshJob, args: [ user.id ]) do
      user.heartbeats.create!(
        entity: "src/main.rb",
        type: "file",
        category: "coding",
        editor: "vscode",
        time: Time.current.to_f,
        project: "heartbeat-test",
        source_type: :test_entry
      )
    end
  end

  private

  def create_heartbeat_sequence(user:, started_at:, editor:, count: 9)
    count.times do |offset|
      create(:heartbeat, user: user,
        entity: "src/#{editor}.rb",
        type: "file",
        category: "coding",
        editor: editor,
        time: (started_at + (offset * 2).minutes).to_f,
        project: "heartbeat-test",
        source_type: :test_entry
      )
    end
  end
end
