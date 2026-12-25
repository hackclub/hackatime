require "test_helper"

class Api::V1::Authenticated::ProjectsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = create(:user)
    @token = create_oauth_access_token(@user, scopes: "read")

    create_heartbeat("old_project", 20.days.ago)
    create_heartbeat("new_project", 20.days.ago)
    create_heartbeat("new_project", 2.days.ago)
  end

  test "lists every project without a discovery window" do
    assert_equal %w[new_project old_project], project_names
  end

  test "since and until limit which projects are listed, not their totals" do
    projects = fetch_projects(since: 7.days.ago.iso8601, until: 1.day.ago.iso8601)

    assert_equal [ "new_project" ], projects.pluck("name")
    all_time = fetch_projects.find { |project| project["name"] == "new_project" }
    assert_equal all_time, projects.first
  end

  test "start and end do not move the discovery window" do
    projects = fetch_projects(since: 7.days.ago.iso8601, end: 10.days.ago.iso8601)
    assert_equal [ "new_project" ], projects.pluck("name")
    assert_equal fetch_projects(end: 10.days.ago.iso8601).find { |project| project["name"] == "new_project" }, projects.first

    assert_equal [ "new_project" ], project_names(until: 10.days.ago.iso8601, start: 7.days.ago.iso8601)
  end

  test "until_date is accepted as an alias for until" do
    assert_equal %w[new_project old_project], project_names(until_date: 10.days.ago.iso8601)
    assert_equal [], project_names(until_date: 30.days.ago.iso8601)
  end

  test "returns nothing when no project was active in the window" do
    assert_equal [], project_names(since: 1.hour.ago.iso8601)
  end

  test "discovery window combines with the projects filter" do
    since = 7.days.ago.iso8601

    assert_equal [ "new_project" ], project_names(since: since, projects: "old_project,new_project")
    assert_equal [], project_names(since: since, projects: "old_project")
  end

  test "archived projects stay hidden inside the window unless requested" do
    @user.project_repo_mappings.create!(project_name: "new_project").archive!
    since = 7.days.ago.iso8601

    assert_equal [], project_names(since: since)
    assert_equal [ "new_project" ], project_names(since: since, include_archived: "true")
  end

  private

  def fetch_projects(params = {})
    get "/api/v1/authenticated/projects", params: params, headers: { "Authorization" => "Bearer #{@token.token}" }
    assert_response :success
    response.parsed_body.fetch("projects")
  end

  def project_names(params = {})
    fetch_projects(params).pluck("name").sort
  end

  def create_oauth_access_token(user, scopes:)
    application = create(:oauth_application, owner: user, scopes: scopes)
    create(:oauth_access_token, application: application, resource_owner_id: user.id, scopes: scopes)
  end

  def create_heartbeat(project, time)
    create(:heartbeat, user: @user, project: project, time: time.to_f)
  end
end
