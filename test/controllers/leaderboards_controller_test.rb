require "test_helper"

class LeaderboardsControllerTest < ActionDispatch::IntegrationTest
  setup do
    Rails.cache.clear
  end

  teardown do
    Rails.cache.clear
    PrivateExtension.load
  end

  test "index renders with correct period_type and scope props" do
    us_user = create_user(username: "us_index_user", country_code: "US")
    create_boards_for_today(period_type: :last_7_days)

    sign_in_as(us_user)
    get leaderboards_path(period_type: "last_7_days", scope: "country")

    assert_response :success
    assert_inertia_component "Leaderboards/Index"
    assert_inertia_props period_type: "last_7_days", scope: "country"
    assert_equal "US", inertia.props.dig("country", "code")
    assert inertia.props.dig("country", "available")
  end

  test "index falls back to global scope when country is missing" do
    viewer = create_user(username: "viewer_no_country")
    create_boards_for_today(period_type: :daily)

    sign_in_as(viewer)
    get leaderboards_path(period_type: "daily", scope: "country")

    assert_response :success
    assert_inertia_component "Leaderboards/Index"
    assert_inertia_props scope: "global"
    assert_not inertia.props.dig("country", "available")
  end

  test "index clamps invalid period_type to daily" do
    user = create_user(username: "bad_period_user2")
    create_boards_for_today(period_type: :daily)

    sign_in_as(user)
    get leaderboards_path(period_type: "bogus")

    assert_response :success
    assert_inertia_props period_type: "daily"
  end

  test "index exposes Telescreen links to admin-level viewers only" do
    create_boards_for_today(period_type: :daily)

    %i[admin superadmin ultraadmin].each do |admin_level|
      sign_in_as(create_user(username: "lb_#{admin_level}", admin_level: admin_level))
      get leaderboards_path
      assert_inertia_props can_view_telescreen: true
    end

    sign_in_as(create_user(username: "leaderboard_viewer", admin_level: :viewer))
    get leaderboards_path
    assert_inertia_props can_view_telescreen: false
  end

  test "deferred entries hide leaderboard shadowbanned users from other viewers" do
    viewer = create_user(username: "lb_visible_viewer")
    visible_user = create_user(username: "lb_visible_user")
    hidden_user = create_user(username: "lb_hidden_user", leaderboard_shadowbanned: true)
    board = create_boards_for_today(period_type: :daily).first
    create(:leaderboard_entry, leaderboard: board, user: visible_user, total_seconds: 300, streak_count: 1)
    create(:leaderboard_entry, leaderboard: board, user: hidden_user, total_seconds: 200, streak_count: 1)

    sign_in_as(viewer)
    get leaderboards_path
    inertia_load_deferred_props :default

    assert_response :success
    entries_payload = inertia.props["entries"]
    assert_equal 1, entries_payload["total"]
    assert_equal [ visible_user.id ], entries_payload["entries"].map { |entry| entry["user_id"] }
    assert_nil entries_payload["entries"].first.dig("user", "shadowbanned")
  end

  test "deferred entries show leaderboard shadowbanned user to themselves" do
    hidden_user = create_user(username: "lb_hidden_self", leaderboard_shadowbanned: true)
    board = create_boards_for_today(period_type: :daily).first
    create(:leaderboard_entry, leaderboard: board, user: hidden_user, total_seconds: 200, streak_count: 1)

    sign_in_as(hidden_user)
    get leaderboards_path
    inertia_load_deferred_props :default

    assert_response :success
    entries_payload = inertia.props["entries"]
    assert_equal 1, entries_payload["total"]
    assert_equal hidden_user.id, entries_payload["entries"].first["user_id"]
    assert_equal true, entries_payload["entries"].first["is_current_user"]
  end

  test "deferred entries hide red users" do
    viewer = create_user(username: "lb_red_viewer")
    visible_user = create_user(username: "lb_not_red_user")
    red_user = create_user(username: "lb_red_user", trust_level: :red)
    board = create_boards_for_today(period_type: :daily).first
    create(:leaderboard_entry, leaderboard: board, user: visible_user, total_seconds: 300, streak_count: 1)
    create(:leaderboard_entry, leaderboard: board, user: red_user, total_seconds: 200, streak_count: 1)

    sign_in_as(viewer)
    get leaderboards_path
    inertia_load_deferred_props :default

    assert_response :success
    entries_payload = inertia.props["entries"]
    assert_equal 1, entries_payload["total"]
    assert_equal [ visible_user.id ], entries_payload["entries"].map { |entry| entry["user_id"] }
  end

  test "convicting a user hides them even after the page cache was warmed" do
    viewer = create_user(username: "lb_cache_viewer")
    convict = create_user(username: "lb_soon_red_user")
    board = create_boards_for_today(period_type: :daily).first
    create(:leaderboard_entry, leaderboard: board, user: convict, total_seconds: 200, streak_count: 1)

    sign_in_as(viewer)
    get leaderboards_path
    inertia_load_deferred_props :default
    assert_equal [ convict.id ], inertia.props.dig("entries", "entries").map { |entry| entry["user_id"] }

    convict.update!(trust_level: :red)

    get leaderboards_path
    inertia_load_deferred_props :default
    assert_equal 0, inertia.props.dig("entries", "total")
    assert_empty inertia.props.dig("entries", "entries")
  end

  test "index flags viewers who lost at least 15 minutes of AI time to the curve" do
    board = create_boards_for_today(period_type: :daily).first
    affected = create_user(username: "lb_discounted_ai")
    barely_affected = create_user(username: "lb_barely_discounted")
    create(:leaderboard_entry, leaderboard: board, user: affected, total_seconds: 300, discounted_ai_seconds: 15.minutes.to_i)
    create(:leaderboard_entry, leaderboard: board, user: barely_affected, total_seconds: 300, discounted_ai_seconds: 15.minutes.to_i - 1)

    sign_in_as(affected)
    get leaderboards_path
    assert_inertia_props lost_ai_time: true

    sign_in_as(barely_affected)
    get leaderboards_path
    assert_inertia_props lost_ai_time: false
  end

  test "a private extension can add a column for the viewers it chooses" do
    allowed = create_user(username: "lb_column_viewer")
    other = create_user(username: "lb_no_column_viewer")
    listed = create_user(username: "lb_column_listed")
    red = create_user(username: "lb_column_red", trust_level: :red)
    board = create_boards_for_today(period_type: :daily).first
    [ listed, red ].each { create(:leaderboard_entry, leaderboard: board, user: it, total_seconds: 300) }
    load_extension(<<~RUBY)
      module HackatimeSecrets
        def self.leaderboard_column?(viewer:) = viewer&.id == #{allowed.id}
        def self.leaderboard_column(leaderboard:, user_ids:) = { board: leaderboard.id, user_ids: }
      end
    RUBY

    sign_in_as(allowed)
    get leaderboards_path
    inertia_load_deferred_props "extra_column"
    assert_equal({ "board" => board.id, "user_ids" => [ listed.id ] }, inertia.props["extra_column"])

    sign_in_as(other)
    get leaderboards_path
    assert_not_includes response.body, "extra_column"
  end

  test "people hidden by a private extension only see themselves" do
    hidden = create_user(username: "lb_ext_hidden")
    visible = create_user(username: "lb_ext_visible")
    board = create_boards_for_today(period_type: :daily).first
    { hidden => 500, visible => 300 }.each { |user, total_seconds| create(:leaderboard_entry, leaderboard: board, user:, total_seconds:) }
    load_extension("module HackatimeSecrets; def self.leaderboard_hidden_user_ids(leaderboard:) = [ #{hidden.id} ]; end")

    { visible => [ visible.id ], hidden => [ hidden.id, visible.id ] }.each do |viewer, expected|
      sign_in_as(viewer)
      get leaderboards_path
      inertia_load_deferred_props :default
      assert_equal expected, inertia.props.dig("entries", "entries").pluck("user_id")
    end

    get "/api/v1/leaderboard/daily"
    assert_equal [ [ visible.id, 1 ] ], response.parsed_body["entries"].map { [ it.dig("user", "id"), it["rank"] ] }
  end

  test "index works when a private extension fails" do
    board = create_boards_for_today(period_type: :daily).first
    user = create_user(username: "lb_broken_extension")
    create(:leaderboard_entry, leaderboard: board, user:, total_seconds: 300)
    load_extension(<<~RUBY)
      module HackatimeSecrets
        def self.leaderboard_column?(viewer:) = true
        def self.leaderboard_column(**) = raise("boom")
      end
    RUBY

    sign_in_as(user)
    get leaderboards_path
    inertia_load_deferred_props

    assert_response :success
    assert_nil inertia.props["extra_column"]
    assert_equal 1, inertia.props.dig("entries", "total")
  end

  private

  def load_extension(source)
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "init.rb"), source)
      PrivateExtension.load(directory)
    end
  end

  def create_user(username:, country_code: nil, leaderboard_shadowbanned: false, admin_level: :default, trust_level: :blue)
    create(:user,
      username:,
      country_code:,
      admin_level:,
      trust_level:,
      leaderboard_shadowbanned: leaderboard_shadowbanned,
      leaderboard_shadowban_reason: leaderboard_shadowbanned ? "test shadowban" : nil
    )
  end

  def create_boards_for_today(period_type:)
    [ Date.current, Time.current.in_time_zone("UTC").to_date ].uniq.map do |date|
      create(:leaderboard,
        start_date: date,
        period_type: period_type,
        timezone_utc_offset: nil,
        finished_generating_at: Time.current
      )
    end
  end
end
