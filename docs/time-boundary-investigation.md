# Time-boundary investigation

## Confirmed finding: custom date filters could include the next day's first heartbeat

The custom dashboard date filter previously converted the selected day's `end_of_day` to a floating-point Unix timestamp and used an inclusive range. Rails represents `end_of_day` at nanosecond precision (`23:59:59.999999999`). At contemporary Unix epoch magnitudes, converting that value to a Ruby `Float` can round it up to the next whole second. For example, the final nanosecond of 2026-12-27 can become the exact epoch value for 2026-12-28 00:00:00 UTC.

That made the inclusive upper bound admit a heartbeat from the next calendar day. Merely switching `.to_i` to `.to_f` does not fix this: the float conversion itself can round the endpoint upward.

### Local fix

For a supplied `to` date, the filter now uses the start of the following day as an exclusive upper bound (`time >= start AND time < next_day_start`). The upper bound is an exactly representable whole-second epoch value. When `to` is absent, the existing far-future inclusive bound is retained.

### Regression coverage

`HeartbeatTest` now creates two heartbeats around the boundary:

- 2026-12-27 23:59:59.5 UTC — must be included.
- 2026-12-28 00:00:00 UTC — must be excluded.

The complete heartbeat model test file passed locally after the fix: 15 tests, 66 assertions, zero failures or errors.

## Scope and safety

This was investigated and tested in the local Docker development environment on THINKCOCO. No production database or remote environment was accessed. The change is uncommitted and has not been pushed.

## Next checks

- Verify custom date filters around DST transitions in representative user timezones.
- Check API timestamp parsing and inclusive/exclusive boundaries for `from`/`to` parameters.
- Run the complete regression suite after the date-boundary change and resolve any unrelated/flaky test failures before committing.

## Confirmed finding: public summary API truncated its inclusive end before an exclusive query

The public `/api/summary` controller passed `date_range.end.to_i` to `WakatimeService`. The service correctly treats its `end_date` argument as an exclusive upper bound (`time < end_date`), but the controller supplied the integer-truncated end of the selected day. This cut off the final second, including fractional timestamps in that second.

### Local fix

The controller now advances the inclusive end-of-day value by one second before integer conversion, producing the next midnight as the service's exclusive upper bound. The response's public `to` field remains the previous inclusive `23:59:59Z` representation, so the response shape and established API expectation are unchanged.

### Regression coverage

The API test creates two heartbeats 60 seconds apart, with the second at `23:59:59.5 UTC`. A one-day summary must include the full 60 seconds while still returning `2026-12-27T23:59:59Z` as its displayed `to` value. The API summary test file passed: 2 tests, 9 assertions, zero failures or errors.

This fix is scoped to `/api/summary`. Other `WakatimeService` callers that pass end-of-day values need a separate call-site audit before changing shared timestamp conversion semantics.

A second custom-date regression test also covers the 2026 spring-forward transition in `America/New_York`. It verifies that the final fractional second of the local calendar day is included and the following local midnight is excluded. The combined heartbeat/API boundary suite passed: 18 tests, 79 assertions, zero failures or errors.

## Confirmed finding: API v1 user stats default end timestamp also lost the last second

A separate `Api::V1::StatsController#user_stats` path defaulted `end_date` to `Date.today.end_of_day`. `WakatimeService` converts `Time` values to integer Unix seconds and then applies an exclusive `< end_date` predicate. The default therefore became `23:59:59` and excluded the final second of the current day.

The `user_stats` default now uses the next local midnight as its exclusive boundary. Explicit `end_date` parameters retain their existing parsing semantics; the separate `user_spans` endpoint was not changed because it uses an inclusive range and needs its own boundary review.

A regression test with two heartbeats 60 seconds apart, the second at `23:59:59.5 UTC`, confirms the default stats response includes all 60 seconds. The API v1 stats test file passed: 20 tests, 31 assertions, zero failures or errors.

## Confirmed finding: API v1 heartbeat spans included the following day's midnight

The default `/api/v1/users/:user/heartbeats/spans` end date was `Date.today.end_of_day`, and the controller converted it to a float for an inclusive range. At current epoch magnitudes, that float rounds to the next midnight, so a heartbeat exactly at the start of tomorrow could leak into today's spans.

### Reproduction and fix

A regression test was first run against the unfixed code and failed as expected: the returned span ended at `2026-12-28T00:00:00Z` instead of the final heartbeat at `2026-12-27T23:59:59.5Z`.

The default now uses `Time.current.tomorrow.beginning_of_day` and applies it as an exclusive SQL upper bound. Explicit `end_date` values retain the existing inclusive range behavior. The full API v1 stats controller test file then passed: 21 tests, 34 assertions, zero failures or errors.

## Confirmed finding: authenticated daily-hours API truncated the end date to whole seconds

`/api/v1/authenticated/hours` converted `end_date.end_of_day` to an integer Unix timestamp and used an inclusive range. This set the upper bound to exactly `23:59:59`, excluding heartbeats later in that final second. A regression test with two heartbeats 60 seconds apart (the latter at `23:59:59.5`) reproduced the bug: the unfixed endpoint returned 0 seconds instead of 60.

The query now uses a half-open interval from the selected start date's local midnight through (but excluding) the local midnight after the selected end date. This includes all fractional timestamps on the requested end date and correctly handles calendar-day length across DST changes. The authenticated API controller test file passed: 8 tests, 35 assertions, zero failures or errors.

## Confirmed finding: personal heartbeat listing included next midnight by default

`/api/v1/my/heartbeats` defaulted `end_time` to `Time.current.end_of_day`, converted it to a float, and used an inclusive `<=` comparison. The float representation rounded to the next midnight, causing a heartbeat at exactly tomorrow's 00:00:00 to appear in today's default listing. A regression test reproduced the leak before the fix.

The default query now uses the next local midnight as an exclusive upper bound. The response's `end_time` remains the original end-of-day value, and explicitly supplied `end_time` parameters retain their inclusive comparison semantics. The personal heartbeat controller test file passed: 8 tests, 13 assertions, zero failures or errors.

## Confirmed finding: legacy Hackatime last-7-days endpoint returned eight calendar days and truncated fractional final-second activity

`/api/hackatime/v1/users/current/stats/last_7_days` computed its start with `(Time.current - 7.days).beginning_of_day`, which includes today plus seven prior calendar dates (eight dates total). It also queried an inclusive integer range using `start_time.to_i..end_time.to_i`, dropping heartbeat timestamps after the integer second at the end of the current day.

A regression test fixed time at 2026-12-27 UTC and created heartbeats at 23:58:59.5, 23:59:59.5, and the next midnight. Before the fix, the endpoint reported a start date of 2026-12-20 instead of 2026-12-21; after asserting duration first, it also reproduced `total_seconds: 0` instead of 60.

The endpoint now starts at the beginning of the sixth prior day (seven calendar dates including today) and queries a half-open interval ending at the next local midnight. The response continues to expose the existing end-of-day timestamp. The focused regression test passed: 1 test, 3 assertions, zero failures or errors.

## Confirmed finding: admin heartbeat date filters dropped fractional timestamps at day end

The shared `DateParsing#parse_ts` converted date-only end boundaries to integer epoch seconds (`end_of_day.to_i`). The admin heartbeat list and distinct-value endpoints use `apply_time_range`, so records later than `23:59:59` were excluded. The admin user-stats endpoint had the same issue by converting its date range to integer bounds before querying.

A regression test created two heartbeats at `23:58:59.5` and `23:59:59.5` on 2026-12-27. The admin heartbeat endpoint initially omitted the final heartbeat. Date-only boundaries now retain floating-point precision (`beginning_of_day.to_f` / `end_of_day.to_f`), and the admin user-stats query also preserves float bounds. The focused test now verifies both the heartbeat listing and the daily total (60 seconds): 1 test, 5 assertions, zero failures or errors.

## Confirmed finding: programming-goal progress omitted final fractional-second activity

`ProgrammingGoalsProgressService#tracked_seconds_for_goal` converted the period's start and end timestamps to integers before querying. For day, week, and month goals, this could exclude heartbeats occurring in the final fractional second of the period. A regression test with two heartbeats at 23:59:58.5 and 23:59:59.5 reproduced the issue: expected one tracked second, got zero.

The query now preserves the full floating-point boundaries from the period window. The complete programming-goals service test file passed: 7 tests, 10 assertions, zero failures or errors.

## Same-second events and fractional attribution consistency

A focused regression test now creates four distinct AI telemetry heartbeats: two different events at the exact same timestamp, followed by two events 0.5 seconds apart. All four records remain persisted and ordered deterministically by `(time, id)`. The identical-time pair contributes zero duration between them; the two later half-second gaps contribute one rounded second overall.

The test compares the same data through the ungrouped total, grouped project duration, `project_time_breakdown`, and language attribution. All now reconcile to one second. Import deduplication remains based on normalized `fields_hash`, while direct ingest intentionally preserves distinct telemetry fields at the same timestamp; identical time alone is not a duplicate identity.

### Rounding-order defect found and corrected

The language attribution query previously ordered buckets alphabetically before cumulative half-even rounding. With two languages each owning a 0.5-second interval, the one rounded second was assigned to whichever language sorted last alphabetically, not the one that appeared last in the event timeline. The regression test reproduced this: the original output assigned the second to Ruby even though Python owned the later interval.

The query now orders buckets by their earliest positive-duration contribution, then by bucket as a stable tie-breaker. Cumulative half-even rounding still guarantees that the integer bucket totals sum to the rounded overall total, but the rounding remainder follows chronological contribution order rather than language/project spelling. The focused regression now passes with Python receiving the rounded second. PostgreSQL float-to-integer conversion was also checked directly: it uses half-even behavior, matching Ruby's explicit `round(half: :even)` policy.

## Interleaved project streams and non-additive project totals

A deterministic four-heartbeat sequence reproduces independent per-project time attribution:

- Alpha at T+0 and T+60 seconds
- Beta at T+30 and T+90 seconds

The user's global chronological timeline contains 90 seconds of capped activity (three 30-second gaps). Each project independently sees a 60-second gap between its own heartbeats, so project rollups report Alpha=60 and Beta=60, or 120 combined project-seconds. This is not a double-counting defect in the global total: it is the consequence of independently attributing project streams, which can represent overlapping active sessions.

The same behavior is present in both the live dashboard query and persisted rollups. `DashboardData::Snapshots.project_grouped_durations` uses `group(:project).duration_seconds`; `project_rollups_snapshot` uses `LAG(time) OVER (PARTITION BY grouped_time ...)`; and the project timeline chart stacks the per-project weekly values. The chart tooltip labels the sum of its project series simply `total`, which could be mistaken for the user's globally tracked total. No arithmetic behavior was changed because project-specific time is a distinct metric from globally sequential time.

Regression coverage now locks this distinction at both the Heartbeat model and dashboard rollup layers: global total 90 seconds, Alpha 60, Beta 60, combined project time 120. A follow-up UX improvement worth considering is renaming the chart tooltip's `total` to `combined project time` (and making the distinction explicit near Project Durations), rather than silently changing the underlying project attribution model.

## Activity graphs drop intervals crossing local midnight and week boundaries

A second boundary case is now reproduced in the dashboard snapshots. With a UTC user and two heartbeats for the same project at Sunday 23:59:30 and Monday 00:00:30, the ordinary project total correctly reports 60 seconds. However, both weekly project implementations report zero across the two weeks, and the one-pass dashboard activity graph also reports zero across the two local dates.

The causes are explicit guards in the SQL:

- `project_rollups_snapshot` sets `weekly_diff` to zero when `previous_week IS DISTINCT FROM week_group`.
- The fallback `weekly_project_stats` partitions its `LAG` window by both project and week, so the first heartbeat in each week has no predecessor.
- `attributed_dashboard_snapshot` sets `activity_duration` to zero when `previous_local_date IS DISTINCT FROM local_date`.

This means 60 seconds are present in the user's overall/project totals but disappear from the weekly project timeline and daily activity graph when the only interval straddles those boundaries. The behavior is reproducible in both the optimized rollup snapshot and the fallback weekly query. Regression coverage records the discrepancy without changing production behavior.

This needs a product/semantics decision before repair: should a gap be assigned wholly to the date/week of the heartbeat that closes it (matching the current global duration model), split proportionally at the calendar boundary, or intentionally excluded from per-period graphs? The first option is simplest and matches other gap-attribution code; splitting is more temporally precise but changes the meaning of the charts. Until that contract is settled, the code is left unchanged.

## Resolution: attribute cross-calendar intervals to the closing heartbeat's local date/week

Decision: a capped heartbeat interval is credited wholly to the local calendar day and week of the heartbeat that closes the interval. This matches the existing global sequential duration model, avoids dropping elapsed time, and keeps the chart's per-period buckets additive with the same close-event attribution rule. Intervals remain capped by the existing heartbeat timeout; no interval is split across calendar boundaries.

Implementation in `DashboardData::Snapshots`:

- The activity graph no longer zeroes an interval merely because its previous heartbeat belongs to another local date. The interval is grouped under the closing heartbeat's local date.
- The optimized weekly project rollup no longer suppresses a duration when `previous_week` differs from the closing heartbeat's week. The interval is grouped under the closing heartbeat's week.
- The fallback `weekly_project_stats` query now computes `LAG(time)` per project across weeks, rather than partitioning by project and week, and groups the resulting interval under the closing heartbeat's week.
- The project timeline tooltip now says `combined project time`, clarifying that independently attributed project streams can overlap and their sum is not the user's global tracked time.

Regression tests verify UTC midnight/week transitions, a non-UTC America/Los_Angeles local midnight/week transition, the America/New_York spring-forward transition, and the fall-back repeated-hour transition. In all cases the expected 60 elapsed seconds are retained and assigned to the closing heartbeat's local date/week. Focused boundary tests passed: 4 tests, 18 assertions, zero failures/errors.

## Consistency follow-through: daily fallback and today's duration

The full suite exposed two additional consumers of the same interval-attribution contract. The fallback `Heartbeat#daily_durations` had grouped rows by local date before computing `LAG`, and `today_stats_snapshot` computed its predecessor only inside today's filtered rows. Both have now been changed to calculate the chronological predecessor across the complete valid heartbeat scope first, then filter/group by the local date of the closing heartbeat. This keeps the activity graph fallback, optimized dashboard snapshot, and today's duration card consistent with the same close-heartbeat attribution rule.

Existing fixture expectations were updated where they intentionally relied on discarding a capped interval across midnight/week boundaries. The timeout cap remains in force, so a long gap contributes at most the existing timeout to the closing day/week; the change does not count unbounded idle time.

The fallback queries were also bounded for performance: the daily graph fetches only in-range heartbeats plus the single immediately preceding valid heartbeat; today's stats likewise fetch today's valid rows plus one predecessor before local midnight. This preserves close-heartbeat attribution without scanning the user's entire history just to render a bounded daily view.
