require "test_helper"

class ProjectStatsServiceTest < ActiveSupport::TestCase
  test "file stats exclude terminal-wakatime and AI-session heartbeats without reattributing their time" do
    user = create(:user)
    project = "example-project"
    start_time = Time.current.to_f

    create_file_heartbeat(user, project, "src/main.rb", start_time,
      user_agent: "wakatime/v2.15.0 (darwin-arm64) go1.26.3 vscode-wakatime/30.2.1")
    create_file_heartbeat(user, project, "terminal-command", start_time + 60,
      user_agent: "wakatime/v2.15.0 (darwin-arm64) go1.26.3 zsh/5.9 terminal-wakatime/1.1.5")
    create_file_heartbeat(user, project, "ai-session-file.rb", start_time + 120,
      ai_session: "session-123",
      user_agent: "wakatime/v2.15.0 (darwin-arm64) go1.26.3 vscode-wakatime/30.2.1")
    create_file_heartbeat(user, project, "src/main.rb", start_time + 180,
      user_agent: "wakatime/v2.15.0 (darwin-arm64) go1.26.3 vscode-wakatime/30.2.1")

    stats = ProjectStatsService.new(user.heartbeats.where(project:)).call(
      only: %i[total_time file_count file_stats]
    )

    assert_equal 180, stats[:total_time]
    assert_equal 1, stats[:file_count]
    assert_equal [ [ "src/main.rb", 60 ] ], stats[:file_stats]
  end

  test "file stats retain heartbeats without a user agent" do
    user = create(:user)
    project = "example-project"
    start_time = Time.current.to_f

    create_file_heartbeat(user, project, "src/main.rb", start_time, user_agent: nil)
    create_file_heartbeat(user, project, "src/main.rb", start_time + 60, user_agent: nil)

    stats = ProjectStatsService.new(user.heartbeats.where(project:)).call(
      only: %i[file_count file_stats]
    )

    assert_equal 1, stats[:file_count]
    assert_equal [ [ "src/main.rb", 60 ] ], stats[:file_stats]
  end

  private

  def create_file_heartbeat(user, project, entity, time, **attributes)
    create(
      :heartbeat,
      {
        user:,
        project:,
        entity:,
        type: "file",
        category: "coding",
        time:
      }.merge(attributes)
    )
  end
end
