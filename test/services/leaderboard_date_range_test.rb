require "test_helper"

class LeaderboardDateRangeTest < ActiveSupport::TestCase
  test "last 7 days includes the final representable timestamp and excludes next midnight" do
    Time.use_zone("UTC") do
      date = Date.new(2026, 12, 27)
      midnight = (date + 1.day).beginning_of_day
      last_timestamp = midnight.to_f.prev_float
      last_heartbeat = create(:heartbeat, time: last_timestamp)
      next_day_heartbeat = create(:heartbeat, time: midnight.to_f)

      range = LeaderboardDateRange.calculate(date, :last_7_days)

      assert range.exclude_end?
      assert_equal midnight.to_f, range.end.to_f
      assert_includes Heartbeat.where(time: range), last_heartbeat
      assert_not_includes Heartbeat.where(time: range), next_day_heartbeat
    end
  end
end
