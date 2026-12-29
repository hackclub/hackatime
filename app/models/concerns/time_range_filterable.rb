module TimeRangeFilterable
  extend ActiveSupport::Concern

  RANGES = {
    today: {
      human_name: "Today",
      calculate: -> {
        now = Time.current
        now.beginning_of_day..TimeRangeFilterable.inclusive_end_before(now.tomorrow.beginning_of_day)
      }
    },
    yesterday: {
      human_name: "Yesterday",
      calculate: -> {
        now = Time.current
        yesterday = now - 1.day
        yesterday.beginning_of_day..TimeRangeFilterable.inclusive_end_before(now.beginning_of_day)
      }
    },
    this_week: {
      human_name: "This Week",
      calculate: -> {
        now = Time.current
        now.beginning_of_week..TimeRangeFilterable.inclusive_end_before(now.next_week.beginning_of_week)
      }
    },
    last_7_days: {
      human_name: "Last 7 Days",
      calculate: -> {
        now = Time.current
        (now - 6.days).beginning_of_day..TimeRangeFilterable.inclusive_end_before(now.tomorrow.beginning_of_day)
      }
    },
    this_month: {
      human_name: "This Month",
      calculate: -> {
        now = Time.current
        now.beginning_of_month..TimeRangeFilterable.inclusive_end_before(now.next_month.beginning_of_month)
      }
    },
    last_30_days: {
      human_name: "Last 30 Days",
      calculate: -> {
        now = Time.current
        (now - 29.days).beginning_of_day..TimeRangeFilterable.inclusive_end_before(now.tomorrow.beginning_of_day)
      }
    },
    this_year: {
      human_name: "This Year",
      calculate: -> {
        now = Time.current
        now.beginning_of_year..TimeRangeFilterable.inclusive_end_before(now.next_year.beginning_of_year)
      }
    },
    last_12_months: {
      human_name: "Last 12 Months",
      calculate: -> {
        now = Time.current
        (now - 12.months).beginning_of_day..TimeRangeFilterable.inclusive_end_before(now.tomorrow.beginning_of_day)
      }
    },
    stardance:        { human_name: "Stardance",        calculate: -> { TimeRangeFilterable.datetime_range("2026-05-30 09:00:00", "2026-08-30 23:59:59") } },
    flavortown:       { human_name: "Flavortown",       calculate: -> { TimeRangeFilterable.event_range("2025-12-15", "2026-04-30") } },
    summer_of_making: { human_name: "Summer of Making", calculate: -> { TimeRangeFilterable.event_range("2025-06-16", "2025-09-30") } },
    high_seas:        { human_name: "High Seas",        calculate: -> { TimeRangeFilterable.event_range("2024-10-30", "2025-01-31") } },
    low_skies:        { human_name: "Low Skies",        calculate: -> { TimeRangeFilterable.event_range("2024-10-3",  "2025-01-12") } },
    scrapyard:        { human_name: "Scrapyard Global", calculate: -> { TimeRangeFilterable.event_range("2025-03-14", "2025-03-17") } }
  }.freeze

  # Float heartbeat timestamps can round an end-of-day boundary up to midnight.
  def self.inclusive_end_before(next_boundary)
    Time.zone.at(next_boundary.to_f.prev_float)
  end

  def self.event_range(from_date, to_date, timezone: "America/New_York")
    Time.use_zone(timezone) do
      start_time = Time.zone.parse(from_date).beginning_of_day
      next_day = Time.zone.parse(to_date).tomorrow.beginning_of_day
      start_time..inclusive_end_before(next_day)
    end
  end

  def self.datetime_range(from_datetime, to_datetime, timezone: "America/New_York")
    Time.use_zone(timezone) do
      Time.zone.parse(from_datetime)..Time.zone.parse(to_datetime)
    end
  end

  class_methods do
    def time_range_filterable_field(field_name)
      RANGES.each do |name, config|
        scope name, -> { where(field_name => config[:calculate].call) }
      end

      define_singleton_method(:humanize_range) do |range|
        RANGES.each do |name, config|
          return config[:human_name] if range == config[:calculate].call
        end

        "#{range.begin.strftime('%B %d, %Y')} - #{range.end.strftime('%B %d, %Y')}"
      end
    end

    def filter_by_time_range(interval, from = nil, to = nil)
      interval = interval&.to_sym
      if interval == :custom
        from_time = from.present? ? Time.zone.parse(from).beginning_of_day.to_f : 0
        if to.present?
          to_time = (Time.zone.parse(to).beginning_of_day + 1.day).to_f
          where(time: from_time...to_time)
        else
          where(time: from_time..253402300799)
        end
      elsif RANGES.key?(interval)
        public_send(interval)
      else
        all
      end
    end
  end
end
