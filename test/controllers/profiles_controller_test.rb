require "test_helper"

class ProfilesControllerTest < ActionDispatch::IntegrationTest
  test "shows inertia profile page for existing user" do
    user = create(:user, username: "profile_user_#{SecureRandom.hex(4)}")

    get profile_path(user.username)

    assert_response :success
    assert_inertia_component "Profiles/Show"
    assert_inertia_props profile_visible: true
    assert_equal user.username, inertia.props.dig("profile", "username")
  end

  test "shared projects get their own link preview card while unshared ones stay hidden" do
    user = create(:user, username: "proj_#{SecureRandom.hex(3)}")
    create(:project_repo_mapping, user: user, project_name: "C++ game", public_shared_at: Time.current)
    create(:project_repo_mapping, user: user, project_name: "secret-thing")

    get profile_project_path(user.username, CGI.escape("C++ game"))

    assert_response :success
    assert_select "meta[property='og:title'][content=?]", "C++ game by @#{user.username} | Hackatime"

    get css_select("meta[property='og:image']").first["content"]

    assert_response :success
    assert_equal "image/png", response.media_type
    assert response.body.start_with?("\x89PNG".b)

    get profile_project_og_image_path(user.username, "secret-thing")

    assert_response :not_found
  end

  test "finds a profile regardless of username case" do
    suffix = SecureRandom.hex(3).upcase
    create(:user, username: "CaseX#{suffix}") # "_" must not act as a wildcard
    user = create(:user, username: "Case_#{suffix}")

    get profile_path("case_#{suffix.downcase}")

    assert_response :success
    assert_equal user.username, inertia.props.dig("profile", "username")
  end

  test "returns inertia not found for unknown profile" do
    get profile_path("missing_#{SecureRandom.hex(4)}")

    assert_response :not_found
    assert_inertia_component "Errors/NotFound"
  end

  test "hides stats for private profiles" do
    user = create(:user,
      username: "priv_#{SecureRandom.hex(3)}",
      allow_public_stats_lookup: false
    )

    get profile_path(user.username)

    assert_response :success
    assert_inertia_component "Profiles/Show"
    assert_inertia_props profile_visible: false
    assert_nil inertia.props["dashboard_stats"]
  end

  test "shows stats to owner even when profile is private" do
    user = create(:user,
      username: "own_#{SecureRandom.hex(3)}",
      allow_public_stats_lookup: false
    )
    sign_in_as(user)

    get profile_path(user.username)

    assert_response :success
    assert_inertia_component "Profiles/Show"
    assert_inertia_props profile_visible: true, is_own_profile: true
  end
end
