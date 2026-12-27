require "application_system_test_case"

class AdminOauthApplicationsTest < ApplicationSystemTestCase
  setup do
    @superadmin = create(:user, :with_email, :superadmin)
    @owner = create(:user, display_name_override: "App Owner")
    @application = create(
      :oauth_application,
      owner: @owner,
      name: "Community Tool",
      redirect_uri: "https://example.com/callback",
      scopes: "profile",
      confidential: true,
      verified: false
    )
    sign_in_as(@superadmin)
  end

  test "superadmin opening another user's oauth application link lands on the admin page and can verify it" do
    visit oauth_application_path(@application)

    assert_current_path admin_oauth_application_path(@application), ignore_query: true
    assert_text "Community Tool"
    assert_text "Unverified"
    assert_text "App Owner"
    assert_no_link "View as Owner"

    click_button "Verify Application"

    assert_current_path admin_oauth_application_path(@application), ignore_query: true
    assert_text "Verified"
    assert_button "Remove Verification"
    assert @application.reload.verified?

    click_button "Remove Verification"

    assert_text "Unverified"
    assert_button "Verify Application"
    assert_not @application.reload.verified?
  end

  test "superadmin opening their own oauth application link stays on the owner page and can verify it" do
    own_app = create(
      :oauth_application,
      owner: @superadmin,
      name: "My Own Tool",
      redirect_uri: "https://example.com/own",
      scopes: "profile",
      confidential: true,
      verified: false
    )

    visit oauth_application_path(own_app)

    assert_current_path oauth_application_path(own_app), ignore_query: true
    assert_text "My Own Tool"
    assert_text "Unverified"

    click_button "Verify application"

    assert_current_path oauth_application_path(own_app), ignore_query: true
    assert_text "Verified"
    assert own_app.reload.verified?

    visit admin_oauth_application_path(own_app)
    assert_link "View as Owner"
  end
end
