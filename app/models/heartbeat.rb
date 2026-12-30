class Heartbeat < ApplicationRecord
  before_save :set_fields_hash!
  after_commit :schedule_dashboard_rollup_refresh, on: %i[create update destroy]

  include Heartbeatable
  include TimeRangeFilterable

  time_range_filterable_field :time

  # Default scope to exclude deleted records
  default_scope { where(deleted_at: nil) }
  default_scope { where(HeartbeatExclusion.visibility_predicate) }

  scope :today, -> { where(time: Time.current.beginning_of_day.to_i..Time.current.end_of_day.to_i) }
  scope :recent, -> { where("time > ?", 24.hours.ago.to_i) }
  scope :with_deleted, -> { unscope(where: :deleted_at) }
  scope :only_deleted, -> { with_deleted.where.not(deleted_at: nil) }
  scope :with_excluded, -> {
    unscope(where: HeartbeatExclusion::VisibilityPredicate::ATTRIBUTE).annotate(HeartbeatExclusion::INCLUDE_HIDDEN_TAG)
  }
  scope :with_hidden_flag, -> { select(arel_table[Arel.star], Arel.sql("#{HeartbeatExclusion::HIDDEN_SQL} AS hidden")) }

  enum :source_type, {
    direct_entry: 0,
    wakapi_import: 1,
    test_entry: 2
  }

  # This is to prevent Rails from trying to use STI even though we have a "type" column
  self.inheritance_column = nil

  self.ignored_columns += %w[ysws_program] # unused

  belongs_to :user
  belongs_to :ja4, optional: true

  validates :time, presence: true

  # after_create :mirror_to_wakatime

  def self.generate_fields_hash(attributes)
    attributes = attributes.transform_keys(&:to_s)
    indexed = attributes.slice(*indexed_attributes)
    ai_indexed_attributes.each do |attribute|
      indexed[attribute] = attributes[attribute] unless attributes[attribute].nil?
    end
    Digest::MD5.hexdigest(indexed.to_json)
  end

  def self.indexed_attributes
    %w[user_id branch category dependencies editor entity language machine operating_system project type user_agent line_additions line_deletions lineno lines cursorpos project_root_count time is_write]
  end

  def self.ai_indexed_attributes
    %w[ai_model ai_session ai_subscription_plan ai_input_tokens ai_output_tokens ai_prompt_length ai_line_changes human_line_changes]
  end

  # Clients send categories in any case, with stray whitespace, and some
  # snake_case the AI one. Stored categories are trimmed lowercase so readers
  # can compare them exactly. A blank category defaults by heartbeat type.
  def self.normalize_category(category, type: nil)
    normalized = category.to_s.strip.downcase
    return "ai coding" if normalized == "ai_coding"
    return normalized if normalized.present?

    %w[domain url].include?(type) ? "browsing" : "coding"
  end

  def self.unnormalized_categories
    with_deleted.with_excluded.distinct_values(:category).reject { normalize_category(it) == it }
  end

  NORMALIZE_CATEGORY_ATTEMPTS = 5

  # Rewrites up to limit stored heartbeats in category to its normalized form
  # and returns how many rows changed and how many of them were soft-deleted.
  # A current fields_hash is recomputed so resends still dedup; an older
  # import's legacy hash is kept because its re-import alias matches it. A
  # live row whose new hash another live heartbeat already has is a copy that
  # only differed by category, so it is soft-deleted. Rows hidden by heartbeat
  # exclusions are rewritten too.
  #
  # The batch locks its rows and the live rows it could collide with, so a
  # soft delete or restore waits for it instead of being overwritten or
  # undone. A heartbeat inserted or restored with a colliding hash in the
  # meantime fails the unique index, and the batch retries from a fresh read.
  def self.normalize_stored_category!(category, limit: 5_000)
    attempts = 0
    begin
      rows, duplicate_ids = transaction { normalize_locked_category_batch(category, limit) }
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout
      attempts += 1
      raise if attempts >= NORMALIZE_CATEGORY_ATTEMPTS
      sleep(0.1 * attempts)
      retry
    end

    rows.map(&:user_id).uniq.each { DashboardRollupRefreshJob.schedule_for(it) }
    { changed: rows.length, soft_deleted: duplicate_ids.length }
  end

  def self.normalize_locked_category_batch(category, limit)
    connection.execute("SET LOCAL lock_timeout = '5s'")
    rows = with_deleted.with_excluded.where(category:).limit(limit).lock.to_a
    return [ [], Set.new ] if rows.empty?

    updates = rows.map do |row|
      normalized = normalize_category(row.category, type: row.type)
      fields_hash = if generate_fields_hash(row.attributes) == row.fields_hash
        generate_fields_hash(row.attributes.merge("category" => normalized))
      else
        row.fields_hash
      end
      [ row, normalized, fields_hash ]
    end

    live = updates.reject { |row, _, _| row.deleted_at }
    taken = with_excluded.where(fields_hash: live.map(&:last))
      .where.not(id: rows.map(&:id)).lock("FOR SHARE").pluck(:fields_hash).to_set
    duplicate_ids = live.filter_map { |row, _, fields_hash| row.id unless taken.add?(fields_hash) }.to_set

    update = sanitize_sql_array([ <<~SQL.squish,
      UPDATE heartbeats
      SET category = v.category, fields_hash = v.fields_hash, updated_at = :now,
        deleted_at = CASE WHEN v.duplicate THEN :now ELSE heartbeats.deleted_at END
      FROM unnest(ARRAY[:ids]::bigint[], ARRAY[:categories]::varchar[], ARRAY[:hashes]::text[], ARRAY[:duplicates]::boolean[])
        AS v(id, category, fields_hash, duplicate)
      WHERE heartbeats.id = v.id
    SQL
      {
        now: Time.current,
        ids: updates.map { |row, _, _| row.id },
        categories: updates.map { |_, normalized, _| normalized },
        hashes: updates.map(&:last),
        duplicates: updates.map { |row, _, _| duplicate_ids.include?(row.id) }
      } ])
    connection.exec_update("#{HeartbeatExclusion::INCLUDE_HIDDEN_COMMENT} #{update}", "Normalize heartbeat categories")
    [ rows, duplicate_ids ]
  end
  private_class_method :normalize_locked_category_batch

  # A home folder, or the folder that holds them, on Windows, macOS, Linux or WSL.
  HOME_FOLDER = %r{\A(?:(?:[A-Z]:|/mnt/[a-z])?/Users|/home)(?:/[^/]+)?\z|\A/root\z}i
  # Dotfiles and tool scratch files rather than projects.
  HOME_FOLDER_NOISE = %r{\A(?:\.|AppData/|Library/)}i

  # The client does not send the project folder, but project_root_count is the
  # number of slashes in it, so it is the first project_root_count segments of
  # the entity path.
  def self.home_folder_project_root(entity:, project:, project_root_count:)
    return if entity.blank? || project.blank? || project_root_count.to_i < 2

    segments = entity.tr("\\", "/").split("/", -1)
    folder = segments.first(project_root_count).join("/")
    relative = segments.drop(project_root_count).join("/")
    return unless relative.include?("/") && segments.last.present? && !relative.match?(HOME_FOLDER_NOISE)
    return unless folder.match?(HOME_FOLDER) && folder.split("/").last.casecmp?(project)

    folder
  end

  def soft_delete
    update_column(:deleted_at, Time.current)
    DashboardRollupRefreshJob.schedule_for(user_id)
  end

  def restore
    update_column(:deleted_at, nil)
    DashboardRollupRefreshJob.schedule_for(user_id)
  end

  private

  def set_fields_hash!
    # only if the field exists in activerecord
    self.fields_hash = self.class.generate_fields_hash(self.attributes) if self.class.column_names.include?("fields_hash")
  end

  def schedule_dashboard_rollup_refresh = DashboardRollupRefreshJob.schedule_for(user_id)
end
