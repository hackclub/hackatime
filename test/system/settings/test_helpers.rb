module SettingsSystemTestHelpers
  private

  def assert_settings_page(path:, marker_text:, card_count: 1)
    visit path

    assert_current_path path, ignore_query: true
    assert_selector "[data-settings-shell]"
    assert_selector "[data-settings-content]"
    assert_selector "h1", text: "Settings for #{@user.display_name}", exact_text: true
    assert_text marker_text
    assert_selector "[data-settings-card]", minimum: card_count
  end

  def choose_select_option(select_id, option_text)
    trigger = find("##{select_id}")
    trigger.click
    trigger.click unless has_selector?("[role='option']", text: option_text, exact_text: true, wait: 2)
    find("[role='option']", text: option_text, exact_text: true).click
  end
end
