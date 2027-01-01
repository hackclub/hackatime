module LanguageUtils
  DEFAULT_COLOR = "#888888"

  # Some extensions are silly and report the wrong language for a given entity path.
  # But, we know better!
  # This means that we can just override the language when we think it's incorrect, and Hackatime
  # will be accurate Most Of The Time(tm). Without this, it's the opposite!
  # Editors send .tsx as TypeScript, .env as Bash and .erb as whatever the
  # surrounding template looks like; the file name settles these.
  AUTHORITATIVE_LANGUAGES = [ "Luau", "TSX", "Dotenv", "HTML+ERB", "Ignore List" ].freeze
  AUTO_DETECTED = "AUTO_DETECTED"
  BROWSER_LANGUAGE = "Onshape"

  def self.data
    @data ||= begin
      base = YAML.load_file(Rails.root.join("config/languages.yml"))
      custom_path = Rails.root.join("config/languages_custom.yml")
      custom = File.exist?(custom_path) ? YAML.load_file(custom_path) : {}
      merged = base.deep_merge(custom) { |_key, base_val, custom_val|
        base_val.is_a?(Array) && custom_val.is_a?(Array) ? base_val | custom_val : custom_val
      }
      custom.each do |name, info|
        next unless info.key?("extensions")
        merged_extensions = merged.dig(name, "extensions") || []
        merged_extensions.each do |ext|
          merged.each do |other_name, other_info|
            next if other_name == name
            other_info["extensions"]&.delete(ext)
          end
        end
      end
      merged
    end
  end

  # Builds a lookup from `info[key]` values (downcased) → canonical language name.
  # Also includes the canonical name itself when `include_name_as_key` is true.
  def self.build_lookup(key, include_name_as_key: false)
    map = {}
    data.each do |name, info|
      map[name.downcase] = name if include_name_as_key
      (info[key] || []).each { |v| map[v.downcase] = name }
    end
    map
  end
  private_class_method :build_lookup

  def self.alias_map = @alias_map ||= build_lookup("aliases", include_name_as_key: true)

  # Several Linguist languages claim these extensions, and the lookup's pick
  # is rarely the one people write (.ts would be XML).
  EXTENSION_OVERRIDES = {
    ".ts" => "TypeScript", ".tsx" => "TSX", ".rs" => "Rust", ".cs" => "C#", ".json" => "JSON", ".txt" => "Text",
    ".sql" => "SQL", ".ex" => "Elixir", ".pl" => "Perl", ".r" => "R", ".fs" => "F#", ".h" => "C",
    ".mm" => "Objective-C++", ".bf" => "Brainfuck"
  }.freeze

  def self.extension_map = @extension_map ||= legacy_extension_map.merge(EXTENSION_OVERRIDES)
  def self.legacy_extension_map = @legacy_extension_map ||= build_lookup("extensions")
  def self.filename_map = @filename_map ||= build_lookup("filenames")

  # Resolve a raw language string to its canonical name.
  def self.find_name(raw)
    return nil if raw.blank?
    key = raw.downcase
    alias_map[key] || data.keys.find { |name| name.downcase == key }
  end

  def self.blank_or_unknown?(raw) = raw.blank? || raw.to_s.strip.casecmp("unknown").zero?
  def self.detect_from_filename(entity) = entity.present? ? filename_map[File.basename(entity).downcase] : nil

  def self.detect_from_extension(entity, map: extension_map)
    return nil if entity.blank?
    ext = File.extname(entity).downcase
    ext.blank? ? nil : map[ext]
  end

  def self.detect_from_entity(entity, map: extension_map) = detect_from_filename(entity) || detect_from_extension(entity, map:)

  def self.authoritative_language(entity)
    detected = detect_from_entity(entity)
    return nil unless AUTHORITATIVE_LANGUAGES.include?(detected)
    # A longer extension can name another language: update.js.erb is JavaScript+ERB.
    detected if compound_extension_language(entity).in?([ nil, detected ])
  end

  def self.compound_extension_language(entity)
    parts = File.basename(entity).downcase.split(".")
    (1...(parts.length - 1)).each do |i|
      language = extension_map[".#{parts[i..].join(".")}"]
      return language if language
    end
    nil
  end
  private_class_method :compound_extension_language

  # Python's IDLE has no WakaTime plugin, so macos-wakatime sends window titles
  # (`*main.py*`, `main.py (3.14.2)`, `IDLE Shell 3.14.2`) as entities.
  # Those titles defeat entity detection or misfire (wakatime-cli and we both
  # read `.2` as Groff), and IDLE only edits and runs Python, so the editor is
  # authoritative over whatever language the client sent.
  #
  # Browser time has no programming language. Domains and URLs are not files, so
  # any language on them is a guess from the TLD (`github.com` is not DIGITAL
  # Command Language, whether we or wakatime-cli guessed it) or one carried over
  # from earlier coding. Only the Onshape plugin sends a real one.
  #
  # The JetBrains plugin sometimes sends the literal `AUTO_DETECTED` instead of
  # a language. Treat it as missing, and record Unknown if detection fails.
  def self.fill_missing_language(raw, entity:, editor: nil, type: nil)
    auto_detected = raw == AUTO_DETECTED
    raw = nil if auto_detected
    filled = if %w[domain url].include?(type)
      raw if raw == BROWSER_LANGUAGE
    else
      authoritative_language(entity) ||
        (editor.to_s.casecmp?("idle") ? "Python" : nil) ||
        (blank_or_unknown?(raw) ? detect_from_entity(entity) : raw)
    end
    filled || (auto_detected ? "Unknown" : nil)
  end

  # The pre-override fill, without AUTHORITATIVE_LANGUAGES or
  # EXTENSION_OVERRIDES. Kept so the import dedup path can reproduce fields
  # hashes stored before the overrides existed; routing those through the
  # overrides would compute hashes that never existed and re-importing an old
  # dump would mint duplicate heartbeats.
  def self.legacy_fill_missing_language(raw, entity:)
    blank_or_unknown?(raw) ? detect_from_entity(entity, map: legacy_extension_map) : raw
  end

  # Canonical display name: "js" → "JavaScript", "cpp" → "C++"
  def self.display_name(raw) = raw.blank? ? "Unknown" : (find_name(raw) || raw)

  # Hex color string: "Ruby" → "#701516"
  def self.color(raw)
    name = find_name(raw)
    name ? (data.dig(name, "color") || DEFAULT_COLOR) : DEFAULT_COLOR
  end

  # { "Ruby" => "#701516", "Python" => "#3572A5", ... }
  def self.colors_for(language_names) = language_names.index_with { |name| color(name) }
end
