<script lang="ts">
  import { Link } from "@inertiajs/svelte";
  import CountryFlag from "../../../components/CountryFlag.svelte";
  import StreakIcon from "../../../layouts/app/StreakIcon.svelte";
  import type { LeaderboardEntry, LeaderboardExtraCell } from "../../../types";
  import {
    secondsToDetailedDisplay,
    rankDisplay,
    streakTheme,
    streakLabel,
  } from "../utils";

  let {
    entry,
    rank,
    can_view_telescreen,
    extraCell,
  }: {
    entry: LeaderboardEntry;
    rank: number;
    can_view_telescreen: boolean;
    extraCell?: LeaderboardExtraCell;
  } = $props();

  const extraCellTones = {
    good: "text-green",
    warn: "text-yellow",
    bad: "text-red",
    muted: "text-muted",
  };

  const theme = $derived(streakTheme(entry.streak_count));
</script>

<div
  role="listitem"
  class="group relative flex items-center p-2 sm:p-3 hover:bg-dark transition-colors duration-200 gap-2 sm:gap-0 border-b border-gray-800 {entry
    .user.profile_path
    ? 'cursor-pointer'
    : ''} {entry.is_current_user ? 'bg-dark border-l-4 border-l-primary' : ''}"
>
  {#if entry.user.profile_path}
    <Link
      href={entry.user.profile_path}
      aria-label={`View ${entry.user.display_name}'s profile`}
      class="absolute inset-0 z-10 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/60"
    ></Link>
  {/if}

  <div class="w-8 sm:w-12 shrink-0 text-center font-medium text-muted">
    {#if rank <= 2}
      <span class="text-xl sm:text-2xl">{rankDisplay(rank)}</span>
    {:else}
      <span class="text-base sm:text-lg">{rank + 1}</span>
    {/if}
  </div>

  <div class="flex-1 mx-1 sm:mx-4 min-w-0">
    <div class="flex items-center gap-2">
      <div class="user-info flex items-center gap-2 min-w-0">
        {#if entry.user.avatar_url}
          <img
            src={entry.user.avatar_url}
            alt="{entry.user.display_name}'s avatar"
            class="w-8 h-8 rounded-full aspect-square border border-surface-200 shrink-0"
            loading="lazy"
          />
        {/if}
        <span class="inline-flex items-center gap-1 min-w-0">
          {#if entry.user.profile_path}
            <Link
              href={entry.user.profile_path}
              class="relative z-20 text-blue hover:underline truncate"
            >
              {entry.user.display_name}
            </Link>
          {:else}
            <span class="truncate">{entry.user.display_name}</span>
          {/if}
        </span>
        {#if can_view_telescreen}
          <a
            href={`https://telescreen.hackclub.com/workbench/hackatime/overview?u=${entry.user_id}`}
            target="_blank"
            rel="noopener noreferrer"
            aria-label={`View ${entry.user.display_name} on Telescreen`}
            class="admin-tool relative z-20 shrink-0 p-0.5 hover:opacity-80"
            title="View on Telescreen">🔭</a
          >
        {/if}
        {#if entry.user.country_code}
          <CountryFlag
            countryCode={entry.user.country_code}
            class="inline-block w-5 h-5 align-middle shrink-0"
          />
        {/if}
      </div>

      {#if entry.streak_count > 0}
        <div
          class="inline-flex items-center gap-1 transition-all duration-200 {theme.hbg} group shrink-0"
          title={`${streakLabel(entry.streak_count)} day streak`}
        >
          <StreakIcon size={16} class={theme.ic} />
          <span
            class="text-md font-semibold {theme.tc} transition-colors duration-200"
          >
            {streakLabel(entry.streak_count)}
          </span>
        </div>
      {/if}
    </div>
    {#if entry.active_project}
      <div class="text-xs italic text-muted truncate mt-0.5 ml-10">
        working on
        <a
          href={entry.active_project.repo_url}
          target="_blank"
          rel="noopener noreferrer"
          class="relative z-20 text-accent hover:text-cyan transition-colors"
        >
          {entry.active_project.name}
        </a>
      </div>
    {/if}
  </div>

  <div
    class="flex shrink-0 flex-col items-end gap-1 sm:flex-row sm:items-center sm:gap-3"
  >
    {#if extraCell}
      <div
        role="img"
        aria-label={extraCell.title}
        title={extraCell.title}
        class="relative z-20 grid size-8 sm:size-9 shrink-0 place-items-center {extraCellTones[
          extraCell.tone
        ]}"
      >
        <svg
          viewBox="0 0 36 36"
          fill="none"
          stroke="currentColor"
          stroke-width="3"
          class="absolute inset-0 -rotate-90"
          aria-hidden="true"
        >
          <circle cx="18" cy="18" r="16" class="opacity-20" />
          {#if extraCell.value}
            <circle
              cx="18"
              cy="18"
              r="16"
              pathLength="100"
              stroke-dasharray="{extraCell.value * 100} 100"
              stroke-linecap="round"
            />
          {/if}
        </svg>
        <span
          class="font-apple-system text-xs font-semibold tabular-nums text-surface-content"
          >{extraCell.text}</span
        >
      </div>
    {/if}
    <div
      class="shrink-0 font-mono text-xs sm:min-w-24 sm:text-right sm:text-sm text-surface-content font-medium whitespace-nowrap"
    >
      {secondsToDetailedDisplay(entry.total_seconds)}
    </div>
  </div>
</div>
