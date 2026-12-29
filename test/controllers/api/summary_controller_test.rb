require "test_helper"

class Api::SummaryControllerTest < ActionDispatch::IntegrationTest
  test "explicit date summaries include the final fractional second of the selected day" do
    user = create(:user, :with_slack, timezone: "UTC", allow_public_stats_lookup: true)

    Time.use_zone("UTC") do
      travel_to Time.utc(2026, 12, 28, 12) do
        create(:heartbeat, user: user, time: Time.utc(2026, 12, 27, 23, 58, 59.5).to_f,
          project: "alpha", language: "ruby", category: "coding", source_type: :test_entry)
        create(:heartbeat, user: user, time: Time.utc(2026, 12, 27, 23, 59, 59.5).to_f,
          project: "alpha", language: "ruby", category: "coding", source_type: :test_entry)
        create(:heartbeat, user: user, time: Time.utc(2026, 12, 28, 0, 0, 0).to_f,
          project: "next-day", language: "python", category: "coding", source_type: :test_entry)

        get "/api/summary", params: { user_id: user.slack_uid, from: "2026-12-27", to: "2026-12-27" }

        assert_response :success
        assert_equal 60, response.parsed_body.fetch("projects").find { |project| project.fetch("key") == "alpha" }.fetch("total")
        assert_not_includes response.parsed_body.fetch("projects").map { |project| project.fetch("key") }, "next-day"
        assert_equal "2026-12-27T23:59:59Z", response.parsed_body.fetch("to")
      end
    end
  end

  test "last 7 and 30 day summary intervals include exactly their named number of calendar days" do
    user = create(:user, :with_slack, timezone: "UTC", allow_public_stats_lookup: true)

    Time.use_zone("UTC") do
      travel_to Time.utc(2026, 12, 27, 12) do
        {
          "last_7_days" => "2026-12-21T00:00:00Z",
          "last_30_days" => "2026-11-28T00:00:00Z"
        }.each do |interval, expected_start|
          get "/api/summary", params: { user_id: user.slack_uid, interval: }

          assert_response :success, interval
          assert_equal expected_start, response.parsed_body.fetch("from"), interval
          assert_equal "2026-12-27T23:59:59Z", response.parsed_body.fetch("to"), interval
        end
      end
    end
  end
end
