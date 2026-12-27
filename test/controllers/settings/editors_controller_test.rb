require "test_helper"

class Settings::EditorsControllerTest < ActionDispatch::IntegrationTest
  test "offers blank-when-idle as an extension display style" do
    user = create(:user, :with_email)
    sign_in_as(user)

    get my_settings_editors_path

    assert_response :success
    assert_inertia_component "Users/Settings/Editors"
    extension_types = inertia.props.dig("options", "extension_text_types").map { |option| option["value"] }
    assert_includes extension_types, "simple_text_blank_when_idle"
  end

  test "saves blank-when-idle as the extension display style" do
    user = create(:user, :with_email)
    sign_in_as(user)

    patch my_settings_editors_update_path,
      params: { user: { hackatime_extension_text_type: "simple_text_blank_when_idle" } }

    assert_redirected_to my_settings_editors_path
    assert_equal "simple_text_blank_when_idle", user.reload.hackatime_extension_text_type
    assert_equal "", user.format_extension_text(0)
  end
end
