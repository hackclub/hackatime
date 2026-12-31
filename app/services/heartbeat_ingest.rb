class HeartbeatIngest
  class InvalidHeartbeatTime < ArgumentError; end

  LAST_LANGUAGE_SENTINEL = "<<LAST_LANGUAGE>>"
  LAST_BRANCH_SENTINEL = "<<LAST_BRANCH>>"
  LAST_PROJECT_SENTINEL = "<<LAST_PROJECT>>"

  # Sane epoch-seconds window: 2001-09-09 .. 2033-05-18. Values outside are
  # client bugs (uptime-like numbers, literal years, ms/µs/ns-scaled epochs).
  EPOCH_SANE_MIN = 1_000_000_000
  EPOCH_SANE_MAX = 2_000_000_000
  # Seconds between 1601-01-01 (the Windows FILETIME / WebKit epoch) and 1970-01-01.
  WINDOWS_EPOCH_OFFSET = 11_644_473_600
  MAX_FUTURE_SKEW = 1.day
  ACODE_VERSION = /\d+(?:\.\d+)+(?:[-+][\w.-]+)?/
  ACODE_PLUGIN = /\A(?:\(Android\) )?Acode\/#{ACODE_VERSION} acode-wakatime\/#{ACODE_VERSION}\z/i

  # fields_hash is the dedup key, and the attributes that feed it have changed
  # over time. Before inserting, both modes also look up the hash an older rule
  # stored, so a resent heartbeat cannot be saved twice. These aliases must stay
  # byte for byte the same as the hashes those rules produced.
  #
  # acode (direct): Acode heartbeats were hashed with the webview user agent
  #   Acode sends, before acode_heartbeat swapped in the plugin.
  # raw_category: rows stored before categories were normalized hashed the
  #   category as the client sent it. Normalizing them rehashed the rows whose
  #   hash matched their stored fields and kept the rest, so a resend of those
  #   only matches with the raw category.
  # client_language: rows stored before LanguageUtils::AUTHORITATIVE_LANGUAGES
  #   grew kept the language the client sent.
  # legacy (import): imports hashed before import normalization matched direct
  #   ingest, so canonical category, project or user agent values can differ.
  # legacy_normalized_category (import): the legacy hash with the normalized
  #   category, because normalizing stored categories rehashed those rows too.
  # unresolved_ids (import): older imports stored raw WakaTime ids for user
  #   agents past the first page and for every machine.
  Result = Data.define(:total_count, :persisted_count, :duplicate_count, :failed_count, :errors, :items)
  Item = Data.define(:heartbeat, :status, :error)

  def self.call(...) = new(...).call
  def self.schedule_rollup_refresh(user:) = DashboardRollupRefreshJob.schedule_for(user.id)

  def initialize(user:, mode:, heartbeats:, request_context: {}, user_agents_by_id: {}, machine_names_by_id: {}, schedule_rollup_refresh: true)
    @user = user
    @mode = mode
    @heartbeats = heartbeats
    @request_context = request_context.with_indifferent_access
    @user_agents_by_id = user_agents_by_id
    @machine_names_by_id = machine_names_by_id
    @schedule_rollup_refresh = schedule_rollup_refresh
  end

  def call
    case @mode
    when :direct then ingest_direct
    when :import then ingest_import
    else raise ArgumentError, "Unsupported heartbeat ingest mode: #{@mode.inspect}"
    end
  end

  private

  def ingest_direct
    items = Array.new(@heartbeats.length)
    errors = []
    entries = []
    persisted_count = duplicate_count = 0
    placeholder_state = { contexts: {}, last_project: nil }

    @heartbeats.each_with_index do |heartbeat, index|
      entries << direct_entry(heartbeat, index:, placeholder_state:)
    rescue => e
      errors << { heartbeat: heartbeat, error: e.message, type: e.class.name }
      items[index] = Item.new(heartbeat: nil, status: :failed, error: e)
    end

    if entries.any?
      accepted = false
      begin
        persisted_by_hash, inserted_hashes = persist_direct_heartbeats(entries)
        persisted_count = inserted_hashes.length
        duplicate_count = entries.length - persisted_count

        entries.each do |entry|
          items[entry[:index]] = Item.new(
            heartbeat: persisted_by_hash.fetch(entry[:fields_hash]),
            status: :accepted,
            error: nil
          )
        end
        entries.map { |entry| entry[:attrs][:project] }.uniq.each { |project| queue_project_mapping(project) }
        accepted = true
      rescue => e
        entries.each do |entry|
          errors << { heartbeat: entry[:heartbeat], error: e.message, type: e.class.name }
          items[entry[:index]] = Item.new(heartbeat: nil, status: :failed, error: e)
        end
      end

      # A failure here must not mark the saved heartbeats as failed.
      warn_about_home_folder_project(entries) if accepted
    end

    Result.new(
      total_count: @heartbeats.length,
      persisted_count:,
      duplicate_count:,
      failed_count: errors.length,
      errors:,
      items:
    )
  end

  def direct_entry(heartbeat, index:, placeholder_state:)
    model_attributes = validated_model_attributes(normalize_direct_heartbeat(heartbeat, placeholder_state:))
    if (acode = acode_heartbeat(heartbeat, category: model_attributes["category"]))
      acode_fields_hash = Heartbeat.generate_fields_hash(model_attributes)
      model_attributes = validated_model_attributes(normalize_direct_heartbeat(acode, placeholder_state:))
    end
    attrs = model_attributes.symbolize_keys
    update_placeholder_state!(attrs, placeholder_state)
    raw = heartbeat.to_h.with_indifferent_access
    fields_hash_aliases = {
      acode: acode_fields_hash,
      raw_category: raw_category_fields_hash(model_attributes, raw),
      client_language: client_language_fields_hash(model_attributes, raw)
    }
    {
      index:,
      heartbeat:,
      attrs:,
      model_attributes:,
      legacy_fields_hashes: fields_hash_aliases.values.compact,
      fields_hash: Heartbeat.generate_fields_hash(model_attributes)
    }
  end

  def normalize_direct_heartbeat(heartbeat, placeholder_state:)
    attrs = strip_null_bytes(heartbeat.to_h.with_indifferent_access)
    attrs[:time] = normalize_heartbeat_time(attrs[:time])
    source_type = attrs[:entity] == "test.txt" ? :test_entry : :direct_entry
    attrs[:project] = sanitize_project(attrs[:project])

    language_from_placeholder = attrs[:language] == LAST_LANGUAGE_SENTINEL
    resolve_placeholders!(attrs, placeholder_state)

    attrs[:category] = Heartbeat.normalize_category(attrs[:category], type: attrs[:type])
    attrs[:user_agent] = attrs[:user_agent].presence || attrs.delete(:plugin).presence || @request_context[:user_agent].presence
    parsed_ua = WakatimeUserAgentParser.parse(attrs[:user_agent], category: attrs[:category])
    editor = parsed_ua[:editor].presence || attrs[:editor].presence

    known_language = attrs[:language] if language_from_placeholder || LanguageUtils.find_name(attrs[:language]) ||
      attrs[:language] == LanguageUtils::AUTO_DETECTED
    inferred = LanguageUtils.fill_missing_language(known_language, entity: attrs[:entity], editor:, type: attrs[:type])
    attrs[:language] = inferred if inferred.present?

    attrs.merge(
      user_id: @user.id,
      source_type:,
      ip_address: @request_context[:ip_address],
      ja4_id: resolved_ja4&.id,
      ai_model: attrs[:ai_model].presence || parsed_ua[:ai_model],
      editor:,
      operating_system: parsed_ua[:os].presence || attrs[:operating_system].presence,
      machine: @request_context[:machine].presence || attrs[:machine].presence
    ).slice(*Heartbeat.column_names.map(&:to_sym))
  end

  # acode sends its webview ua as user_agent
  def acode_heartbeat(heartbeat, category:)
    heartbeat = heartbeat.to_h.with_indifferent_access
    return unless heartbeat[:plugin].to_s.match?(ACODE_PLUGIN)
    return unless Heartbeatable::BROWSER_EDITORS.include?(WakatimeUserAgentParser.parse(heartbeat[:user_agent], category:)[:editor])

    heartbeat.merge(user_agent: heartbeat[:plugin])
  end

  # Hidden heartbeats still own their fields_hash, so resubmissions must match them.
  def heartbeats_for_dedup = @user.heartbeats.with_excluded

  def persist_direct_heartbeats(entries)
    entries_by_hash = entries.group_by { |entry| entry[:fields_hash] }
    hashes = entries_by_hash.keys
    legacy_hashes = entries.flat_map { |entry| entry[:legacy_fields_hashes] }
    persisted_by_hash = heartbeats_for_dedup.where(fields_hash: hashes + legacy_hashes).index_by(&:fields_hash)
    entries.each do |entry|
      if (legacy = entry[:legacy_fields_hashes].filter_map { persisted_by_hash[it] }.first)
        persisted_by_hash[entry[:fields_hash]] ||= legacy
      end
    end
    missing_entries = entries_by_hash.filter_map do |fields_hash, matching_entries|
      matching_entries.first unless persisted_by_hash.key?(fields_hash)
    end

    inserted_by_hash = {}
    if missing_entries.any?
      timestamp = Time.current
      records = missing_entries.map { |entry| direct_insert_record(entry, timestamp:) }
      result = Heartbeat.insert_all(records, unique_by: :fields_hash, returning: Heartbeat.column_names)
      inserted_by_hash = result.to_a.index_by { |attributes| attributes.fetch("fields_hash") }
        .transform_values { |attributes| Heartbeat.new(attributes) }
      persisted_by_hash.merge!(inserted_by_hash)

      # Another request can win the conflict after our prefetch but before the
      # insert. ON CONFLICT skips those rows, so fetch the winners once.
      unresolved_hashes = missing_entries.map { |entry| entry[:fields_hash] } - inserted_by_hash.keys
      if unresolved_hashes.any?
        persisted_by_hash.merge!(
          heartbeats_for_dedup.where(fields_hash: unresolved_hashes).index_by(&:fields_hash)
        )
      end
    end

    # Raise before scheduling rollups if any heartbeat still has no stored row,
    # so the caller marks the batch failed instead of accepted.
    hashes.each { |fields_hash| persisted_by_hash.fetch(fields_hash) }
    if inserted_by_hash.any? && @schedule_rollup_refresh
      self.class.schedule_rollup_refresh(user: @user)
    end

    [ persisted_by_hash, inserted_by_hash.keys ]
  end

  # insert_all deliberately skips the Active Record lifecycle. Run the normal
  # validation chain against the type-cast model before constructing the bulk
  # record. The user association avoids one existence query per heartbeat.
  # Persistence callbacks remain explicit in the record-construction and
  # batch-persistence methods so the actual insert stays multi-row.
  def validated_model_attributes(attrs)
    heartbeat = Heartbeat.new(attrs)
    heartbeat.user = @user
    heartbeat.validate!
    heartbeat.attributes
  end

  def direct_insert_record(entry, timestamp:)
    entry[:model_attributes]
      .except("id", "fields_hash", "created_at", "updated_at")
      .merge("fields_hash" => entry[:fields_hash], "created_at" => timestamp, "updated_at" => timestamp)
  end

  def ingest_import
    seen_hashes = {}
    total_count = 0
    errors = []
    placeholder_state = { contexts: {}, last_project: nil }

    @heartbeats.each do |heartbeat|
      total_count += 1
      attrs = normalize_imported_heartbeat(heartbeat, placeholder_state:)
      existing = seen_hashes[attrs[:fields_hash]]
      seen_hashes[attrs[:fields_hash]] = attrs if existing.nil? || attrs[:time] > existing[:time]
    rescue => e
      errors << { heartbeat: heartbeat, error: e.message, type: e.class.name }
    end

    persisted_count = flush_import_batch(seen_hashes)
    self.class.schedule_rollup_refresh(user: @user) if persisted_count.positive? && @schedule_rollup_refresh

    Result.new(
      total_count:,
      persisted_count:,
      duplicate_count: total_count - persisted_count - errors.length,
      failed_count: errors.length,
      errors:,
      items: []
    )
  end

  def normalize_imported_heartbeat(heartbeat, placeholder_state: { contexts: {}, last_project: nil })
    hb = heartbeat.respond_to?(:with_indifferent_access) ? heartbeat.with_indifferent_access : heartbeat.to_h.with_indifferent_access
    user_agent_info = (@user_agents_by_id[hb[:user_agent_id].to_s] || {}).with_indifferent_access
    machine_name = @machine_names_by_id[hb[:machine_name_id].to_s].presence
    resolved_user_agent = hb[:user_agent].presence || user_agent_info[:value].presence || hb[:user_agent_id].presence

    placeholders = { project: sanitize_project(hb[:project]), language: hb[:language], branch: hb[:branch] }
    resolve_placeholders!(placeholders, placeholder_state)
    model_attributes = validated_model_attributes(imported_attributes(hb, user_agent_info:, machine_name:, placeholders:))
    normalized = model_attributes
      .except("id", "fields_hash", "created_at", "updated_at")
      .symbolize_keys
    normalized[:fields_hash] = import_fields_hash(model_attributes, source: hb)
    fields_hash_aliases = {
      raw_category: raw_category_fields_hash(model_attributes, hb, source: hb),
      client_language: client_language_fields_hash(model_attributes, hb, source: hb),
      legacy: legacy_import_fields_hash(hb, user_agent_info:, resolved_user_agent:, normalized_time: normalized[:time]),
      legacy_normalized_category: legacy_import_fields_hash(hb, user_agent_info:, resolved_user_agent:, normalized_time: normalized[:time], category: normalized[:category]),
      unresolved_ids: unresolved_import_fields_hashes(hb, user_agent_info:, machine_name:, placeholders:, normalized_time: normalized[:time])
    }
    normalized[:compatible_fields_hashes] = fields_hash_aliases.values.flatten.uniq - [ normalized[:fields_hash] ]
    update_placeholder_state!(normalized, placeholder_state)
    normalized
  end

  def unresolved_import_fields_hashes(hb, user_agent_info:, machine_name:, placeholders:, normalized_time:)
    return [] if user_agent_info.blank? && machine_name.blank?

    hashes = [ user_agent_info, {} ].uniq.map do |info|
      attrs = Heartbeat.new(imported_attributes(hb, user_agent_info: info.with_indifferent_access, machine_name: nil, placeholders:)).attributes
      import_fields_hash(attrs, source: hb)
    end
    hashes << legacy_import_fields_hash(hb, user_agent_info: {}, resolved_user_agent: hb[:user_agent].presence || hb[:user_agent_id].presence, normalized_time:)
  end

  def imported_attributes(hb, user_agent_info:, machine_name:, placeholders:)
    resolved_user_agent = hb[:user_agent].presence || user_agent_info[:value].presence || hb[:user_agent_id].presence
    category = Heartbeat.normalize_category(hb[:category], type: hb[:type])
    parsed_user_agent = parse_user_agent(resolved_user_agent, category:)
    derived_ai_editor = parsed_user_agent[:editor].presence if parsed_user_agent[:ai_model].present?

    attrs = {
      ai_model: hb[:ai_model].presence || parsed_user_agent[:ai_model].presence,
      ai_session: hb[:ai_session],
      ai_subscription_plan: hb[:ai_subscription_plan],
      ai_input_tokens: hb[:ai_input_tokens],
      ai_output_tokens: hb[:ai_output_tokens],
      ai_prompt_length: hb[:ai_prompt_length],
      ai_line_changes: hb[:ai_line_changes],
      human_line_changes: hb[:human_line_changes],
      user_id: @user.id,
      time: normalize_heartbeat_time(hb[:time]),
      entity: hb[:entity],
      type: hb[:type],
      category:,
      project: placeholders[:project],
      language: placeholders[:language],
      editor: derived_ai_editor || hb[:editor].presence || user_agent_info[:editor].presence || parsed_user_agent[:editor].presence,
      operating_system: hb[:operating_system].presence || user_agent_info[:os].presence || parsed_user_agent[:os].presence,
      machine: hb[:machine].presence || machine_name || hb[:machine_name_id].presence,
      branch: placeholders[:branch],
      user_agent: resolved_user_agent,
      is_write: hb[:is_write] || false,
      line_additions: hb[:line_additions],
      line_deletions: hb[:line_deletions],
      lineno: hb[:lineno],
      lines: hb[:lines],
      cursorpos: hb[:cursorpos],
      dependencies: hb[:dependencies] || [],
      project_root_count: hb[:project_root_count],
      source_type: Heartbeat.source_types.fetch("wakapi_import")
    }
    attrs[:language] = LanguageUtils.fill_missing_language(attrs[:language], entity: attrs[:entity], editor: attrs[:editor], type: attrs[:type])
    attrs
  end

  def flush_import_batch(seen_hashes)
    return 0 if seen_hashes.empty?

    records = seen_hashes.values
    compatible_hashes = records.flat_map { |record| [ record[:fields_hash], *record[:compatible_fields_hashes] ] }.uniq
    existing_hashes = compatible_hashes.each_slice(10_000).flat_map do |hashes|
      heartbeats_for_dedup.where(fields_hash: hashes).pluck(:fields_hash)
    end.to_set
    records = records.reject do |record|
      existing_hashes.include?(record[:fields_hash]) || record[:compatible_fields_hashes].any? { existing_hashes.include?(_1) }
    end
    return 0 if records.empty?

    timestamp = Time.current
    insert_records = records.map do |record|
      record.except(:compatible_fields_hashes).merge(created_at: timestamp, updated_at: timestamp)
    end
    ActiveRecord::Base.logger.silence { Heartbeat.insert_all(insert_records, unique_by: :fields_hash).length }
  end

  def legacy_import_fields_hash(hb, user_agent_info:, resolved_user_agent:, normalized_time:, category: hb[:category] || "coding")
    legacy_user_agent = legacy_parse_user_agent(resolved_user_agent)
    Heartbeat.generate_fields_hash(
      user_id: @user.id,
      time: normalized_time,
      entity: hb[:entity],
      type: hb[:type],
      category:,
      project: hb[:project],
      language: LanguageUtils.legacy_fill_missing_language(hb[:language], entity: hb[:entity]),
      editor: hb[:editor].presence || user_agent_info[:editor].presence || legacy_user_agent[:editor].presence,
      operating_system: hb[:operating_system].presence || user_agent_info[:os].presence || legacy_user_agent[:os].presence,
      machine: hb[:machine].presence || hb[:machine_name_id].presence,
      branch: hb[:branch],
      user_agent: resolved_user_agent,
      is_write: hb[:is_write] || false,
      line_additions: hb[:line_additions],
      line_deletions: hb[:line_deletions],
      lineno: hb[:lineno],
      lines: hb[:lines],
      cursorpos: hb[:cursorpos],
      dependencies: hb[:dependencies] || [],
      project_root_count: hb[:project_root_count]
    )
  end

  def raw_category_fields_hash(model_attributes, raw, source: nil)
    category = raw[:category]
    return if category.blank? || category == model_attributes["category"]

    attributes = model_attributes.merge("category" => category)
    source ? import_fields_hash(attributes, source:) : Heartbeat.generate_fields_hash(attributes)
  end

  def client_language_fields_hash(model_attributes, raw, source: nil)
    language = raw[:language]
    return if language.blank? || language == LAST_LANGUAGE_SENTINEL || language == model_attributes["language"]

    attributes = model_attributes.merge("language" => language)
    source ? import_fields_hash(attributes, source:) : Heartbeat.generate_fields_hash(attributes)
  end

  # Resolved placeholders are useful metadata, but database-backed resolution
  # can change between identical imports. Keep the raw sentinel in the persisted
  # identity so fields_hash remains a pure function of the dump row.
  def import_fields_hash(model_attributes, source:)
    hash_attributes = model_attributes.dup
    hash_attributes["language"] = LAST_LANGUAGE_SENTINEL if source[:language] == LAST_LANGUAGE_SENTINEL
    hash_attributes["branch"] = LAST_BRANCH_SENTINEL if source[:branch] == LAST_BRANCH_SENTINEL
    Heartbeat.generate_fields_hash(hash_attributes)
  end

  def legacy_parse_user_agent(user_agent)
    return { editor: nil, os: nil } if user_agent.blank?

    if matches = user_agent.match(/wakatime\/[^ ]+ \(([^)]+)\)(?: [^ ]+ ([^\/]+)(?:\/([^\/]+))?)?/)
      return { os: matches[1].split("-").first, editor: matches[2].presence }
    end

    browser = user_agent.match(/^([^\/]+)\/([^\/\s]+)/)
    return { editor: nil, os: nil } unless browser
    return { editor: browser[2], os: browser[1] } unless user_agent.include?("wakatime")

    full_os = user_agent.split(" ")[1]
    return { editor: nil, os: nil } if full_os.blank?

    { editor: browser[1].downcase, os: full_os.include?("_") ? full_os.split("_").first : full_os }
  end

  # A heartbeat dated further ahead than any clock or timezone mistake would
  # put it has not happened yet; storing it would credit the time later.
  def normalize_epoch_time(value)
    epoch = repair_epoch_time(value)
    raise InvalidHeartbeatTime, "time must not be more than #{MAX_FUTURE_SKEW.inspect} in the future" if epoch > Time.current.to_f + MAX_FUTURE_SKEW
    epoch
  end

  def repair_epoch_time(value)
    t = Float(value)
    raise InvalidHeartbeatTime unless t.finite?
    return t if t >= EPOCH_SANE_MIN && t < EPOCH_SANE_MAX

    # ms / µs / ns-scaled epochs are mechanically repairable
    [ 1e3, 1e6, 1e9 ].each do |scale|
      scaled = t / scale
      return scaled if scaled >= EPOCH_SANE_MIN && scaled < EPOCH_SANE_MAX
    end

    # Seconds counted from 1601 instead of 1970. No scaled epoch lands in this range.
    unix = t - WINDOWS_EPOCH_OFFSET
    return unix if unix >= EPOCH_SANE_MIN && unix < EPOCH_SANE_MAX

    raise InvalidHeartbeatTime, "time must be Unix epoch seconds between #{EPOCH_SANE_MIN} and #{EPOCH_SANE_MAX - 1}"
  rescue TypeError, ArgumentError => e
    raise e if e.is_a?(InvalidHeartbeatTime)
    raise InvalidHeartbeatTime, "time must be a Unix epoch timestamp"
  end

  def normalize_heartbeat_time(value)
    if value.is_a?(String) && !value.strip.match?(/\A[+-]?(?:\d+(?:\.\d*)?|\.\d+)\z/)
      normalize_epoch_time(Time.parse(value).to_f)
    else
      normalize_epoch_time(value)
    end
  rescue InvalidHeartbeatTime
    raise
  rescue TypeError, ArgumentError
    raise InvalidHeartbeatTime, "time must be a Unix epoch timestamp or parseable date"
  end

  def strip_null_bytes(value)
    case value
    when String then value.delete("\0")
    when Array then value.map { |item| strip_null_bytes(item) }
    when Hash then value.transform_values { |item| strip_null_bytes(item) }
    else value
    end
  end

  def parse_user_agent(user_agent, category: nil)
    return { editor: nil, os: nil, ai_model: nil } if user_agent.blank?
    parsed = WakatimeUserAgentParser.parse(user_agent, category:)
    { editor: parsed[:editor].presence, os: parsed[:os].presence, ai_model: parsed[:ai_model].presence }
  end

  # `<<LAST_PROJECT>>` stays persisted by design, but language and branch need
  # the last real project as context. This avoids turning browser time into a
  # guessed project while preventing sentinel values from fragmenting reports.
  def resolve_placeholders!(attrs, state)
    context_project = attrs[:project] == LAST_PROJECT_SENTINEL ? state[:last_project] : attrs[:project]
    return unless attrs[:language] == LAST_LANGUAGE_SENTINEL || attrs[:branch] == LAST_BRANCH_SENTINEL

    context = placeholder_context_for(context_project, state)
    attrs[:language] = context[:language] if attrs[:language] == LAST_LANGUAGE_SENTINEL
    attrs[:branch] = context[:branch] if attrs[:branch] == LAST_BRANCH_SENTINEL
  end

  def placeholder_context_for(project, state)
    return {} if project.blank?

    context = state[:contexts][project] ||= {}
    unless context.key?(:language)
      context[:language] = @user.heartbeats.where(project: project)
        .where.not(language: [ nil, "", LAST_LANGUAGE_SENTINEL ]).order(time: :desc).pick(:language)
    end
    unless context.key?(:branch)
      context[:branch] = @user.heartbeats.where(project: project)
        .where.not(branch: [ nil, "", LAST_BRANCH_SENTINEL ]).order(time: :desc).pick(:branch)
    end
    context
  end

  def update_placeholder_state!(attrs, state)
    project = attrs[:project]
    state[:last_project] = project if project.present? && project != LAST_PROJECT_SENTINEL
    context_project = project == LAST_PROJECT_SENTINEL ? state[:last_project] : project
    return if context_project.blank?

    context = state[:contexts][context_project] ||= {}
    context[:language] = attrs[:language] if attrs[:language].present? && attrs[:language] != LAST_LANGUAGE_SENTINEL
    context[:branch] = attrs[:branch] if attrs[:branch].present? && attrs[:branch] != LAST_BRANCH_SENTINEL
  end

  def resolved_ja4
    return @resolved_ja4 if defined?(@resolved_ja4)

    @resolved_ja4 = Ja4.resolve(@request_context[:ja4])
  end

  def sanitize_project(project_name)
    project_name&.gsub(/[[:cntrl:]]/, "")&.strip
  end

  def warn_about_home_folder_project(entries)
    return if @user.home_folder_project_warned_at?

    matches = entries.filter_map do |entry|
      attrs = entry[:attrs]
      folder = Heartbeat.home_folder_project_root(entity: attrs[:entity], project: attrs[:project], project_root_count: attrs[:project_root_count])
      [ attrs[:project], folder ] if folder
    end
    matches.uniq(&:first).any? { |project, folder| @user.warn_about_home_folder_project!(project:, folder:) }
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true, context: { message: "Error warning about home folder project", user_id: @user.id })
  end

  def queue_project_mapping(project_name)
    AttemptProjectRepoMappingJob.enqueue_for(@user, project_name)
  rescue => e
    Rails.error.report(e, handled: true, context: { message: "Error queuing project mapping" })
  end
end
