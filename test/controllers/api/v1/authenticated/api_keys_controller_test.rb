require "test_helper"

class Api::V1::Authenticated::ApiKeysControllerTest < ActionDispatch::IntegrationTest
  test "requires the api_keys scope" do
    user = create(:user)
    api_key = create(:api_key, user:)
    application = create(:oauth_application, scopes: "profile api_keys")

    get "/api/v1/authenticated/api_keys", headers: bearer_header(create_token(application, user, "profile read"))
    assert_response :forbidden
    assert_includes response.headers["WWW-Authenticate"], 'error="insufficient_scope"'

    get "/api/v1/authenticated/api_keys", headers: bearer_header(create_token(application, user, "api_keys"))
    assert_response :success
    assert_equal api_key.token, response.parsed_body["token"]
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

  private

  def create_token(application, user, scopes)
    create(:oauth_access_token, application:, resource_owner_id: user.id, scopes:)
  end

  def bearer_header(access_token)
    { "Authorization" => "Bearer #{access_token.token}" }
  end
end
