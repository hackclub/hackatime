<script lang="ts">
  import type { LeaderboardExtraCell } from "../types";

  let {
    cell,
    class: className = "",
  }: { cell: LeaderboardExtraCell; class?: string } = $props();

  const tones = {
    good: "text-green",
    warn: "text-yellow",
    bad: "text-red",
    muted: "text-muted",
  };
</script>

<div
  role="img"
  aria-label={cell.title}
  title={cell.title}
  class="grid size-8 shrink-0 place-items-center sm:size-9 {tones[
    cell.tone
  ]} {className}"
>
  <svg
    viewBox="0 0 36 36"
    fill="none"
    stroke="currentColor"
    stroke-width="3"
    class="col-start-1 row-start-1 size-full -rotate-90"
    aria-hidden="true"
  >
    <circle cx="18" cy="18" r="16" class="opacity-20" />
    {#if cell.value}
      <circle
        cx="18"
        cy="18"
        r="16"
        pathLength="100"
        stroke-dasharray="{cell.value * 100} 100"
        stroke-linecap="round"
      />
    {/if}
  </svg>
  <span
    class="font-apple-system col-start-1 row-start-1 text-xs font-semibold tabular-nums text-surface-content"
    >{cell.text}</span
  >
</div>
