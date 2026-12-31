<script lang="ts">
  import { onMount } from "svelte";
  import { Deferred, Link, usePoll } from "@inertiajs/svelte";
  import { Icon, MagnifyingGlass } from "svelte-hero-icons";
  import Button from "../../components/Button.svelte";
  import Select from "../../components/Select.svelte";
  import Tabs from "./components/Tabs.svelte";
  import EntriesList from "./components/EntriesList.svelte";
  import type {
    LeaderboardMeta,
    LeaderboardCountry,
    LeaderboardEntriesPayload,
    LeaderboardExtraColumn,
  } from "../../types";
  import { timeAgo } from "./utils";
  import { settingsProfile } from "../../api";

  let {
    period_type,
    scope,
    country,
    leaderboard,
    is_logged_in,
    github_uid_blank,
    can_view_telescreen,
    lost_ai_time,
    entries,
    extra_column,
    page_title,
  }: {
    period_type: string;
    scope: string;
    country: LeaderboardCountry;
    leaderboard: LeaderboardMeta | null;
    is_logged_in: boolean;
    github_uid_blank: boolean;
    can_view_telescreen: boolean;
    lost_ai_time: boolean;
    entries?: LeaderboardEntriesPayload;
    extra_column?: LeaderboardExtraColumn | null;
    page_title: string;
  } = $props();

  const settingsPath = settingsProfile.my.path();
  let searchQuery = $state("");

  const aiNoticeKey = "leaderboard-ai-curve-notice-dismissed";
  let aiNoticeDismissed = $state(true);
  onMount(() => {
    aiNoticeDismissed = localStorage.getItem(aiNoticeKey) === "true";
  });

  function dismissAiNotice() {
    localStorage.setItem(aiNoticeKey, "true");
    aiNoticeDismissed = true;
  }

  const filteredEntries = $derived.by(() => {
    if (!entries?.entries) return [];
    const q = searchQuery.trim().toLowerCase();
    if (!q) return entries.entries;
    return entries.entries.filter((e) =>
      [
        e.user.display_name,
        e.user.profile_path,
        e.user.country_code,
        e.active_project?.name,
      ]
        .filter(Boolean)
        .join(" ")
        .toLowerCase()
        .includes(q),
    );
  });

  let sort = $state("rank");
  const sortedEntries = $derived.by(() => {
    if (!extra_column || sort === "rank") return filteredEntries;
    const { cells } = extra_column;
    const direction = sort === "highest" ? -1 : 1;
    return filteredEntries.toSorted((a, b) => {
      const x = cells[a.user_id]?.value ?? null;
      const y = cells[b.user_id]?.value ?? null;
      // People without a value go last in either direction.
      if (x === null || y === null) return +(x === null) - +(y === null);
      return (x - y) * direction;
    });
  });

  const extraColumnPoll = usePoll(
    10_000,
    { only: ["extra_column"] },
    { autoStart: false, mode: "rest" },
  );
  const refreshing = $derived(extra_column?.refreshing ?? false);
  $effect(() => {
    if (!refreshing) return;
    extraColumnPoll.start();
    return () => extraColumnPoll.stop();
  });

  const entryRank = $derived.by(() => {
    const map = new Map<number, number>();
    entries?.entries?.forEach((e, i) => map.set(e.user_id, i));
    return map;
  });

  const dateRangeText = $derived(
    leaderboard?.date_range_text ??
      (period_type === "last_7_days"
        ? (() => {
            const end = new Date();
            const start = new Date(end);
            start.setDate(start.getDate() - 6);
            return `${start.toLocaleDateString("en-US", { month: "long", day: "numeric" })} - ${end.toLocaleDateString("en-US", { month: "long", day: "numeric", year: "numeric" })}`;
          })()
        : "Last 24 hours"),
  );

  const periodLabel = $derived(
    period_type === "last_7_days" ? "last 7 days" : "last 24 hours",
  );
</script>

<svelte:head>
  <title>{page_title}</title>
</svelte:head>

<div>
  <div class="mb-6 sm:mb-8 space-y-4">
    <h1 class="text-2xl sm:text-3xl font-bold text-surface-content">
      Leaderboards
    </h1>

    <div class="flex flex-row items-center justify-between gap-3">
      <Tabs {period_type} {scope} {country} />
    </div>

    {#if is_logged_in && !country.available}
      <p class="text-xs text-muted">
        Set your country in
        <Link
          href={settingsPath}
          class="text-accent hover:text-cyan transition-colors">settings</Link
        >
        to unlock regional leaderboards.
      </p>
    {/if}

    {#if lost_ai_time && !aiNoticeDismissed}
      <div
        class="rounded-xl border border-surface-200 bg-elevated p-4 flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between"
      >
        <div>
          <p class="font-medium text-surface-content">
            Some of your AI time isn't counted
          </p>
          <p class="text-sm text-muted">
            AI coding counts at 90% for the first 3 hours each day, then less
            and less, up to 4.5 hours a day.
          </p>
        </div>
        <Button
          variant="surface"
          size="sm"
          class="w-full sm:w-fit shrink-0"
          onclick={dismissAiNotice}
        >
          Dismiss
        </Button>
      </div>
    {/if}

    <div
      class="text-muted text-sm flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between"
    >
      <div class="flex flex-wrap items-center gap-x-2 gap-y-1">
        {dateRangeText}
        {#if leaderboard?.finished_generating && leaderboard?.updated_at}
          <span class="italic"
            >• Updated {timeAgo(leaderboard.updated_at)}.</span
          >
        {/if}
        {#if extra_column?.note}
          <span>• {extra_column.note}</span>
        {/if}
      </div>

      {#if entries && entries.total > 0}
        <div class="flex flex-col gap-3 sm:flex-row sm:items-center">
          {#if extra_column}
            <div class="w-full sm:w-44 sm:shrink-0">
              <label for="leaderboard-sort" class="sr-only"
                >Sort leaderboard</label
              >
              <Select
                id="leaderboard-sort"
                bind:value={sort}
                items={[
                  { value: "rank", label: "Sort by rank" },
                  {
                    value: "highest",
                    label: `Highest ${extra_column.label}`,
                  },
                  { value: "lowest", label: `Lowest ${extra_column.label}` },
                ]}
              />
            </div>
          {/if}
          <div class="relative w-full sm:w-64 sm:shrink-0">
            <label for="leaderboard-search" class="sr-only"
              >Find a leaderboard user</label
            >
            <Icon
              src={MagnifyingGlass}
              size="16"
              class="absolute left-3 top-1/2 -translate-y-1/2 text-muted pointer-events-none"
            />
            <input
              id="leaderboard-search"
              type="search"
              bind:value={searchQuery}
              placeholder="Find user"
              class="h-9 w-full rounded-full border border-surface-200 bg-darkless pl-9 pr-3 text-sm text-surface-content placeholder:text-muted focus:border-primary/60 focus:outline-none focus:ring-2 focus:ring-primary/30 transition-colors"
            />
          </div>
        </div>
      {/if}
    </div>
  </div>

  <div class="bg-elevated rounded-xl border border-surface-200 overflow-hidden">
    {#if leaderboard}
      <Deferred data="entries">
        {#snippet fallback()}
          <div class="divide-y divide-gray-800">
            {#each Array(20) as _}
              <div class="flex items-center p-2 animate-pulse">
                <div class="w-12 h-6 bg-darkless rounded shrink-0"></div>
                <div class="w-8 h-8 bg-darkless rounded-full mx-4"></div>
                <div class="flex-1">
                  <div class="h-4 w-32 bg-darkless rounded"></div>
                </div>
                <div class="h-4 w-16 bg-darkless rounded shrink-0"></div>
              </div>
            {/each}
          </div>
        {/snippet}

        {#snippet children()}
          <EntriesList
            {entries}
            filteredEntries={sortedEntries}
            {entryRank}
            {searchQuery}
            {leaderboard}
            {github_uid_blank}
            {can_view_telescreen}
            {period_type}
            {extra_column}
          />
        {/snippet}
      </Deferred>
    {:else}
      <div class="py-16 text-center px-3">
        <h3 class="text-xl font-medium text-surface-content mb-2">
          Leaderboard is being generated...
        </h3>
        <p class="text-muted">
          Check back in a moment for {scope === "country" && country.name
            ? `${country.name} `
            : ""}{periodLabel} results!
        </p>
      </div>
    {/if}
  </div>
</div>
