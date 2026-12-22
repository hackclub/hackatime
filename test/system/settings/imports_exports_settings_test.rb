require "application_system_test_case"
require_relative "test_helpers"

class ImportsExportsSettingsTest < ApplicationSystemTestCase
  include SettingsSystemTestHelpers

  setup do
    @user = create(:user, :with_email)
    sign_in_as(@user)
  end

  test "imports & exports page renders key sections" do
    assert_settings_page(
      path: my_settings_imports_exports_path,
      marker_text: "Imports",
      card_count: 2
    )

    assert_text "Download Data"
    assert_button "Export all heartbeats"
    assert_button "Export date range"
  end

  test "imports & exports page restricts exports for red trust users" do
    @user.update!(trust_level: :red)

    visit my_settings_imports_exports_path

    assert_text "Data export is currently restricted for this account."
    assert_no_button "Export all heartbeats"
    assert_no_button "Export date range"
  end

  test "imports card is visible" do
    visit my_settings_imports_exports_path

    assert_text "Imports"
    assert_text "WakaTime"
    assert_text "Hackatime v1"
    assert_link "Connect WakaTime and import", href: wakatime_authorize_my_heartbeat_imports_path
    assert_no_field "remote_import_api_key"

    choose "Hackatime v1"
    assert_button "Start remote import", disabled: true
    fill_in "remote_import_api_key", with: "legacy-api-key"
    assert_button "Start remote import", disabled: false
  end

  test "imports & exports page shows remote import cooldown notice" do
    create(
      :heartbeat_import_run,
      user: @user,
      source_kind: :wakatime_dump,
      state: :waiting_for_dump,
      encrypted_api_key: "secret",
      remote_requested_at: 2.minutes.ago, # 2 min ago means cooldown has ~6 min left
      message: "Waiting..."
    )

    visit my_settings_imports_exports_path

    assert_text "Available again in"
  end

  test "import status updates without overlapping polls when the server is slow" do
    run = create(
      :heartbeat_import_run,
      user: @user,
      source_kind: :wakatime_dump,
      state: :waiting_for_dump,
      encrypted_api_key: "secret",
      remote_requested_at: 2.minutes.ago
    )

    visit my_settings_imports_exports_path
    assert_button "Export all heartbeats"
    assert_text "Waiting for heartbeats"

    lock = Mutex.new
    in_flight = 0
    max_in_flight = 0
    requests = 0
    serialize = HeartbeatImportRunner.method(:serialize)
    slow_serialize = lambda do |import_run|
      lock.synchronize do
        requests += 1
        in_flight += 1
        max_in_flight = [ max_in_flight, in_flight ].max
      end
      sleep 4 # longer than the polling interval, so fixed-interval polls would overlap
      serialize.call(import_run)
    ensure
      lock.synchronize { in_flight -= 1 }
    end

    begin
      HeartbeatImportRunner.define_singleton_method(:serialize, slow_serialize)
      sleep 12
      run.update!(state: :completed, imported_count: 10, skipped_count: 1, finished_at: Time.current)
      assert_text "10 imported, 1 skipped", wait: 20
    ensure
      HeartbeatImportRunner.define_singleton_method(:serialize, serialize)
    end

    assert_operator requests, :>=, 2
    assert_equal 1, max_in_flight
  end
end
