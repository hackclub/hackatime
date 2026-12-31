require "test_helper"

class StaticPagesControllerTest < ActionDispatch::IntegrationTest
  test "sign in page has its own title and absolute link preview card" do
    get signin_path

    assert_response :success
    assert_select "title", "Sign in | Hackatime"
    assert_select "meta[property='og:title'][content=?]", "Sign in | Hackatime"
    assert_select "meta[property='og:image'][content=?]", og_image_url(page: "signin")
    assert_select "meta[name='twitter:image'][content=?]", og_image_url(page: "signin")
  end

  test "signed out homepage leaves the development sign-in link for the sign in page" do
    email = "dev-link-#{SecureRandom.hex(4)}@example.com"
    create(:user, :with_email, email: email)
    post email_auth_path, params: { email: email }
    magic_link = session[:dev_magic_link]
    assert magic_link

    get root_path(sign_in_email: true)

    # Only the sign in page shows the link, so the homepage must not use it up.
    assert_inertia_component "Home/SignedOut"
    assert_not inertia.props.key?("dev_magic_link")
    assert_equal magic_link, session[:dev_magic_link]
  end

  test "signed in homepage includes dashboard stats immediately when rollups exist" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user)
      sign_in_as(user)

      create_heartbeat(user, "2026-04-07 09:00:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-07 09:01:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-13 10:00:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-13 10:01:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")

      DashboardRollupRefreshService.new(user: user).call

      get root_path

      assert_response :success
      assert_inertia_component "Home/SignedIn"
      assert_empty inertia.deferred_props

      dashboard_stats = inertia.props["dashboard_stats"]

      assert_equal 240, dashboard_stats.dig("filterable_dashboard_data", "total_time")
      assert_equal "2026-04-14", dashboard_stats.dig("activity_graph", "end_date")
      assert_equal false, dashboard_stats.dig("today_stats", "show_logged_time_sentence")
    end
  end

  test "signed in homepage dashboard stats preserves grouped durations and weekly project stats" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user)
      sign_in_as(user)

      create_heartbeat(user, "2026-04-07 09:00:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-07 09:01:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-13 10:00:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-13 10:01:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-13 10:03:00 UTC", project: "beta", language: "javascript", editor: "zed", operating_system: "linux", category: "coding")
      create_heartbeat(user, "2026-04-13 10:05:00 UTC", project: "beta", language: "javascript", editor: "zed", operating_system: "linux", category: "browsing")

      get root_path

      assert_response :success
      assert_inertia_component "Home/SignedIn"
      assert_inertia_deferred_props :dashboard_stats
      inertia_reload_only :dashboard_stats

      assert_response :success

      dashboard_stats = inertia.props["dashboard_stats"]
      stats = dashboard_stats["filterable_dashboard_data"]
      today_stats = dashboard_stats["today_stats"]
      activity_graph = dashboard_stats["activity_graph"]
      coding_rhythm = stats["coding_rhythm"]

      assert_equal 480, stats["total_time"]
      assert_equal 6, stats["total_heartbeats"]
      assert_equal "alpha", stats["top_project"]
      assert_equal({ "coding" => 360 }, stats["coding_category_stats"])

      assert_equal(
        {
          "alpha" => 240,
          "beta" => 120
        },
        stats["project_durations"]
      )

      assert_equal(
        {
          "2026-04-13" => {
            "alpha" => 60,
            "beta" => 120
          },
          "2026-04-06" => {
            "alpha" => 60
          }
        },
        stats["weekly_project_stats"].slice("2026-04-13", "2026-04-06")
      )

      assert_equal false, today_stats["show_logged_time_sentence"]
      assert_equal [], today_stats["todays_languages"]
      assert_equal [], today_stats["todays_editors"]

      assert_equal "2025-04-14", activity_graph["start_date"]
      assert_equal "2026-04-14", activity_graph["end_date"]
      assert_equal 300, activity_graph["duration_by_date"]["2026-04-13"]
      assert_equal "(GMT+00:00) UTC", coding_rhythm["timezone_label"]
      assert_equal 420, coding_rhythm["duration_by_slot"]["1-10"]
    end
  end

  test "signed in homepage returns the selected period's daily coding average" do
    travel_to Time.utc(2026, 4, 14, 12, 0, 0) do
      user = create(:user)
      sign_in_as(user)
      create_heartbeat(user, "2026-04-13 09:00:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")
      create_heartbeat(user, "2026-04-13 09:01:00 UTC", project: "alpha", language: "ruby", editor: "vscode", operating_system: "macos", category: "coding")

      get root_path(interval: "yesterday")
      inertia_reload_only :dashboard_stats

      average = inertia.props.dig("dashboard_stats", "filterable_dashboard_data", "coding_time_average")
      assert_equal(
        { "average_seconds" => 60.0, "total_seconds" => 60, "day_count" => 1, "period_label" => "Yesterday" },
        average
      )
    end
  end

  private

  def create_heartbeat(user, timestamp, project:, language:, editor:, operating_system:, category:)
    create(:heartbeat,
      user: user,
      time: Time.parse(timestamp).to_f,
      project: project,
      language: language,
      editor: editor,
      operating_system: operating_system,
      category: category,
      source_type: :test_entry
    )
  end
end
