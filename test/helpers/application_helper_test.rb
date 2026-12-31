require "test_helper"

class ApplicationHelperTest < ActionView::TestCase
  test "display_editor_name shows IDLE in capitals" do
    assert_equal "IDLE", display_editor_name("idle")
  end

  test "display_editor_name shows Capy" do
    assert_equal "Capy", display_editor_name("capy")
  end

  test "display_os_name merges versioned and abbreviated operating systems" do
    assert_equal [ "Windows" ], %w[windows Windows win win32 Windows/10 (Windows].map { display_os_name(it) }.uniq
    assert_equal [ "macOS" ], %w[darwin macOS/10.15.7 Mac].map { display_os_name(it) }.uniq
    assert_equal "ChromeOS", display_os_name("cros")
    assert_equal "Linux", display_os_name("linux")
  end
end
