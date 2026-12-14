require "test_helper"

class Api::ProjectTimeTest < ActionDispatch::IntegrationTest
  setup do
    @user = create(:user)
    t0 = Time.utc(2026, 3, 2, 12).to_f
    [ [ 0, "coding" ], [ 60, "ai coding" ], [ 120, "coding" ] ].each do |offset, category|
      create(:heartbeat, user: @user, project: "app", time: t0 + offset, category:)
    end
    # Outside the window: must not count
    create(:heartbeat, user: @user, project: "app", time: Time.utc(2026, 3, 4, 0, 0, 30).to_f, category: "ai coding")
    create(:heartbeat, user: @user, project: "app", time: Time.utc(2026, 3, 4, 0, 1, 0).to_f, category: "ai coding")
    @params = { projects: "app,missing", start_date: "2026-03-01", end_date: "2026-03-03" }
  end

  test "an admin key with only project_time:read reads a user's project time" do
    key = create(:admin_api_key, user: create(:user, :admin), name: "ysws", scopes: [ "project_time:read" ])

    get "/api/admin/v1/user/project_time", params: @params.merge(user_id: @user.id), headers: admin_headers(key)

    assert_response :success
    body = response.parsed_body
    assert_equal [ "2026-03-01T00:00:00Z", "2026-03-04T00:00:00Z", false ], body.values_at("start_time", "end_time", "banned")
    assert_equal [ 120, 60, 0 ], body.values_at("total_seconds", "ai_seconds", "lapse_seconds")
    assert_equal [ { "name" => "app", "total_seconds" => 120, "ai_seconds" => 60, "lapse_seconds" => 0, "lapse_clips" => [] },
                   { "name" => "missing", "total_seconds" => 0, "ai_seconds" => 0, "lapse_seconds" => 0, "lapse_clips" => [] } ],
                 body["projects"]
  end

  test "admin keys without project_time:read are refused, even with users:read and heartbeats:read" do
    key = create(:admin_api_key, user: create(:user, :admin), name: "hb", scopes: [ "users:read", "heartbeats:read" ])

    get "/api/admin/v1/user/project_time", params: @params.merge(user_id: @user.id), headers: admin_headers(key)

    assert_response :forbidden
  end

  test "an epoch end_date is exclusive" do
    end_ts = Time.utc(2026, 3, 2, 12, 2).to_i # the third beat's time

    get "/api/v1/authenticated/project_time", params: @params.merge(end_date: end_ts.to_s), headers: bearer(@user, "read")

    assert_response :success
    assert_equal [ 60, 0 ], response.parsed_body.values_at("total_seconds", "ai_seconds")
  end

  test "an OAuth token with read returns only its owner's time" do
    other = create(:user)
    create(:heartbeat, user: other, project: "app", time: Time.utc(2026, 3, 2, 12, 0, 30).to_f, category: "coding")

    get "/api/v1/authenticated/project_time", params: @params.merge(user_id: other.id), headers: bearer(@user, "read")

    assert_response :success
    assert_equal @user.id, response.parsed_body["user_id"]
    assert_equal 120, response.parsed_body["total_seconds"]

    get "/api/v1/authenticated/project_time", params: @params, headers: bearer(@user, "profile")
    assert_response :forbidden
  end

  test "lapse clip seconds add up to lapse_seconds when clips have fractional seconds" do
    t0 = Time.utc(2026, 3, 3, 12).to_f
    [ [ 0, "clip-a" ], [ 0.6, "clip-b" ] ].each do |offset, clip|
      create(:heartbeat, user: @user, project: "clips", time: t0 + offset, category: "timelapsing", type: "timelapse", entity: "Clip (#{clip})")
    end
    create(:heartbeat, user: @user, project: "clips", time: t0 + 1.2, category: "coding")

    get "/api/v1/authenticated/project_time", params: @params.merge(projects: "clips"), headers: bearer(@user, "read")

    assert_response :success
    project = response.parsed_body["projects"].first
    assert_equal 1, project["lapse_seconds"]
    assert_equal project["lapse_seconds"], project["lapse_clips"].sum { it["seconds"] }
  end

  test "rejects missing projects, loose dates and oversized ranges" do
    headers = bearer(@user, "read")

    [ "2026-03-01T18:00:00+05:00", "2026", "March 1" ].each do |start_date|
      get "/api/v1/authenticated/project_time", params: @params.merge(start_date:), headers: headers
      assert_response :bad_request, start_date
    end

    get "/api/v1/authenticated/project_time", params: @params.except(:projects), headers: headers
    assert_response :bad_request

    get "/api/v1/authenticated/project_time", params: @params.merge(start_date: "2024-01-01"), headers: headers
    assert_response :bad_request

    get "/api/v1/authenticated/project_time", params: @params.merge(end_date: "2026-02-01"), headers: headers
    assert_response :bad_request
  end

  private

  def admin_headers(key)
    { "Authorization" => ActionController::HttpAuthentication::Token.encode_credentials(key.token) }
  end

  def bearer(user, scopes)
    application = create(:oauth_application, owner: user, name: "Thesis", redirect_uri: "https://example.com/callback",
                         scopes: "profile read", confidential: true)
    token = create(:oauth_access_token, application:, resource_owner_id: user.id, scopes:)
    { "Authorization" => "Bearer #{token.token}" }
  end
end
