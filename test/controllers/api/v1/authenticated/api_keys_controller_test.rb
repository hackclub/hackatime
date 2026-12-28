require "test_helper"

class Api::V1::Authenticated::ApiKeysControllerTest < ActionDispatch::IntegrationTest
  test "requires the api_keys scope" do
    user = create(:user)
    application = create(:oauth_application, scopes: "profile api_keys")

    get "/api/v1/authenticated/api_keys", headers: bearer_header(create_token(application, user, "profile read"))
    assert_response :forbidden
    assert_includes response.headers["WWW-Authenticate"], 'error="insufficient_scope"'

    get "/api/v1/authenticated/api_keys", headers: bearer_header(create_token(application, user, "api_keys"))
    assert_response :success
    assert_equal user.api_keys.find_by!(oauth_application: application).token, response.parsed_body["token"]
  end

  test "each app gets its own key, and the user's own key stays theirs" do
    user = create(:user, :with_email)
    personal = create(:api_key, user:)
    first_app = create(:oauth_application, scopes: "profile api_keys")
    second_app = create(:oauth_application, scopes: "profile api_keys")
    first_headers = bearer_header(create_token(first_app, user, "api_keys"))

    first_key = fetch_key(first_headers)
    assert_equal first_key, fetch_key(first_headers)
    second_key = fetch_key(bearer_header(create_token(second_app, user, "api_keys")))
    assert_equal 3, [ personal.token, first_key, second_key ].uniq.size

    # An app key works like the user's own key.
    get "/api/v1/my/heartbeats", headers: { "Authorization" => "Bearer #{first_key}" }
    assert_response :success

    # Pages that show the user their own key never show an app's key, even a newer one.
    sign_in_as(user)
    get "/api-key"
    assert_equal personal.token, inertia.props[:api_key]
    get "/my/settings/setup"
    assert_equal personal.token, inertia.props.dig(:config_file, :api_key)
  end

  test "app key use is recorded at most once an hour" do
    user = create(:user)
    personal = create(:api_key, user:)
    application = create(:oauth_application, scopes: "profile api_keys")
    key = ApiKey.find_by!(token: fetch_key(bearer_header(create_token(application, user, "api_keys"))))

    travel_to Time.utc(2027, 2, 1, 12) do
      get "/api/v1/my/heartbeats", headers: { "Authorization" => "Bearer #{key.token}" }
      get "/api/v1/my/heartbeats", headers: { "Authorization" => "Bearer #{personal.token}" }
    end
    assert_equal Time.utc(2027, 2, 1, 12), key.reload.last_used_at
    assert_nil personal.reload.last_used_at

    travel_to Time.utc(2027, 2, 1, 12, 59) do
      get "/api/v1/my/heartbeats", headers: { "Authorization" => "Bearer #{key.token}" }
    end
    assert_equal Time.utc(2027, 2, 1, 12), key.reload.last_used_at

    travel_to Time.utc(2027, 2, 1, 13, 1) do
      get "/api/v1/my/heartbeats", headers: { "Authorization" => "Bearer #{key.token}" }
    end
    assert_equal Time.utc(2027, 2, 1, 13, 1), key.reload.last_used_at
  end

  test "removing the app deletes its key, and staff can revoke every key an app was issued" do
    user = create(:user, :with_email)
    other_user = create(:user)
    personal = create(:api_key, user:)
    application = create(:oauth_application, scopes: "profile api_keys")
    other_app = create(:oauth_application, scopes: "profile api_keys")
    fetch_key(bearer_header(create_token(application, user, "api_keys")))
    other_app_key = fetch_key(bearer_header(create_token(other_app, user, "api_keys")))
    other_users_key = fetch_key(bearer_header(create_token(application, other_user, "api_keys")))

    sign_in_as(user)
    delete "/my/settings/privacy/authorized_applications/#{application.id}"
    assert_equal [ personal.token, other_app_key ].sort, user.api_keys.pluck(:token).sort
    assert ApiKey.exists?(token: other_users_key)

    sign_in_as(create(:user, :superadmin, :with_email))
    post "/admin/oauth_applications/#{application.id}/revoke_api_keys"
    assert_redirected_to "/admin/oauth_applications/#{application.id}"
    assert_not ApiKey.exists?(token: other_users_key)
    assert ApiKey.exists?(token: other_app_key)
  end

  test "apps from before the scope read keys without it until their access ends" do
    user = create(:user)
    application = create(:oauth_application, legacy_api_keys_access_until: Time.utc(2027, 1, 31))
    headers = bearer_header(create_token(application, user, "profile"))

    approved = create(:oauth_application, scopes: "api_keys", legacy_api_keys_access_until: Time.utc(2027, 1, 31))
    read_only = create(:oauth_application, legacy_api_keys_access_until: Time.utc(2027, 1, 31))

    travel_to Time.utc(2027, 1, 30, 23, 59) do
      get "/api/v1/authenticated/api_keys", headers: headers
      assert_response :success

      # An approved old app's api_keys-only token works before the cutoff too.
      get "/api/v1/authenticated/api_keys", headers: bearer_header(create_token(approved, user, "api_keys"))
      assert_response :success

      # Old access never covered tokens without the default scope.
      get "/api/v1/authenticated/api_keys", headers: bearer_header(create_token(read_only, user, "read"))
      assert_response :forbidden
    end

    travel_to Time.utc(2027, 1, 31, 0, 1) do
      get "/api/v1/authenticated/api_keys", headers: headers
      assert_response :forbidden

      # The same token still works for everything else.
      get "/api/v1/authenticated/me", headers: headers
      assert_response :success
    end
  end

  test "an app that revokes its own token stays listed until the user removes it" do
    user = create(:user, :with_email)
    application = create(:oauth_application, scopes: "profile api_keys")
    token = create_token(application, user, "api_keys")
    key = fetch_key(bearer_header(token))
    token.revoke

    sign_in_as(user)
    get "/my/settings/privacy"
    assert_equal [ application.id ], inertia.props[:authorized_applications].map { |app| app[:id] }

    delete "/my/settings/privacy/authorized_applications/#{application.id}"
    assert_not ApiKey.exists?(token: key)
  end

  test "an app only its owner had authorized keeps old access for the owner alone" do
    owner = create(:user)
    application = create(:oauth_application, owner:, legacy_api_keys_access_until: Time.utc(2027, 1, 31),
      legacy_api_keys_owner_only: true)

    travel_to Time.utc(2027, 1, 30) do
      fetch_key(bearer_header(create_token(application, owner, "profile")))

      get "/api/v1/authenticated/api_keys", headers: bearer_header(create_token(application, create(:user), "profile"))
      assert_response :forbidden
    end
  end

  private

  def create_token(application, user, scopes)
    create(:oauth_access_token, application:, resource_owner_id: user.id, scopes:)
  end

  def fetch_key(headers)
    get "/api/v1/authenticated/api_keys", headers: headers
    assert_response :success
    response.parsed_body["token"]
  end

  def bearer_header(access_token)
    { "Authorization" => "Bearer #{access_token.token}" }
  end
end
