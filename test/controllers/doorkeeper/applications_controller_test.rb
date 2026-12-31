require "test_helper"
require "json"

class Doorkeeper::ApplicationsControllerTest < ActionDispatch::IntegrationTest
  test "index redirects guests to signin" do
    get oauth_applications_path

    assert_response :redirect
    assert_redirected_to signin_path(continue: oauth_applications_path)
  end

  test "index renders only current user's applications in inertia payload" do
    user = create(:user)
    other_user = create(:user)
    user_application = create_application_for(user, name: "Owner App")
    create_application_for(other_user, name: "Other App")

    sign_in_as(user)
    get oauth_applications_path

    assert_response :success
    assert_inertia_component "OAuthApplications/Index"
    assert_equal [ user_application.id ], inertia.props["applications"].map { |application| application["id"] }
    assert_equal [ "Owner App" ], inertia.props["applications"].map { |application| application["name"] }
  end

  test "show returns 404 for applications owned by another user" do
    user = create(:user)
    other_user = create(:user)
    other_user_application = create_application_for(other_user, name: "Private App")

    sign_in_as(user)
    get oauth_application_path(other_user_application)

    assert_response :not_found
  end

  test "show returns 404 for another user's application when signed in as admin or viewer" do
    other_user = create(:user)
    other_user_application = create_application_for(other_user, name: "Private App")

    %i[admin viewer].each do |role|
      sign_in_as(create(:user, role))
      get oauth_application_path(other_user_application)

      assert_response :not_found
    end
  end

  test "show redirects superadmin and ultraadmin to admin page for another user's application" do
    owner = create(:user)
    application = create_application_for(owner, name: "Member App")

    %i[superadmin ultraadmin].each do |role|
      sign_in_as(create(:user, role))
      get oauth_application_path(application)

      assert_redirected_to admin_oauth_application_path(application)
    end
  end

  test "show redirects superadmin to admin page for an ownerless application" do
    application = create(:oauth_application, **valid_application_params(name: "Orphan App"), owner: nil)

    sign_in_as(create(:user, :superadmin))
    get oauth_application_path(application)

    assert_redirected_to admin_oauth_application_path(application)
  end

  test "edit redirects superadmin to admin edit page for another user's application" do
    owner = create(:user)
    application = create_application_for(owner, name: "Member App")

    sign_in_as(create(:user, :superadmin))
    get edit_oauth_application_path(application)

    assert_redirected_to edit_admin_oauth_application_path(application)
  end

  test "show returns 404 for superadmin when application does not exist" do
    sign_in_as(create(:user, :superadmin))
    get oauth_application_path(999_999)

    assert_response :not_found
  end

  test "show renders owner page for superadmin viewing their own application" do
    superadmin = create(:user, :superadmin)
    application = create_application_for(superadmin, name: "Own App")

    sign_in_as(superadmin)
    get oauth_application_path(application)

    assert_response :success
    assert_inertia_component "OAuthApplications/Show"
    assert_equal true, inertia.props.dig("application", "can_toggle_verified")
  end

  test "superadmin cannot mutate or fetch json for another user's application through doorkeeper owner routes" do
    owner = create(:user)
    application = create_application_for(owner, name: "Member App")

    sign_in_as(create(:user, :superadmin))

    get oauth_application_path(application, format: :json)
    assert_response :not_found

    patch oauth_application_path(application), params: {
      doorkeeper_application: valid_application_form_params(name: "Renamed")
    }
    assert_response :not_found
    assert_equal "Member App", application.reload.name

    assert_no_difference -> { OauthApplication.count } do
      delete oauth_application_path(application)
    end
    assert_response :not_found

    previous_secret = application.secret
    post rotate_secret_oauth_application_path(application)
    assert_response :not_found
    assert_equal previous_secret, application.reload.secret
  end

  test "show renders inertia payload with application details" do
    user = create(:user)
    application = create_application_for(user, name: "Show App")

    sign_in_as(user)
    get oauth_application_path(application)

    assert_response :success
    assert_inertia_component "OAuthApplications/Show"
    assert_equal application.id, inertia.props.dig("application", "id")
    assert_equal application.name, inertia.props.dig("application", "name")
  end

  test "show does not include client secret in inertia payload by default" do
    user = create(:user)
    application = create_application_for(user, name: "Hidden Secret App")

    sign_in_as(user)
    get oauth_application_path(application)

    assert_response :success
    assert_nil inertia.props.dig("secret", "value")
    assert_equal false, inertia.props.dig("secret", "just_rotated")
  end

  test "create persists owned application and redirects to show" do
    user = create(:user)

    sign_in_as(user)
    assert_difference -> { OauthApplication.count }, 1 do
      post oauth_applications_path, params: {
        doorkeeper_application: valid_application_form_params(name: "Created App")
      }
    end

    created_application = OauthApplication.order(:created_at).last
    assert_equal user, created_application.owner
    assert_redirected_to oauth_application_url(created_application)
    assert flash[:application_secret].present?
  end

  test "show includes client secret once after creation" do
    user = create(:user)

    sign_in_as(user)
    post oauth_applications_path, params: {
      doorkeeper_application: valid_application_form_params(name: "Created App")
    }

    follow_redirect!

    assert_response :success
    assert_predicate inertia.props.dig("secret", "value"), :present?
    assert_equal true, inertia.props.dig("secret", "just_rotated")
  end

  test "create can persist HCA login redirect preference" do
    user = create(:user)

    sign_in_as(user)
    post oauth_applications_path, params: {
      doorkeeper_application: valid_application_form_params(name: "HCA Login App").merge(redirect_to_hca_login: "1")
    }

    created_application = OauthApplication.order(:created_at).last
    assert created_application.redirect_to_hca_login?
  end

  test "create invalid re-renders inertia new with validation errors" do
    user = create(:user)

    sign_in_as(user)
    post oauth_applications_path, params: {
      doorkeeper_application: valid_application_form_params(name: "")
    }

    assert_response :unprocessable_entity
    assert_inertia_component "OAuthApplications/New"
    assert_not_empty inertia.props.dig("errors", "full_messages")
  end

  test "create invalid json returns errors" do
    user = create(:user)

    sign_in_as(user)
    post oauth_applications_path(format: :json), params: {
      doorkeeper_application: valid_application_form_params(name: "")
    }

    assert_response :unprocessable_entity
    body = JSON.parse(response.body)
    assert_not_empty body["errors"]
  end

  test "update persists changes and redirects to show" do
    user = create(:user)
    application = create_application_for(user, name: "Before")

    sign_in_as(user)
    patch oauth_application_path(application), params: {
      doorkeeper_application: valid_application_form_params(name: "After")
    }

    assert_redirected_to oauth_application_url(application)
    assert_equal "After", application.reload.name
  end

  test "update can persist HCA login redirect preference" do
    user = create(:user)
    application = create_application_for(user, name: "Before")

    sign_in_as(user)
    patch oauth_application_path(application), params: {
      doorkeeper_application: valid_application_form_params(name: application.name).merge(redirect_to_hca_login: "1")
    }

    assert_redirected_to oauth_application_url(application)
    assert application.reload.redirect_to_hca_login?
  end

  test "update invalid re-renders inertia edit with validation errors" do
    user = create(:user)
    application = create_application_for(user, name: "Valid Name")

    sign_in_as(user)
    patch oauth_application_path(application), params: {
      doorkeeper_application: valid_application_form_params(name: "")
    }

    assert_response :unprocessable_entity
    assert_inertia_component "OAuthApplications/Edit"
    assert_not_empty inertia.props.dig("errors", "name")
  end

  test "destroy removes application and redirects to index" do
    user = create(:user)
    application = create_application_for(user, name: "Delete Me")

    sign_in_as(user)
    assert_difference -> { OauthApplication.count }, -1 do
      delete oauth_application_path(application)
    end

    assert_redirected_to oauth_applications_url
  end

  test "rotate_secret updates secret and redirects to show" do
    user = create(:user)
    application = create_application_for(user, name: "Rotate Me")
    previous_secret = application.secret

    sign_in_as(user)
    post rotate_secret_oauth_application_path(application)

    assert_redirected_to oauth_application_url(application)
    assert_not_equal previous_secret, application.reload.secret
    assert flash[:application_secret].present?
    assert flash[:notice].present?
  end

  test "show includes client secret once after rotation" do
    user = create(:user)
    application = create_application_for(user, name: "Rotate Me")

    sign_in_as(user)
    post rotate_secret_oauth_application_path(application)
    follow_redirect!

    assert_response :success
    assert_predicate inertia.props.dig("secret", "value"), :present?
    assert_equal true, inertia.props.dig("secret", "just_rotated")
  end

  test "show json returns application data for owner" do
    user = create(:user)
    application = create_application_for(user, name: "JSON App")

    sign_in_as(user)
    get oauth_application_path(application, format: :json)

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal application.id, body["id"]
    assert_equal application.uid, body["uid"]
    assert_equal application.name, body["name"]
  end

  test "new form omits admin scope for non-admin users" do
    sign_in_as(create(:user))
    get new_oauth_application_path
    vals = scope_option_values
    assert_includes vals, "profile"
    assert_includes vals, "read"
    assert_not_includes vals, "admin"
  end

  test "new form includes admin scope for admin users" do
    sign_in_as(create(:user, :admin))
    get new_oauth_application_path
    assert_includes scope_option_values, "admin"
  end

  test "non-admin cannot create application with staff scopes" do
    sign_in_as(create(:user))
    get new_oauth_application_path
    assert_not_includes scope_option_values, "api_keys"

    post oauth_applications_path, params: {
      doorkeeper_application: valid_application_form_params(name: "Sneaky").merge(scopes: %w[profile admin api_keys])
    }
    app = OauthApplication.order(:created_at).last
    assert_equal "Sneaky", app.name
    assert_equal %w[profile], app.scopes.to_a

    # Several scopes in one entry are filtered too.
    post oauth_applications_path, params: {
      doorkeeper_application: valid_application_form_params(name: "Sneakier").merge(scopes: [ "profile api_keys", "admin read" ])
    }
    assert_equal %w[profile read], OauthApplication.order(:created_at).last.scopes.to_a
  end

  test "owner keeps an approved api_keys scope when editing without adding admin" do
    user = create(:user)
    application = create(:oauth_application, owner: user, scopes: "profile api_keys")

    sign_in_as(user)
    patch oauth_application_path(application), params: {
      doorkeeper_application: valid_application_form_params(name: "Renamed").merge(scopes: [ "read admin" ])
    }

    assert_equal %w[read api_keys], application.reload.scopes.to_a
  end

  test "admin can create confidential application with admin scope" do
    sign_in_as(create(:user, :admin))
    post oauth_applications_path, params: {
      doorkeeper_application: valid_application_form_params(name: "Fraud Tool").merge(scopes: %w[profile admin])
    }
    assert_includes OauthApplication.order(:created_at).last.scopes.to_a, "admin"
  end

  test "admin scope requires confidential application" do
    sign_in_as(create(:user, :admin))
    assert_no_difference -> { OauthApplication.count } do
      post oauth_applications_path, params: {
        doorkeeper_application: valid_application_form_params(name: "Public Admin").merge(
          scopes: %w[profile admin], confidential: "0"
        )
      }
    end
    assert_response :unprocessable_entity
  end

  private

  def valid_application_params(name:)
    {
      name: name,
      redirect_uri: "https://example.com/callback",
      scopes: configured_scopes,
      confidential: "1"
    }
  end

  def valid_application_form_params(name:)
    valid_application_params(name: name).merge(scopes: configured_scopes.split)
  end

  def create_application_for(user, name:)
    create(:oauth_application, **valid_application_params(name: name), owner: user)
  end

  def configured_scopes
    Doorkeeper.configuration.default_scopes.to_a.join(" ")
  end

  def scope_option_values
    inertia.props["scope_options"].map { |scope| scope["value"] }
  end
end
