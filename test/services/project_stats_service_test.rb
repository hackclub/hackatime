require "test_helper"

class ProjectStatsServiceTest < ActiveSupport::TestCase
  test "os and editor stats sum raw values that share a display name" do
    user = create(:user)
    base_time = 1.day.ago.to_f
    [
      [ "Windows", "vscode" ], [ "Windows", "vscode" ],
      [ "Windows/10", "VSCode" ], [ "(windows", "VSCode" ], [ "Windows/10", "VSCode" ]
    ].each_with_index do |(os, editor), i|
      create(:heartbeat, user:, time: base_time + i * 60, operating_system: os, editor:, project: "alpha")
    end

    stats = ProjectStatsService.new(user.heartbeats).call(only: %i[total_time os_stats editor_stats])

    assert_equal 240, stats[:total_time]
    assert_equal({ "Windows" => 240 }, stats[:os_stats])
    assert_equal({ "VSCode" => 240 }, stats[:editor_stats])
  end
end
