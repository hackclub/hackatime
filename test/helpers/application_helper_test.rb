require "test_helper"

class ApplicationHelperTest < ActionView::TestCase
  test "display_editor_name shows IDLE in capitals" do
    assert_equal "IDLE", display_editor_name("idle")
  end

  test "human_interval_name uses the selected label without recalculating a moving range" do
    original_current = Time.method(:current)
    base = Time.utc(2026, 12, 27, 12)
    calls = 0
    Time.define_singleton_method(:current) { calls += 1; base + calls / 1_000_000.0 }

    assert_equal "Last 7 Days", human_interval_name("last_7_days")
  ensure
    Time.define_singleton_method(:current, original_current)
  end
end
