require "application_system_test_case"

class ProfilesTest < ApplicationSystemTestCase
  test "public profile renders for signed-out visitors" do
    user = create(
      :user,
      username: "prof_#{SecureRandom.hex(4)}",
      allow_public_stats_lookup: true
    )

    visit profile_path(user.username)

    assert_text "@#{user.username}"
  end
end
