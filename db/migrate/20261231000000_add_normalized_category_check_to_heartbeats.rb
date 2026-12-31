class AddNormalizedCategoryCheckToHeartbeats < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  NAME = "heartbeats_category_normalized"
  # Heartbeat.normalize_category's output: trimmed lowercase, never blank, and
  # ai_coding folded into ai coding.
  EXPRESSION = "category = lower(btrim(category, E' \\t\\n\\r\\f\\x0B')) AND category NOT IN ('', 'ai_coding')"

  # Validating scans every heartbeat. Run this by hand in production before the
  # deploy so the boot-time migration finds the constraint already valid.
  def up
    add_check_constraint :heartbeats, EXPRESSION, name: NAME, validate: false unless check_constraint_exists?(:heartbeats, name: NAME)
    validate_check_constraint :heartbeats, name: NAME
  end

  def down
    remove_check_constraint :heartbeats, name: NAME, if_exists: true
  end
end
