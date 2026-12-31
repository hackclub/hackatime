require "application_system_test_case"

class LeaderboardShadowbansTest < ApplicationSystemTestCase
  setup do
    @admin = create(:user, :with_email, :superadmin, display_name_override: "Shadowban Admin")
    @target = create(:user, display_name_override: "Shadowban Target")
    sign_in_as(@admin)
  end

  test "a rejected shadowban keeps the form and a successful one clears it" do
    visit admin_leaderboard_shadowbans_path

    pick_user "Shadowban Admin"
    fill_in "Reason", with: "Banning myself"
    submit_shadowban

    assert_text "Could not leaderboard shadowban that user."
    assert_field "Reason", with: "Banning myself"

    pick_user "Shadowban Target"
    submit_shadowban

    assert_text "Shadowban Target is now hidden from leaderboards."
    assert_field "Reason", with: ""
    assert @target.reload.leaderboard_shadowbanned?
  end

  test "enter does not pick a user from a closed list" do
    visit admin_leaderboard_shadowbans_path

    picker = find_field("User to shadowban")
    picker.fill_in with: "Shadowban Target"
    assert_selector "[role='option']", text: "Shadowban Target"
    picker.send_keys :down
    assert_selector "[role='option'][aria-selected='true']"
    picker.send_keys :escape
    assert_no_selector "[role='option']"
    picker.send_keys :enter

    assert_field "User to shadowban", with: "Shadowban Target"
    assert_no_text "ID: #{@target.id}"
  end

  private

  def pick_user(name)
    fill_in "User to shadowban", with: name
    find("[role='option']", text: name).click
  end

  def submit_shadowban
    click_button "Shadowban from leaderboards"
    click_button "Confirm shadowban"
  end
end
