require "application_system_test_case"

class ProjectsTest < ApplicationSystemTestCase
  setup do
    @user = create(:user, :with_email)
    sign_in_as(@user)
  end

  test "project files view excludes terminal-wakatime and AI-session heartbeats" do
    project_name = "file-filter-project"
    start_time = 3.minutes.ago.to_f

    create_project_file_heartbeat(
      project_name, "src/main.rb", start_time,
      user_agent: "wakatime/v2.15.0 (darwin-arm64) go1.26.3 vscode-wakatime/30.2.1"
    )
    create_project_file_heartbeat(
      project_name, "terminal-command", start_time + 60,
      user_agent: "wakatime/v2.15.0 (darwin-arm64) go1.26.3 zsh/5.9 terminal-wakatime/1.1.5"
    )
    create_project_file_heartbeat(
      project_name, "ai-session-file.rb", start_time + 120,
      ai_session: "session-123",
      user_agent: "wakatime/v2.15.0 (darwin-arm64) go1.26.3 vscode-wakatime/30.2.1"
    )
    create_project_file_heartbeat(
      project_name, "src/main.rb", start_time + 180,
      user_agent: "wakatime/v2.15.0 (darwin-arm64) go1.26.3 vscode-wakatime/30.2.1"
    )

    visit my_project_path(project_name: project_name)

    assert_text "src/main.rb"
    assert_no_text "terminal-command"
    assert_no_text "ai-session-file.rb"
    assert_text "1 shown · 1 total"
  end

  test "shows active projects by default and archived projects when toggled" do
    create_project_heartbeats(@user, "active-project", started_at: 2.days.ago.noon)

    archived_mapping = create(:project_repo_mapping, user: @user, project_name: "archived-project")
    archived_mapping.archive!
    create_project_heartbeats(@user, "archived-project", started_at: 2.days.ago.change(hour: 14))
    DashboardRollupRefreshService.new(user: @user).call

    visit my_projects_path

    assert_text "active-project"
    assert_no_text "archived-project"

    click_on "Archived"
    assert_text "archived-project"
    assert_no_text "active-project"

    click_on "Active"
    assert_text "active-project"
    assert_no_text "archived-project"
  end

  test "filters projects by time period" do
    create_project_heartbeats(@user, "recent-project", started_at: 2.days.ago.noon)
    create_project_heartbeats(@user, "older-project", started_at: 20.days.ago.noon)

    last_7_days_path = my_projects_path(interval: "last_7_days")
    visit last_7_days_path
    assert_text "recent-project"
    assert_no_text "older-project"

    last_30_days_path = my_projects_path(interval: "last_30_days")
    visit last_30_days_path
    assert_text "recent-project"
    assert_text "older-project"

    from = 21.days.ago.to_date.iso8601
    to = 19.days.ago.to_date.iso8601

    custom_path = my_projects_path(interval: "custom", from: from, to: to)
    visit custom_path
    assert_text "older-project"
    assert_no_text "recent-project"
  end

  test "opens projects whose names contain reserved URL characters" do
    project_name = "folder/café ?# 100%25"
    create_project_heartbeats(@user, project_name, started_at: 2.days.ago.noon)
    DashboardRollupRefreshService.new(user: @user).call

    visit my_projects_path
    project_link = find(%(a[aria-label="View #{project_name}"]))
    assert_includes project_link[:href], "folder%2Fcaf%C3%A9%20%3F%23%20100%2525"
    project_link.send_keys(:enter)

    assert_selector "h1", text: project_name, exact_text: true
  end

  private

  def create_project_heartbeats(user, project_name, started_at:)
    user.project_repo_mappings.find_or_create_by!(project_name: project_name)

    create(
      :heartbeat,
      user: user,
      project: project_name,
      category: "coding",
      time: started_at.to_i,
      source_type: :test_entry
    )
    create(
      :heartbeat,
      user: user,
      project: project_name,
      category: "coding",
      time: (started_at + 30.minutes).to_i,
      source_type: :test_entry
    )
  end

  def create_project_file_heartbeat(project_name, entity, time, **attributes)
    create(
      :heartbeat,
      {
        user: @user,
        project: project_name,
        entity: entity,
        type: "file",
        category: "coding",
        time: time
      }.merge(attributes)
    )
  end
end
