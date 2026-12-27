require "application_system_test_case"
require_relative "test_helpers"

class EditorsSettingsTest < ApplicationSystemTestCase
  include SettingsSystemTestHelpers

  setup do
    @user = create(:user, :with_email)
    sign_in_as(@user)
  end

  test "editors settings saves blank-when-idle status bar style" do
    visit my_settings_editors_path

    choose_select_option("extension_type", "Simple text blank when idle")
    click_on "Save extension settings"

    assert_text "Settings updated successfully"
    assert_equal "simple_text_blank_when_idle", @user.reload.hackatime_extension_text_type
    assert_equal "", @user.format_extension_text(0)
  end

  test "editors settings updates extension display style" do
    visit my_settings_editors_path

    choose_select_option("extension_type", "Clock emoji")
    click_on "Save extension settings"

    assert_text "Settings updated successfully"
    assert_equal "clock_emoji", @user.reload.hackatime_extension_text_type
  end
end
