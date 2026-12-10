require "test_helper"

class SettingsBadgesControllerTest < ActionDispatch::IntegrationTest
  test "projects sharing a repository get distinct badge urls that resolve to each project" do
    user = create(:user, timezone: "UTC", allow_public_stats_lookup: true)
    repository = create(:repository, owner: "ash", name: "Pokemon-Hackpad")
    create(:project_repo_mapping, user: user, project_name: "Pokemon-Hackpad", repository: repository)
    create(:project_repo_mapping, user: user, project_name: "Pokemon Hackpad", repository: repository)
    log_minutes(user, "Pokemon-Hackpad", 1)
    log_minutes(user, "Pokemon Hackpad", 5)
    sign_in_as(user)

    get my_settings_badges_path

    assert_response :success
    projects = inertia.props.dig("badges", "projects")
    paths = projects.to_h { |project| [ project["display_name"], project["repo_path"] ] }
    assert_equal [ "Pokemon Hackpad", "Pokemon-Hackpad" ], paths.keys.sort
    refute_equal paths["Pokemon-Hackpad"], paths["Pokemon Hackpad"]

    base_url = URI(inertia.props.dig("badges", "project_badge_base_url")).path
    get "#{base_url}#{paths["Pokemon-Hackpad"]}"
    assert_includes response.headers["Location"], "-1m-"

    get "#{base_url}#{paths["Pokemon Hackpad"]}"
    assert_includes response.headers["Location"], "-5m-"
  end

  test "a project with its own repository keeps the owner/repo badge path" do
    user = create(:user)
    repository = create(:repository, owner: "hackclub", name: "hackatime")
    create(:project_repo_mapping, user: user, project_name: "hackatime", repository: repository)
    sign_in_as(user)

    get my_settings_badges_path

    assert_equal [ "hackclub/hackatime" ], inertia.props.dig("badges", "projects").map { |project| project["repo_path"] }
  end

  private

  # One heartbeat a minute, so each project gets a distinct total.
  def log_minutes(user, project, minutes)
    base = Time.current.to_i - (minutes * 60) - 60
    (0..minutes).each do |i|
      create(:heartbeat, user: user, project: project, time: base + (i * 60), source_type: :direct_entry, category: "coding")
    end
  end
end
