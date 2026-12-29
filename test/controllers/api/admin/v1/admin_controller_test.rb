require "test_helper"

class Api::Admin::V1::AdminControllerTest < ActionDispatch::IntegrationTest
  test "user heartbeats returns ja4 fingerprint and name" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    user = create(:user, username: "admin_heartbeats_ja4")
    ja4 = create(:ja4, fingerprint: "t13d1312h2_f57a46bbacb6_ab7e3b40a677", name: "Go net/http")

    create(:heartbeat,
      user: user,
      time: Time.current.to_i,
      project: "test-project",
      entity: "test.rb",
      source_type: :direct_entry,
      ja4: ja4
    )

    get "/api/admin/v1/user/heartbeats", params: { user_id: user.id }, headers: auth_headers(key)

    assert_response :success
    response_ja4 = response.parsed_body.fetch("heartbeats").first.fetch("ja4")
    assert_equal "t13d1312h2_f57a46bbacb6_ab7e3b40a677", response_ja4.fetch("fingerprint")
    assert_equal "Go net/http", response_ja4.fetch("name")
  end

  test "admin heartbeat date filters include the final fractional second" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    user = create(:user, username: "admin_hb_frac", timezone: "UTC")

    Time.use_zone("UTC") do
      create(:heartbeat, user:, time: Time.utc(2026, 12, 27, 23, 58, 59.5).to_f,
        project: "fractional", entity: "first.rb", source_type: :direct_entry)
      last = create(:heartbeat, user:, time: Time.utc(2026, 12, 27, 23, 59, 59.5).to_f,
        project: "fractional", entity: "last.rb", source_type: :direct_entry)

      get "/api/admin/v1/user/heartbeats",
        params: { user_id: user.id, start_date: "2026-12-27", end_date: "2026-12-27" },
        headers: auth_headers(key)

      assert_response :success
      assert_includes response.parsed_body.fetch("heartbeats").map { |heartbeat| heartbeat.fetch("id") }, last.id

      get "/api/admin/v1/user/stats", params: { user_id: user.id, date: "2026-12-27" }, headers: auth_headers(key)
      assert_response :success
      assert_equal 60, response.parsed_body.fetch("total_duration")
    end
  end

  test "date-only admin filters exclude the following midnight and preserve explicit timestamp bounds" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    user = create(:user, timezone: "UTC")

    Time.use_zone("UTC") do
      travel_to Time.utc(2026, 12, 27, 12, 0, 0) do
        create(:heartbeat, user:, time: Time.utc(2026, 12, 27, 23, 59, 30).to_f,
          project: "date-boundary", entity: "before.rb", source_type: :direct_entry,
          user_agent: "date-boundary-agent")
        create(:heartbeat, user:, time: Time.utc(2026, 12, 28, 0, 0, 0).to_f,
          project: "date-boundary", entity: "midnight.rb", source_type: :direct_entry,
          user_agent: "date-boundary-agent")

        get "/api/admin/v1/heartbeats/by_user_agent_segment",
          params: { segment: "date-boundary-agent", start_date: "2026-12-27", end_date: "2026-12-27", count_only: true },
          headers: auth_headers(key)
        assert_response :success
        assert_equal 1, response.parsed_body.fetch("total_count")

        get "/api/admin/v1/heartbeats/by_user_agent_segment",
          params: { segment: "date-boundary-agent", start_date: "2026-12-27", end_date: Time.utc(2026, 12, 28).to_i.to_s, count_only: true },
          headers: auth_headers(key)
        assert_response :success
        assert_equal 2, response.parsed_body.fetch("total_count")

        get "/api/admin/v1/user/stats", params: { user_id: user.id, start_date: "2026-12-27" }, headers: auth_headers(key)
        assert_response :success
        assert_equal 1, response.parsed_body.fetch("total_heartbeats")

        get "/api/admin/v1/user/stats", params: { user_id: user.id, date: "2026-12-27" }, headers: auth_headers(key)
        assert_response :success
        assert_equal 1, response.parsed_body.fetch("total_heartbeats")
      end
    end
  end
  test "admin heartbeat reads include poisoned heartbeats" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    user = create(:user, username: "admin_poisoned_reads", timezone: "UTC")
    start = 3.days.ago.utc.beginning_of_day + 12.hours
    hidden = [ 0, 60, 120 ].map do |offset|
      create(:heartbeat, user:, time: (start + offset).to_f, project: "faked", entity: "a.rb",
        category: "coding", source_type: :direct_entry, machine: "poisoned-machine", user_agent: "wakatime/poison-agent")
    end
    user.apply_poison!(Date.current.to_s)
    assert_empty user.heartbeats.reload

    get "/api/admin/v1/user/heartbeats", params: { user_id: user.id }, headers: auth_headers(key)
    assert_response :success
    assert_equal hidden.map(&:id), response.parsed_body.fetch("heartbeats").map { |hb| hb.fetch("id") }

    get "/api/admin/v1/user/info", params: { user_id: user.id }, headers: auth_headers(key)
    assert_response :success
    assert_equal 3, response.parsed_body.dig("user", "stats", "total_heartbeats")
    assert_equal 120, response.parsed_body.dig("user", "stats", "total_coding_time")

    get "/api/admin/v1/user/stats", params: { user_id: user.id, date: start.to_date.iso8601 }, headers: auth_headers(key)
    assert_response :success
    assert_equal 120, response.parsed_body.fetch("total_duration")

    get "/api/admin/v1/user/projects", params: { user_id: user.id }, headers: auth_headers(key)
    assert_response :success
    assert_equal [ "faked" ], response.parsed_body.fetch("projects").map { |project| project.fetch("name") }

    get "/api/admin/v1/user/get_users_by_machine", params: { machine: "poisoned-machine" }, headers: auth_headers(key)
    assert_response :success
    assert_equal [ user.id ], response.parsed_body.fetch("users").map { |row| row.fetch("user_id") }

    get "/api/admin/v1/heartbeats/by_user_agent_segment", params: { segment: "poison-agent", count_only: true }, headers: auth_headers(key)
    assert_response :success
    assert_equal 3, response.parsed_body.fetch("total_count")

    get "/api/admin/v1/timeline", params: { date: start.to_date.iso8601, user_ids: user.id.to_s }, headers: auth_headers(key)
    assert_response :success
    timeline = response.parsed_body.fetch("users").find { |entry| entry.dig("user", "id") == user.id }
    assert_equal 120, timeline.fetch("total_coded_time")
  end

  test "admin heartbeat listings flag hidden heartbeats" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    user = create(:user, username: "admin_hidden_flag", timezone: "UTC")
    time = 2.days.ago.utc.beginning_of_day + 12.hours
    kept, deleted = %w[kept deleted].each_with_index.map do |project, index|
      create(:heartbeat, user:, time: (time + index * 60).to_f, project:, entity: "#{project}.rb",
        source_type: :direct_entry, user_agent: "wakatime/flag-agent")
    end
    HeartbeatExclusion.create!(user:, kind: :project_deletion, project: "deleted")
    expected = { kept.id => false, deleted.id => true }

    get "/api/admin/v1/user/heartbeats", params: { user_id: user.id }, headers: auth_headers(key)
    assert_equal expected, hidden_by_id(response)

    get "/api/admin/v1/user/stats", params: { user_id: user.id, date: time.to_date.iso8601 }, headers: auth_headers(key)
    assert_equal expected, hidden_by_id(response)

    get "/api/admin/v1/heartbeats/by_user_agent_segment", params: { segment: "flag-agent" }, headers: auth_headers(key)
    assert_equal expected, hidden_by_id(response)
  end

  test "raw SQL admin queries flag hidden heartbeats" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    poisoned = create(:user, username: "raw_flag_poisoned", timezone: "UTC")
    clean = create(:user, username: "raw_flag_clean", timezone: "UTC")
    time = 2.days.ago.utc.beginning_of_day + 12.hours
    [ poisoned, clean ].each do |user|
      create(:heartbeat, user:, time: time.to_f, project: "p", entity: "#{user.username}.rb", lineno: 1,
        source_type: :direct_entry, machine: "shared-machine", ip_address: "203.0.113.9")
    end
    poisoned.apply_poison!(Date.current.to_s)
    # Overlapping rules must not duplicate rows or change the hidden flags.
    2.times { HeartbeatExclusion.create!(user: poisoned, kind: :project_deletion, project: "p") }

    get "/api/admin/v1/users/#{poisoned.id}/visualization/quantized",
      params: { year: time.year, month: time.month }, headers: auth_headers(key)
    assert_response :success
    points = response.parsed_body.fetch("days").flat_map { |day| day.fetch("points") }
    assert_equal [ true ], points.map { |point| point.fetch("hidden") }

    [ "/api/admin/v1/heartbeats/ip_machine_pairs", "/api/admin/v1/alts/candidates" ].each do |path|
      get path, headers: auth_headers(key)
      assert_response :success
      rows = response.parsed_body.values.first.select { |r| r.fetch("user_a_id") == [ poisoned.id, clean.id ].min }
      assert_equal 1, rows.size, path
      row = rows.first
      assert_equal poisoned.id < clean.id, row.fetch("user_a_hidden"), path
      assert_equal poisoned.id > clean.id, row.fetch("user_b_hidden"), path
    end

    get "/api/admin/v1/heartbeats/shared_machines", headers: auth_headers(key)
    assert_response :success
    machine = response.parsed_body.fetch("machines").find { |m| m.fetch("machine") == "shared-machine" }
    assert_equal "{#{[ poisoned.id, clean.id ].sort.join(',')}}", machine.fetch("user_ids")
    assert_equal "{#{poisoned.id}}", machine.fetch("hidden_user_ids")
  end

  test "a quantized pixel with hidden and visible heartbeats returns one point for each" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    user = create(:user, username: "mixed_pixel", timezone: "UTC")
    time = 2.days.ago.utc.beginning_of_day + 12.hours
    %w[kept deleted].each do |project|
      create(:heartbeat, user:, time: time.to_f, project:, entity: "#{project}.rb", lineno: 10, source_type: :direct_entry)
    end
    HeartbeatExclusion.create!(user:, kind: :project_deletion, project: "deleted")

    get "/api/admin/v1/users/#{user.id}/visualization/quantized",
      params: { year: time.year, month: time.month }, headers: auth_headers(key)

    assert_response :success
    points = response.parsed_body.fetch("days").flat_map { |day| day.fetch("points") }
    assert_equal [ false, true ], points.map { |point| point.fetch("hidden") }
  end

  private

  def hidden_by_id(response)
    assert_response :success
    response.parsed_body.fetch("heartbeats").to_h { |hb| [ hb.fetch("id"), hb.fetch("hidden") ] }
  end

  test "user info looks a user up by hca_id and returns it" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    user = create(:user, hca_id: "ident!lookup")

    get "/api/admin/v1/user/info", params: { hca_id: "ident!lookup" }, headers: auth_headers(key)

    assert_response :success
    assert_equal user.id, response.parsed_body.dig("user", "id")
    assert_equal "ident!lookup", response.parsed_body.dig("user", "hca_id")
  end

  test "user info returns not found for an unknown hca_id" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")

    get "/api/admin/v1/user/info", params: { hca_id: "ident!nobody" }, headers: auth_headers(key)

    assert_response :not_found
  end

  test "user info prefers id over hca_id" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    by_id = create(:user)
    create(:user, hca_id: "ident!other")

    get "/api/admin/v1/user/info", params: { id: by_id.id, hca_id: "ident!other" }, headers: auth_headers(key)

    assert_response :success
    assert_equal by_id.id, response.parsed_body.dig("user", "id")
  end

  test "user info falls back to user_id when id is blank" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    user = create(:user)

    get "/api/admin/v1/user/info", params: { id: "", user_id: user.id }, headers: auth_headers(key)

    assert_response :success
    assert_equal user.id, response.parsed_body.dig("user", "id")
  end

  test "user info rejects an array hca_id instead of picking one of the matches" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    create(:user, hca_id: "ident!one")
    create(:user, hca_id: "ident!two")

    get "/api/admin/v1/user/info", params: { hca_id: [ "ident!one", "ident!two" ] }, headers: auth_headers(key)

    assert_response :unprocessable_entity
  end

  test "user info rejects a hash hca_id" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")

    get "/api/admin/v1/user/info", params: { hca_id: { k: "v" } }, headers: auth_headers(key)

    assert_response :unprocessable_entity
  end

  test "user info rejects an array id" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    first = create(:user)
    second = create(:user)

    get "/api/admin/v1/user/info", params: { id: [ first.id, second.id ] }, headers: auth_headers(key)

    assert_response :unprocessable_entity
  end

  test "hca_id lookup is only accepted by user info" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    create(:user, hca_id: "ident!stats")

    get "/api/admin/v1/user/stats", params: { hca_id: "ident!stats" }, headers: auth_headers(key)

    assert_response :unprocessable_entity
  end

  test "user info batch returns hca_id" do
    admin = create(:user, :superadmin)
    key = create(:admin_api_key, user: admin, name: "test")
    user = create(:user, hca_id: "ident!batch")

    get "/api/admin/v1/user/info_batch", params: { ids: user.id.to_s }, headers: auth_headers(key)

    assert_response :success
    assert_equal "ident!batch", response.parsed_body.fetch("users").first.fetch("hca_id")
  end

  def auth_headers(key)
    { "Authorization" => ActionController::HttpAuthentication::Token.encode_credentials(key.token) }
  end
end
