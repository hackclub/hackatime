require "test_helper"

class My::ProjectRepoMappingsControllerTest < ActionDispatch::IntegrationTest
  test "nav shows when today's activity has not extended the current streak" do
    travel_to Time.utc(2026, 10, 18, 20) do
      user = create(:user, timezone: "UTC")
      create_streak_day(user, Time.utc(2026, 10, 16, 9))
      create_streak_day(user, Time.utc(2026, 10, 17, 9))

      sign_in_as(user)
      get my_projects_path

      assert_response :success
      nav_user = inertia.props.dig("layout", "nav", "current_user")
      assert_equal 2, nav_user["streak_days"]
      assert_equal false, nav_user["streak_extended_today"]
    end
  end

  test "nav shows the extended streak after today's activity reaches the threshold" do
    travel_to Time.utc(2026, 10, 18, 20) do
      user = create(:user, timezone: "UTC")
      create_streak_day(user, Time.utc(2026, 10, 16, 9))
      create_streak_day(user, Time.utc(2026, 10, 17, 9))
      create_streak_day(user, Time.utc(2026, 10, 18, 9))

      sign_in_as(user)
      get my_projects_path

      assert_response :success
      nav_user = inertia.props.dig("layout", "nav", "current_user")
      assert_equal 3, nav_user["streak_days"]
      assert_equal true, nav_user["streak_extended_today"]
    end
  end
  test "index redirects guests" do
    get my_projects_path

    assert_response :redirect
    assert_redirected_to root_path
  end

  test "index renders project rollups synchronously when available" do
    user = create(:user)
    create(:project_repo_mapping, user: user, project_name: "alpha")
    create_project_heartbeats(user, "alpha")
    DashboardRollupRefreshService.new(user: user).call

    sign_in_as(user)
    get my_projects_path

    assert_response :success
    assert_inertia_component "Projects/Index"

    assert_equal false, inertia.props["show_archived"]
    assert_equal 1, inertia.props["total_projects"]
    assert_empty inertia.deferred_props
    assert_equal [ "alpha" ], inertia.props.dig("projects_data", "projects").map { |project| project["name"] }
  end

  test "index falls back to deferred project data when default rollups are missing" do
    user = create(:user)
    create(:project_repo_mapping, user: user, project_name: "alpha")
    create_project_heartbeats(user, "alpha")

    sign_in_as(user)
    get my_projects_path

    assert_response :success
    assert_inertia_deferred_props :projects_data
  end

  test "index still defers interval-filtered project data" do
    user = create(:user)
    create(:project_repo_mapping, user: user, project_name: "alpha")
    create_project_heartbeats(user, "alpha")

    sign_in_as(user)
    get my_projects_path(interval: "last_7_days")

    assert_response :success
    assert_inertia_deferred_props :projects_data
  end

  test "index supports archived view state" do
    user = create(:user)
    create(:project_repo_mapping, user: user, project_name: "alpha")
    create_project_heartbeats(user, "alpha")
    mapping = create(:project_repo_mapping, user: user, project_name: "beta")
    mapping.archive!
    create_project_heartbeats(user, "beta")
    DashboardRollupRefreshService.new(user: user).call

    sign_in_as(user)
    get my_projects_path(show_archived: true)

    assert_response :success
    assert_inertia_component "Projects/Index"

    assert_equal true, inertia.props["show_archived"]
    assert_equal 1, inertia.props["total_projects"]
    assert_inertia_deferred_props :projects_data
  end

  test "show preserves percent-encoded text in project names" do
    user = create(:user)
    project_name = "folder/café ?# 100%25"
    create_project_heartbeats(user, project_name)

    sign_in_as(user)
    get my_project_path(project_name: project_name)

    assert_response :success
    assert_equal project_name, inertia.props["project_name"]
  end

  test "archive accepts a slash as the project name" do
    user = create(:user)
    mapping = create(:project_repo_mapping, user: user, project_name: "/")

    sign_in_as(user)
    patch archive_my_project_repo_mapping_path(project_name: "/")

    assert_redirected_to my_projects_path
    assert_predicate mapping.reload, :archived?
  end

  test "update returns validation errors to the projects page" do
    user = create(:user, github_uid: "123")
    mapping = create(:project_repo_mapping, user: user, project_name: "alpha")

    sign_in_as(user)
    patch my_project_repo_mapping_path(project_name: mapping.project_name),
          params: { project_repo_mapping: { repo_url: "https://example.com/owner/repo" } },
          headers: { "HTTP_REFERER" => my_projects_url(show_archived: true) }

    assert_redirected_to my_projects_path(show_archived: true)
    assert_includes session[:inertia_errors][:repo_url], "We only support GitHub repositories"
    assert_equal mapping.project_name, session[:inertia_errors][:repo_url_project_name]
    assert_equal "https://example.com/owner/repo", session[:inertia_errors][:repo_url_value]
  end

  private
  def create_streak_day(user, started_at)
    9.times do |index|
      create(
        :heartbeat,
        user: user,
        entity: "src/main.rb",
        type: "file",
        category: "coding",
        editor: "vscode",
        project: "streak-test",
        time: (started_at + index * 2.minutes).to_f,
        source_type: :test_entry
      )
    end
  end

  def create_project_heartbeats(user, project_name)
    now = Time.current.to_i
    create(:heartbeat, user: user, project: project_name, category: "coding", time: now - 1800, source_type: :test_entry)
    create(:heartbeat, user: user, project: project_name, category: "coding", time: now, source_type: :test_entry)
  end
end
