# Dashboard rollup performance investigation

## Scope and safety

This investigation and its synthetic benchmarks ran only against the local Docker development database `app_development` on THINKCOCO, using PostgreSQL 18.7. No production database or remote environment was accessed.

Synthetic heartbeat rows were inserted inside database transactions and rolled back after each benchmark. The final 1m multi-user runs temporarily grew the local heartbeat relation to about 3,809 MB (3,495 MB of indexes). A local-only `VACUUM (FULL, ANALYZE) heartbeats` reclaimed the allocated pages: the relation returned to 520 kB total (24 kB heap, 488 kB indexes), and all 92 original heartbeat rows remained intact.

## Changes

The refresh previously ran separate chronological window aggregations for language, editor, operating system, and category. It also separately queried the same global timeline for total time, heartbeat count, maximum heartbeat time, and coding rhythm.

The new `DashboardData::Snapshots.attributed_dashboard_snapshot` calculates those values from one ordered timeline using `LAG(time)` and PostgreSQL `GROUPING SETS`. It returns:

- The four global grouped dimensions.
- Total attributed seconds, heartbeat count, and maximum heartbeat timestamp.
- Coding-rhythm weekday/hour buckets.
- The daily activity graph.

Daily activity uses the same chronological LAG values but resets the attributed gap when the local calendar date changes or the previous heartbeat falls before the activity graph's 365-day start boundary. This preserves the prior per-day duration semantics while removing another full-history query from rollup refreshes.

Project durations and project details also shared the same per-project window. The new `project_rollups_snapshot` returns both from one query, preserving nil/blank-project behavior for the dashboard's existing callers. The same project-partitioned timeline now also produces the last 12 weeks of project statistics, replacing another separate weekly aggregation query.

The live unfiltered aggregate fallback now reuses the combined global snapshot and project/weekly snapshot as well.

## Synthetic benchmark results

Each run used one local user with the indicated number of synthetic heartbeats, spread across 40 projects and several language/editor/OS/category values. Refresh duration and SQL timings are one-run measurements, not statistically controlled service-level guarantees.

| Dataset | Before consolidation | After global aggregation | After activity graph merge | After weekly merge |
|---|---:|---:|---:|---:|
| 100,000 rows — refresh wall time | 1.46 s | 1.08 s | 0.829 s | 0.832 s |
| 100,000 rows — SELECT count | 22 | 13 | 12 | 11 |
| 100,000 rows — SQL execution time | 1.168 s | 0.801 s | 0.584 s | 0.498 s |
| 1,000,000 rows — refresh wall time | 5.82 s | 3.71 s | not yet measured | not yet measured |
| 1,000,000 rows — SELECT count | 17 | 13 | not yet measured | not yet measured |
| 1,000,000 rows — SQL execution time | 5.477 s | 3.473 s | not yet measured | not yet measured |

The 1-million-row global-aggregation comparison showed approximately 36% lower refresh wall time and 37% lower aggregate SQL execution time, with four fewer SELECT statements. The activity-graph consolidation removed one more SELECT. The weekly project consolidation removed another: at 100k rows, SELECT count fell from 12 to 11 and aggregate SELECT time fell from 0.584 s to 0.498 s. Wall time was essentially unchanged (0.829 s versus 0.832 s), within the noise expected from individual runs. These are directional measurements, not controlled repeated benchmarks.

A separate 1m multi-user benchmark used 10 users with 100k heartbeats each and refreshed the 100k-heartbeat target user. With the default 4MB work_mem, refresh took 0.872 s, 11 SELECTs, and 517 ms aggregate SELECT time. A diagnostic 16MB work_mem run took 0.705 s and 458 ms aggregate SELECT time; that first comparison also benefited from warmer cache.

A controlled same-transaction sequence warmed the dataset, then measured 4MB, 16MB, and 4MB again: wall times were 0.533 s, 0.504 s, and 0.524 s; aggregate SELECT times were 474 ms, 440 ms, and 468 ms. The 16MB run was about 4.6% faster in wall time and 6.7% faster in aggregate SELECT time than the average of the two 4MB runs. These are local single-refresh measurements, not concurrency or production guarantees.

A five-way concurrent benchmark used five independent users with 100k heartbeats each (500k total). All 15 refreshes across three rounds completed successfully. The measured 4MB cold-cache round took 1.062 s wall time and 2.606 s aggregate SELECT time; the 16MB round took 0.655 s and 2.294 s; the final warmed 4MB round took 0.648 s and 2.394 s. The warmed 4MB and 16MB wall times were effectively the same (16MB was slightly slower). PostgreSQL reported zero temporary-file writes in all three rounds.

A second benchmark increased concurrency to 10 users, each with 50k heartbeats (500k total), using a 10-connection Rails pool. All 30 refreshes across three rounds completed successfully. The 4MB cold-cache round took 1.117 s wall time and 3.385 s aggregate SELECT time; 16MB took 0.658 s and 2.897 s; warmed 4MB took 0.600 s and 3.292 s. The 16MB round was slower than warmed 4MB in wall time despite lower summed SQL time. PostgreSQL again reported zero temporary-file writes. A Docker memory sample collected after seeding and during the refresh rounds peaked at 240.5 MiB across 30 samples; the sample window began before the first round, so this is a measured container peak for the post-seed test window, not a per-query memory allocation.

Together, the five- and ten-way tests show no reliable wall-time benefit from raising work_mem to 16MB for these concurrent workloads. Keep the production setting unchanged. The earlier full-run Docker sample that included seeding peaked at 532.8 MiB and should not be compared directly with the post-seed sample.

The final 100k weekly-merge run sampled process RSS during refresh: 215.3 MB before, 215.8 MB peak, and 215.8 MB after. The 1m multi-user controlled run stayed around 223 MB. These measurements cover the refresh phase, not synthetic data insertion.

## Query-plan findings

The 1-million-row single-user `EXPLAIN (ANALYZE, BUFFERS)` for the combined global aggregation took approximately 2.145 seconds when run independently after the refresh. PostgreSQL used a parallel sequential scan followed by a window operation and external merge sorting, with roughly 63 MB of sort data and substantial temporary-file reads/writes.

A multi-user diagnostic used 500k synthetic heartbeats across 10 users (50k for the target user). The global aggregation took 109.5 ms with the default planner and used a 2.6 MB external sort. Disabling sorts as a diagnostic changed the path to an ordered index scan plus incremental sort and measured 100.6 ms, but caused far more index-page reads. This is not a compelling reason to force the plan.

At 1m total rows across 10 users (100k for the target user), the default global plan took 235 ms and externally sorted about 5.2 MB. The project+weekly plan took 317 ms and used two external sorts (about 6 MB and 8 MB), with additional temporary-file I/O.

With session-local `work_mem = 16MB`, both plans used in-memory quicksorts instead: the global plan measured 214 ms and the project+weekly plan 267 ms. The same-dataset repeated refresh comparison showed about 4.6% lower wall time and 6.7% lower aggregate SELECT time at 16MB versus the average of two 4MB runs.

The single-refresh plan comparison suggested that 16MB can avoid external sorts on the 1m-row plans, but neither the five-way nor ten-way concurrent benchmark showed a meaningful wall-time improvement over warmed 4MB; both reported no temporary-file writes at either setting. Because `work_mem` is per sort operation and concurrent refreshes can multiply memory use, keep the production setting unchanged. A production recommendation would still require representative workload distributions, sustained concurrency, and database memory limits.

The earlier 50k project-query diagnostic took 84 ms with the default planner; a sort-disabled path measured about 55 ms but read substantially more index pages. The candidate non-null-project split did not persuade the default planner to use the larger partial covering index. No index change is justified yet.

No index was added or removed. The local database already has many overlapping heartbeat indexes. Index changes need plans and measurements from representative multi-user workloads before they are justified.

## Next investigations

1. Test skewed multi-user distributions (one very large user among many small users) to understand when the ordered heartbeat indexes become worthwhile.
2. Capture query-phase memory separately from data seeding on a representative high-cardinality dataset.
3. Run a 10-million-row benchmark only in a dedicated disposable database/volume with an explicit storage and runtime budget. It was not run against the shared local development database.

## Verification

The regression suite covers equality with the previous dimension and weekly calculations, total seconds, heartbeat count, maximum timestamp, coding rhythm, activity graph day boundaries and DST, one-query aggregation contracts, dirty-generation preservation, and same-user advisory-lock serialization.

- Focused dashboard/heartbeat/controller/project stats regression set: 186 tests, 775 assertions, no failures or errors.
- RuboCop: 23 files inspected, no offenses.
- `git diff --check`: passed.
- Migration `20261227180000`: applied in the local development database.


## Skewed multi-user workload investigation

A local-only synthetic benchmark compared a skewed distribution with a large target user and many small users. It ran against the Docker development database on PostgreSQL 18.7. No production database or remote environment was accessed.

### Workload

- 100,000 synthetic heartbeats across 81 existing local development users.
- Skewed distribution: 50,000 rows for one target user and 625 rows for each of 80 smaller users.
- Heartbeats were distributed across 40 projects, four languages, three editors and three operating systems.
- The benchmark used the existing heartbeat schema and dashboard snapshot methods. Synthetic rows were inserted inside a transaction and rolled back after measurement.
- 92 pre-existing local heartbeat rows remained intact.

### Query-plan findings

The planner estimates were close to actual visible row counts:

| Target | Estimated timeline rows | Actual timeline rows |
|---|---:|---:|
| Large user | 50,349 | 50,092 |
| Small user | 636 | 625 |

The large user's global snapshot used a bitmap scan through `index_heartbeats_on_user_id_and_project`; the small user's snapshot used an index scan through `index_heartbeats_on_user_id`. The plans did not show a material cardinality-estimation problem for this distribution.

At the default 4MB `work_mem`, the 50k-row global timeline sort spilled about 2.5 MB to disk. The project rollup's 50k-row sort spilled about 3.3 MB. The small-user sorts remained in memory.

### Session-local work_mem comparison

The large user's queries were measured in a 4MB, 16MB, 4MB sequence to reduce the risk of treating cache warm-up as a configuration improvement.

| Query | 4MB first | 16MB | 4MB repeat |
|---|---:|---:|---:|
| Global snapshot EXPLAIN execution | 76.96 ms | 79.93 ms | 78.04 ms |
| Project snapshot EXPLAIN execution | 101.13 ms | 99.73 ms | 104.46 ms |

At 16MB, the large-user sorts changed from external merge to in-memory quicksort. However, the measured execution times did not show a meaningful or repeatable improvement. The ordinary three-run averages varied between rounds and are not treated as controlled service-level measurements.

The small user's sorts remained in memory at both settings, with sub-millisecond to low-millisecond EXPLAIN execution times.

### Conclusion

- Skewed user sizes did not cause a material row-estimation error in this 100k-row synthetic workload.
- Large-user snapshots can spill intermediate sorts at 4MB, while small-user snapshots do not.
- Raising `work_mem` to 16MB removed those spills but did not produce a repeatable execution-time improvement.
- Do not change the production `work_mem` setting based on this evidence.
- Do not add another heartbeat index yet. The planner already selected user-specific indexes, and this experiment did not demonstrate that a new index would improve end-to-end refresh time.

These are local synthetic observations, not production guarantees. A larger or more representative dataset may behave differently.

### Cleanup

The synthetic transaction was rolled back. The local heartbeat count returned to 92, and `VACUUM (FULL, ANALYZE) heartbeats` restored the development database to approximately 15 MB. No source-code changes were made for this investigation.
