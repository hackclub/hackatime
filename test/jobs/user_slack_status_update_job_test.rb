require "test_helper"
require "webmock/minitest"

class UserSlackStatusUpdateJobTest < ActiveSupport::TestCase
  GET_URL = "https://slack.com/api/users.profile.get"
  SET_URL = "https://slack.com/api/users.profile.set"

  setup { travel_to Time.utc(2026, 6, 10, 12) }

  test "sets the status of people coding now and leaves everyone else alone" do
    coding = slack_user("coding")
    code(coding, project: "my-app", ago: [ 3.minutes, 2.minutes, 1.minute ])
    stopped = slack_user("stopped")
    code(stopped, project: "my-app", ago: [ 62.minutes, 61.minutes, 60.minutes ])
    opted_out = slack_user("opted-out", uses_slack_status: false)
    code(opted_out, project: "my-app", ago: [ 2.minutes, 1.minute ])
    disconnected = slack_user(nil)
    code(disconnected, project: "my-app", ago: [ 2.minutes, 1.minute ])
    stub_current_status("")
    set = stub_set_status

    UserSlackStatusUpdateJob.perform_now

    assert_requested set, times: 1
    assert_requested(:post, SET_URL, headers: { "Authorization" => "Bearer coding" }) do |request|
      status_text(request) == "2m spent on my-app today"
    end
  end

  test "replaces its own status for any project name but keeps a custom one" do
    user = slack_user("token")
    code(user, project: "my cool-app", ago: [ 2.minutes, 1.minute ])
    set = stub_set_status

    stub_current_status("In a meeting")
    UserSlackStatusUpdateJob.perform_now
    assert_not_requested set

    stub_current_status("5m spent on my cool-app today")
    UserSlackStatusUpdateJob.perform_now
    assert_requested set, times: 1
  end

  test "does not overwrite the status when Slack fails to return the current one" do
    user = slack_user("token")
    code(user, project: "my-app", ago: [ 2.minutes, 1.minute ])
    stub_request(:get, GET_URL).to_return(status: 429, body: { ok: false, error: "ratelimited" }.to_json)
    set = stub_set_status

    UserSlackStatusUpdateJob.perform_now

    assert_not_requested set
  end

  test "names the last real project instead of a placeholder" do
    user = slack_user("token")
    code(user, project: "my-app", ago: [ 4.minutes, 3.minutes ])
    code(user, project: "<<LAST_PROJECT>>", ago: [ 1.minute ])
    stub_current_status("")
    stub_set_status

    UserSlackStatusUpdateJob.perform_now

    assert_requested(:post, SET_URL) { |request| status_text(request) == "1m spent on my-app today" }
  end

  test "lets the status expire once someone only browses" do
    user = slack_user("token")
    code(user, project: "my-app", ago: [ 62.minutes, 61.minutes, 60.minutes ])
    code(user, project: "<<LAST_PROJECT>>", ago: [ 2.minutes, 1.minute ], editor: "Chrome")
    stub_current_status("")
    set = stub_set_status

    UserSlackStatusUpdateJob.perform_now

    assert_not_requested set
  end

  test "ignores heartbeats from a clock that runs ahead" do
    idle = slack_user("idle")
    code(idle, project: "my-app", ago: [ 62.minutes, 61.minutes ])
    code(idle, project: "from-the-future", ago: [ -3.hours, -181.minutes ])
    coding = slack_user("coding")
    code(coding, project: "my-app", ago: [ 2.minutes, 1.minute ])
    code(coding, project: "from-the-future", ago: [ -3.hours, -181.minutes ])
    stub_current_status("")
    set = stub_set_status

    UserSlackStatusUpdateJob.perform_now

    assert_requested set, times: 1
    assert_requested(:post, SET_URL, headers: { "Authorization" => "Bearer coding" }) do |request|
      status_text(request) == "1m spent on my-app today"
    end
  end

  private

  def slack_user(token, uses_slack_status: true)
    create(:user, :with_slack, slack_access_token: token, uses_slack_status:)
  end

  def code(user, project:, ago:, **attributes)
    ago.each do |duration|
      create(:heartbeat, user:, project:, time: duration.ago.to_f, source_type: :direct_entry, **attributes)
    end
  end

  def stub_current_status(text)
    stub_request(:get, GET_URL).to_return(body: { ok: true, profile: { status_text: text } }.to_json)
  end

  def stub_set_status = stub_request(:post, SET_URL).to_return(body: { ok: true }.to_json)

  def status_text(request) = Rack::Utils.parse_nested_query(request.body).dig("profile", "status_text")
end
