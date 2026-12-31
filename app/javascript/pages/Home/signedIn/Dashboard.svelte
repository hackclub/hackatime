<script lang="ts">
  import { secondsToDisplay } from "./utils";
  import StatCard from "./StatCard.svelte";
  import HorizontalBarList from "./HorizontalBarList.svelte";
  import PieChart from "./PieChart.svelte";
  import ProjectTimelineChart from "./ProjectTimelineChart.svelte";
  import CodingRhythm from "./CodingRhythm.svelte";
  import CodingTimeCard from "./CodingTimeCard.svelte";
  import AiCodingMeter from "./AiCodingMeter.svelte";
  import IntervalSelect from "./IntervalSelect.svelte";
  import MultiSelect from "./MultiSelect.svelte";
  import GoalsProgressCard from "./GoalsProgressCard.svelte";
  import type {
    FilterableDashboardData,
    ProgrammingGoalProgress,
  } from "../../../types/index";

  // Profiles pass only some of the fields.
  type DashboardData = Partial<FilterableDashboardData>;

  let {
    data,
    programmingGoalsProgress = [],
    onFiltersChange,
    showFilters = true,
    showGoals = true,
    activityGraph,
  }: {
    data: DashboardData;
    programmingGoalsProgress?: ProgrammingGoalProgress[];
    onFiltersChange?: (search: string) => void;
    showFilters?: boolean;
    showGoals?: boolean;
    activityGraph?: {
      start_date: string;
      end_date: string;
      duration_by_date: Record<string, number>;
      busiest_day_seconds: number;
      timezone_label: string;
    };
  } = $props();

  const langStats = $derived(data.language_stats || {});
  const editorStats = $derived(data.editor_stats || {});
  const osStats = $derived(data.operating_system_stats || {});
  const projectEntries = $derived(Object.entries(data.project_durations || {}));
  const weeklyStats = $derived(data.weekly_project_stats || {});

  const capitalize = (s: string) =>
    s ? s.charAt(0).toUpperCase() + s.slice(1) : "";

  function applyFilters(overrides: Record<string, string>) {
    const current = new URL(window.location.href);
    for (const [k, v] of Object.entries(overrides)) {
      if (v) current.searchParams.set(k, v);
      else current.searchParams.delete(k);
    }
    onFiltersChange?.(current.search);
  }

  const onIntervalChange = (interval: string, from: string, to: string) =>
    from || to
      ? applyFilters({ interval: "custom", from, to })
      : applyFilters({ interval, from: "", to: "" });

  const onFilterChange = (param: string, selected: string[]) =>
    applyFilters({ [param]: selected.join(",") });

  const FILTERS = [
    { label: "Project", param: "project" },
    { label: "Language", param: "language" },
    { label: "OS", param: "operating_system" },
    { label: "Editor", param: "editor" },
    { label: "Category", param: "category" },
  ] as const;

  // singularKey is true when the filter selects exactly one value, so the top
  // value is obvious.
  const TOP_STATS = [
    {
      label: "Top Project",
      key: "top_project",
      singularKey: "singular_project",
      fallback: "None",
    },
    {
      label: "Top Language",
      key: "top_language",
      singularKey: "singular_language",
      fallback: "Unknown",
    },
    {
      label: "Top OS",
      key: "top_operating_system",
      singularKey: "singular_operating_system",
      fallback: "Unknown",
    },
    {
      label: "Top Editor",
      key: "top_editor",
      singularKey: "singular_editor",
      fallback: "Unknown",
    },
    {
      label: "Top Category",
      key: "top_category",
      singularKey: "singular_category",
      fallback: "Unknown",
    },
  ] as const;

  function topStatValue({ key, fallback }: (typeof TOP_STATS)[number]) {
    const value = data[key];
    if (key !== "top_category") return value || fallback;
    if (value === "ai coding") return "AI Coding";
    return capitalize(value ?? "") || fallback;
  }
</script>

<div class="flex w-full min-w-0 flex-col gap-6">
  {#if showFilters}
    <div
      class="mb-2 grid min-w-0 grid-cols-2 gap-3 sm:grid-cols-3 xl:grid-cols-6"
    >
      <IntervalSelect
        selected={data.selected_interval || ""}
        from={data.selected_from || ""}
        to={data.selected_to || ""}
        onchange={onIntervalChange}
      />
      {#each FILTERS as { label, param }}
        <MultiSelect
          {label}
          values={data[param] || []}
          selected={data[`selected_${param}`] || []}
          onchange={(s) => onFilterChange(param, s)}
        />
      {/each}
    </div>
  {/if}

  {#if showGoals}
    <GoalsProgressCard goals={programmingGoalsProgress} />
  {/if}

  <div class="grid min-w-0 grid-cols-2 gap-4 md:grid-cols-3 xl:grid-cols-6">
    <StatCard
      label="Total Time"
      value={secondsToDisplay(data.total_time)}
      highlight
    />
    {#each TOP_STATS as stat}
      <StatCard
        label={stat.label}
        value={topStatValue(stat)}
        subtitle={data[stat.singularKey] ? "obviously" : ""}
      />
    {/each}
  </div>

  <div class="grid grid-cols-1 lg:grid-cols-2 gap-4 w-full">
    {#if projectEntries.length > 1}
      <div class="lg:col-span-1">
        <HorizontalBarList
          title="Project Durations"
          entries={projectEntries}
          empty_message="No data yet."
          useLogScale
        />
      </div>
    {/if}

    {#if Object.keys(langStats).length > 0}
      <PieChart
        title="Languages"
        stats={langStats}
        colorMap={data.language_colors || {}}
      />
    {/if}

    {#if Object.keys(editorStats).length > 0}
      <PieChart title="Editors" stats={editorStats} />
    {/if}

    {#if Object.keys(osStats).length > 0}
      <PieChart title="Operating Systems" stats={osStats} />
    {/if}

    <div class="lg:col-span-2">
      <ProjectTimelineChart {weeklyStats} />
    </div>

    {#if data.coding_rhythm}
      <div class="lg:col-span-2">
        <CodingRhythm data={data.coding_rhythm} />
      </div>
    {/if}

    {#if activityGraph}
      <CodingTimeCard
        {activityGraph}
        periodAverage={data.coding_time_average}
      />
    {/if}
    {#if data.coding_category_stats}
      <AiCodingMeter stats={data.coding_category_stats} />
    {/if}
  </div>
</div>
