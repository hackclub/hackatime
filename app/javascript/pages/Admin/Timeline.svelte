<script lang="ts">
  import { untrack } from "svelte";
  import { Form, Link } from "@inertiajs/svelte";
  import AdminUserMention from "../../components/AdminUserMention.svelte";
  import Button from "../../components/Button.svelte";
  import TextInput from "../../components/TextInput.svelte";
  import { adminTimeline, users } from "../../api";
  import {
    TRUST_LEVELS,
    findTrustLevel,
    trustName,
    type TrustLevel,
  } from "./levels";

  type UserSummary = {
    id: number;
    display_name: string;
    avatar_url: string | null;
  };
  type Project = { name: string; repo_url: string | null };
  type Span = {
    start_epoch: number;
    end_epoch: number;
    title: string;
    projects: Project[];
    languages: string;
    time: string;
  };
  type Column = {
    user: UserSummary & {
      timezone: string;
      slack_url: string | null;
      github_url: string | null;
      trust_level: string;
      can_impersonate: boolean;
    };
    total: number;
    total_short: string;
    total_detailed: string;
    day_start_epoch: number;
    spans: Span[];
  };
  type Commit = {
    user_id: number;
    timestamp: number;
    github_url: string;
    additions: number | null;
    deletions: number | null;
  };

  let {
    current_user,
    selected_users,
    date,
    date_label,
    today,
    columns,
    commits,
  }: {
    current_user: UserSummary & { admin_level: string };
    selected_users: UserSummary[];
    date: string;
    date_label: string;
    today: string;
    columns: Column[];
    commits: Commit[];
  } = $props();

  // Grid layout, in pixels.
  const HOUR_LABEL_WIDTH = 80;
  const COLUMN_WIDTH = 186;
  const GUTTER = 4;
  const HEADER_HEIGHT = 120;
  const PIXELS_PER_HOUR = 128;
  // Header cards and spans leave this gap on each side of their column.
  const CARD_INSET = 2;
  const HEADER_CARD_HEIGHT = HEADER_HEIGHT - 8;
  const COMMIT_MARKER_OFFSET = COLUMN_WIDTH / 2;
  // Shorter spans would round to nothing on screen.
  const MIN_SPAN_HEIGHT = 0.5;
  // Shorter spans have no room for the separator between project names.
  const MIN_SEPARATOR_HEIGHT = 20;
  const PROJECT_NAME_LENGTH = 20;
  const HOUR_SECONDS = 3600;
  const DAY_SECONDS = 24 * HOUR_SECONDS;
  const COLORS = [
    "#7C3AED",
    "#10B981",
    "#3B82F6",
    "#F59E0B",
    "#EF4444",
    "#DB2777",
    "#6D28D9",
  ];

  // Timings, in milliseconds.
  const NOW_REFRESH_MS = 30_000;
  const SEARCH_DEBOUNCE_MS = 300;
  const RESULTS_CLOSE_DELAY_MS = 200;

  const columnLeft = (index: number) =>
    HOUR_LABEL_WIDTH + index * (COLUMN_WIDTH + GUTTER);
  const columnColor = (index: number) => COLORS[index % COLORS.length];
  const epochTop = (epoch: number, dayStartEpoch: number) =>
    HEADER_HEIGHT + ((epoch - dayStartEpoch) / HOUR_SECONDS) * PIXELS_PER_HOUR;
  const positionSpans = (column: Column) =>
    column.spans.flatMap((span) => {
      const start = Math.max(span.start_epoch, column.day_start_epoch);
      const end = Math.min(
        span.end_epoch,
        column.day_start_epoch + DAY_SECONDS,
      );
      const height =
        Math.round(((end - start) / HOUR_SECONDS) * PIXELS_PER_HOUR * 100) /
        100;
      if (height <= MIN_SPAN_HEIGHT) return [];
      return [
        {
          ...span,
          top: Math.round(epochTop(start, column.day_start_epoch)),
          height,
        },
      ];
    });
  const adjacentDate = (days: number) => {
    const value = new Date(`${date}T12:00:00Z`);
    value.setUTCDate(value.getUTCDate() + days);
    return value.toISOString().slice(0, 10);
  };

  // User search and the list of users to show.
  let selected = $state<UserSummary[]>(untrack(() => selected_users));
  let query = $state("");
  let results = $state<UserSummary[]>([]);
  let searching = $state(false);
  let searchError = $state(false);
  let showResults = $state(false);
  let searchSequence = 0;
  const selectedIds = $derived(selected.map((user) => user.id).join(","));
  const isSearchable = (value: string) =>
    value.length >= 2 || /^\d+$/.test(value);

  // The server sends a new list on every View and Prev/Next visit.
  $effect(() => {
    selected = selected_users;
  });
  $effect(() => {
    const value = query.trim();
    const sequence = ++searchSequence;
    if (!isSearchable(value)) {
      results = [];
      showResults = false;
      searching = false;
      return;
    }
    const timer = setTimeout(async () => {
      searching = true;
      searchError = false;
      try {
        const response = await fetch(
          adminTimeline.searchUsers.path({ query: { query: value } }),
        );
        if (!response.ok) throw new Error();
        if (sequence === searchSequence) {
          results = await response.json();
          showResults = true;
        }
      } catch {
        if (sequence === searchSequence) {
          searchError = true;
          showResults = true;
        }
      } finally {
        if (sequence === searchSequence) searching = false;
      }
    }, SEARCH_DEBOUNCE_MS);
    return () => clearTimeout(timer);
  });

  function selectUser(user: UserSummary) {
    if (!selected.some(({ id }) => id === user.id))
      selected = [...selected, user];
    query = "";
    results = [];
    showResults = false;
  }
  async function applyPreset(period: string) {
    const response = await fetch(
      adminTimeline.leaderboardUsers.path({ query: { period } }),
    );
    if (!response.ok)
      return alert("Could not load preset users. Please try again.");
    selected = (await response.json()).users;
  }
  async function handleSearchKeydown(event: KeyboardEvent) {
    if (event.key === "Escape") {
      query = "";
      showResults = false;
    }
    if (event.key === "Enter") {
      event.preventDefault();
      if (results[0]) return selectUser(results[0]);
      const value = query.trim();
      if (!isSearchable(value)) return;
      searching = true;
      const response = await fetch(
        adminTimeline.searchUsers.path({ query: { query: value, limit: 1 } }),
      );
      searching = false;
      if (!response.ok) return;
      const [user] = await response.json();
      if (user) selectUser(user);
    }
  }

  // The grid.
  const gridWidth = $derived(
    HOUR_LABEL_WIDTH + columns.length * (COLUMN_WIDTH + GUTTER),
  );
  const gridHeight = HEADER_HEIGHT + 24 * PIXELS_PER_HOUR;
  const positionedCommits = $derived(
    commits.flatMap((commit) => {
      const index = columns.findIndex(({ user }) => user.id === commit.user_id);
      if (index === -1) return [];
      return [
        {
          ...commit,
          left: columnLeft(index) + COMMIT_MARKER_OFFSET,
          top: Math.round(
            epochTop(commit.timestamp, columns[index].day_start_epoch),
          ),
        },
      ];
    }),
  );
  let nowEpoch = $state(Date.now() / 1000);
  $effect(() => {
    const timer = setInterval(
      () => (nowEpoch = Date.now() / 1000),
      NOW_REFRESH_MS,
    );
    return () => clearInterval(timer);
  });
  let gridScroller = $state<HTMLDivElement | null>(null);
  // On load and whenever the data changes (View, Prev/Next), center the grid
  // on the current time of day in the primary column's timezone.
  $effect(() => {
    if (!columns.length || !gridScroller) return;
    const dayStart = columns[0].day_start_epoch;
    const offset =
      (((Date.now() / 1000 - dayStart) % DAY_SECONDS) + DAY_SECONDS) %
      DAY_SECONDS;
    const target = HEADER_HEIGHT + (offset / HOUR_SECONDS) * PIXELS_PER_HOUR;
    gridScroller.scrollTop = Math.max(
      0,
      target - gridScroller.clientHeight / 2,
    );
  });
  const nowTop = $derived.by(() => {
    const dayStart = columns[0]?.day_start_epoch;
    if (dayStart === undefined) return null;
    const offset = nowEpoch - dayStart;
    if (offset < 0 || offset >= DAY_SECONDS) return null;
    return epochTop(nowEpoch, dayStart);
  });

  // Trust levels.
  const canMutate = $derived(
    ["admin", "superadmin", "ultraadmin"].includes(current_user.admin_level),
  );
  const isSuperadmin = $derived(
    ["superadmin", "ultraadmin"].includes(current_user.admin_level),
  );
  const trustBackground = (level: string) =>
    ({
      red: "bg-red/20",
      green: "bg-green/20",
      yellow: "bg-yellow/20",
      blue: "bg-blue/20",
    })[level] ?? "bg-surface-100/20";
  const trustLabel = (trust: TrustLevel) =>
    `${trustName(trust.level)} - ${trust.meaning}`;

  async function setTrust(column: Column) {
    if (!canMutate)
      return alert("You do not have permission to change trust levels.");
    const options = TRUST_LEVELS.filter(
      (trust) => isSuperadmin || trust.level !== "red",
    )
      .map(
        (trust) =>
          `${trust.emoji} ${trustName(trust.level)} (${trust.code}) - ${trust.meaning}`,
      )
      .join("\n");
    const input = prompt(
      `Set the trust level for user ${column.user.id}\n\n${options}\n\nEnter a number or colour.`,
    );
    if (!input) return;
    const answer = input.toLowerCase().trim();
    const trust = TRUST_LEVELS.find(
      ({ level, code }) => level === answer || code === answer,
    );
    if (!trust)
      return alert(
        "That is not a trust level. Enter one of the numbers or colours listed.",
      );
    if (trust.level === "red" && !isSuperadmin)
      return alert("Only superadmins can set a user to red.");
    const reason = prompt("Why are you changing this user's trust level?");
    if (!reason?.trim()) return alert("A reason is required.");
    const notes = prompt("Any other notes? (optional)");
    const response = await fetch(
      users.updateTrustLevel.path({ id: column.user.id }),
      {
        method: "PATCH",
        headers: {
          "Content-Type": "application/json",
          "X-CSRF-Token":
            document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')
              ?.content ?? "",
        },
        body: JSON.stringify({
          trust_level: trust.level,
          reason: reason.trim(),
          notes: notes?.trim() ?? "",
        }),
      },
    );
    if (!response.ok) {
      const error = await response.json().catch(() => ({}));
      return alert(
        `Could not update the trust level: ${error.error ?? response.statusText}`,
      );
    }
    column.user.trust_level = trust.level;
    alert(
      `Trust level set to ${trustLabel(trust)}\nReason: ${reason}${notes ? `\nNotes: ${notes}` : ""}`,
    );
  }
</script>

{#snippet searchIcon()}
  {#if searching}
    <svg
      class="h-4 w-4 animate-spin"
      fill="none"
      viewBox="0 0 24 24"
      aria-label="Searching"
    >
      <circle
        class="opacity-25"
        cx="12"
        cy="12"
        r="10"
        stroke="currentColor"
        stroke-width="4"
      ></circle>
      <path
        class="opacity-75"
        fill="currentColor"
        d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z"
      ></path>
    </svg>
  {:else}
    <svg
      class="h-4 w-4"
      fill="none"
      stroke="currentColor"
      viewBox="0 0 24 24"
      aria-hidden="true"
    >
      <path
        stroke-linecap="round"
        stroke-linejoin="round"
        stroke-width="2"
        d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z"
      ></path>
    </svg>
  {/if}
{/snippet}

{#snippet searchResults()}
  <div
    class="absolute left-0 top-full z-50 mt-1 max-h-48 w-full overflow-y-auto rounded-lg border border-surface-200 bg-dark shadow-lg"
  >
    {#if searchError}
      <div class="px-4 py-2 text-sm text-red">Error searching users</div>
    {:else if results.length === 0}
      <div class="px-4 py-2 text-sm text-muted">No users found</div>
    {/if}
    {#each results as user}
      <button
        type="button"
        onmousedown={(event) => event.preventDefault()}
        onclick={() => selectUser(user)}
        class="my-1 mx-2 flex w-[calc(100%-1rem)] cursor-pointer items-center rounded-lg border border-transparent px-3 py-2 text-sm text-surface-content transition-colors hover:border-surface-200 hover:bg-darkless"
      >
        {#if user.avatar_url}
          <img
            src={user.avatar_url}
            alt={user.display_name}
            class="mr-3 h-5 w-5 rounded-full"
          />
        {/if}
        <span>{user.display_name}</span>
        <span
          class="ml-auto rounded-full bg-surface-100 px-2 py-1 text-xs text-muted"
        >
          #{user.id}
        </span>
      </button>
    {/each}
  </div>
{/snippet}

{#snippet selectedChip(user: UserSummary)}
  <span
    class="mr-2 mb-2 inline-flex items-center rounded-lg px-3 py-1 text-sm {user.id ===
    current_user.id
      ? 'bg-blue font-medium text-on-primary'
      : 'bg-surface-100 text-surface-content'}"
  >
    {#if user.avatar_url}
      <img
        src={user.avatar_url}
        alt={user.display_name}
        class="mr-2 h-4 w-4 rounded-full"
      />
    {/if}
    <span class="mr-2">{user.display_name}</span>
    <span class="rounded-md px-2 py-0.5 text-xs">#{user.id}</span>
    {#if user.id !== current_user.id}
      <button
        type="button"
        aria-label="Remove user"
        onclick={() => (selected = selected.filter(({ id }) => id !== user.id))}
        class="ml-2 text-lg leading-none text-muted hover:text-surface-content"
      >
        ×
      </button>
    {/if}
  </span>
{/snippet}

{#snippet columnHeader(column: Column, index: number)}
  <div
    class="absolute top-0 overflow-hidden rounded-lg p-3 shadow-lg {trustBackground(
      column.user.trust_level,
    )}"
    style:left={`${columnLeft(index) + CARD_INSET}px`}
    style:width={`${COLUMN_WIDTH - 2 * CARD_INSET}px`}
    style:height={`${HEADER_CARD_HEIGHT}px`}
    title={`User ID: ${column.user.id} - ${column.user.display_name} | Total Coded: ${column.total > 0 ? column.total_detailed : "0m"} | TZ: ${column.user.timezone}`}
  >
    <div
      class="mb-1 flex min-w-0 items-center gap-2 [&_span]:min-w-0 [&_span]:truncate"
    >
      <AdminUserMention user={column.user} />
    </div>
    <div class="mb-1 flex items-center justify-center gap-4 text-center">
      {#if column.user.slack_url}
        <a
          href={column.user.slack_url}
          target="_blank"
          class="text-xs text-blue underline"
        >
          Slack
        </a>
      {/if}
      {#if column.user.github_url}
        <a
          href={column.user.github_url}
          target="_blank"
          class="text-xs text-green underline"
        >
          Git
        </a>
      {/if}
      <span class="text-sm">
        {findTrustLevel(column.user.trust_level)?.emoji ?? "🔵"}
      </span>
      {#if canMutate && column.user.id !== current_user.id}
        <button
          type="button"
          onclick={() => setTrust(column)}
          class="text-xs text-muted hover:text-surface-content"
          title="Set trust level"
        >
          🔨
        </button>
      {/if}
    </div>
    <div
      class="mb-1 text-sm font-medium {column.total > 0
        ? 'text-green'
        : 'text-muted'}"
    >
      {column.total > 0 ? `${column.total_short} coded` : "No time coded"}
    </div>
    <div class="text-xs text-muted">{column.user.timezone}</div>
  </div>
{/snippet}

{#snippet spanProjects(span: ReturnType<typeof positionSpans>[number])}
  {#if span.projects.length}
    {#each span.projects as project, index}
      {#if project.repo_url}
        <a
          href={project.repo_url}
          target="_blank"
          rel="noopener noreferrer"
          class="text-surface-content underline hover:text-muted"
          >{project.name.slice(0, PROJECT_NAME_LENGTH)}</a
        >
      {:else}
        <span title={`${project.name} - No GitHub Repo Mapped`}
          >{project.name.slice(0, PROJECT_NAME_LENGTH)} 🚫</span
        >
      {/if}
      {#if index < span.projects.length - 1 && span.height > MIN_SEPARATOR_HEIGHT}
        /
      {/if}
    {/each}
  {:else}
    Coding Activity
  {/if}
{/snippet}

{#snippet commitMarker(commit: (typeof positionedCommits)[number])}
  <a
    href={commit.github_url}
    target="_blank"
    rel="noopener noreferrer"
    class="absolute z-20 -translate-x-1/2 rounded-full bg-darker px-2 py-1 text-xs text-surface-content transition-colors hover:bg-surface-100"
    style:left={`${commit.left}px`}
    style:top={`${commit.top}px`}
  >
    {#if commit.additions === null && commit.deletions === null}
      commit
    {/if}
    {#if commit.additions !== null}
      <span
        class:text-green={commit.additions > 0}
        class:font-semibold={commit.additions > 0}
      >
        +{commit.additions}
      </span>
    {/if}
    {#if commit.additions !== null && commit.deletions !== null}
      /
    {/if}
    {#if commit.deletions !== null}
      <span
        class:text-red={commit.deletions > 0}
        class:font-semibold={commit.deletions > 0}
      >
        -{commit.deletions}
      </span>
    {/if}
  </a>
{/snippet}

<svelte:head><title>Review timeline · Admin | Hackatime</title></svelte:head>
<div class="flex h-screen flex-col p-5 font-sans text-surface-content">
  <div class="mb-4 shrink-0 rounded-md bg-dark p-3">
    <Form action={adminTimeline.show.path()} method="get">
      <input type="hidden" name="user_ids" value={selectedIds} />
      <input type="hidden" name="date" value={date} />
      <div class="flex items-center gap-3">
        <div class="relative flex-1">
          <div class="relative">
            <span class="absolute left-3 top-1/2 -translate-y-1/2 text-muted">
              {@render searchIcon()}
            </span>
            <TextInput
              bind:value={query}
              onkeydown={handleSearchKeydown}
              onfocus={() => query.length >= 2 && (showResults = true)}
              onblur={() =>
                setTimeout(() => (showResults = false), RESULTS_CLOSE_DELAY_MS)}
              autocomplete="off"
              placeholder="Add user by name/email/id..."
              class="w-full rounded-md bg-darker py-2 pl-10 pr-3 text-sm text-surface-content placeholder-gray-300 focus:border-transparent focus:outline-none"
            />
          </div>
          {#if showResults}
            {@render searchResults()}
          {/if}
        </div>
        <Button
          unstyled
          type="button"
          class="rounded-md bg-darker px-3 py-2 text-sm text-surface-content transition-colors"
          onclick={() => applyPreset("today")}>Top 15 Today</Button
        >
        <Button
          unstyled
          type="button"
          class="rounded-md bg-darker px-3 py-2 text-sm text-surface-content transition-colors"
          onclick={() => applyPreset("last_7_days")}>Top 15 Week</Button
        >
        <Button
          unstyled
          type="submit"
          class="rounded-md bg-green px-4 py-2 text-sm font-medium text-on-primary transition-colors"
          >View</Button
        >
      </div>
      <div class="mt-2 min-h-7">
        {#each selected as user}
          {@render selectedChip(user)}
        {/each}
      </div>
    </Form>
  </div>
  <div class="mb-4 flex shrink-0 items-center justify-between">
    <div class="text-lg font-semibold">{date_label}</div>
    <div class="flex gap-2">
      <Link
        href={adminTimeline.show.path()}
        data={{ date: adjacentDate(-1), user_ids: selectedIds }}
        class="rounded bg-darker px-3 py-1 text-sm"
      >
        ← Prev
      </Link>
      <Link
        href={adminTimeline.show.path()}
        data={{ date: today, user_ids: selectedIds }}
        class="rounded bg-darker px-3 py-1 text-sm"
      >
        Today
      </Link>
      <Link
        href={adminTimeline.show.path()}
        data={{ date: adjacentDate(1), user_ids: selectedIds }}
        class="rounded bg-darker px-3 py-1 text-sm"
      >
        Next →
      </Link>
    </div>
  </div>
  <div
    bind:this={gridScroller}
    class="min-h-0 flex-1 overflow-x-auto overflow-y-auto"
  >
    {#if columns.length}
      <div
        class="relative"
        style:width={`${gridWidth}px`}
        style:height={`${gridHeight}px`}
      >
        <div
          class="sticky top-0 z-40 bg-darker"
          style:height={`${HEADER_HEIGHT}px`}
        >
          {#each columns as column, index}
            {@render columnHeader(column, index)}
          {/each}
        </div>
        {#each Array(24) as _, hour}
          <div
            class="absolute left-0 w-full border-t border-surface-200"
            style:top={`${HEADER_HEIGHT + hour * PIXELS_PER_HOUR}px`}
            style:height={`${PIXELS_PER_HOUR}px`}
          >
            <div
              class="absolute left-2 top-2 px-1 font-mono text-xs text-muted"
            >
              {new Date(Date.UTC(2000, 0, 1, hour)).toLocaleTimeString(
                "en-US",
                { hour: "numeric", minute: "2-digit", timeZone: "UTC" },
              )}
            </div>
          </div>
        {/each}
        {#each columns as column, index}
          <div
            class="absolute bottom-0 border-r border-surface-200"
            style:top={`${HEADER_HEIGHT}px`}
            style:left={`${columnLeft(index)}px`}
            style:width={`${COLUMN_WIDTH}px`}
          ></div>
          {#each positionSpans(column) as span}
            <div
              class="absolute z-10 overflow-hidden rounded-md p-2 text-xs text-surface-content"
              style:background-color={columnColor(index)}
              style:left={`${columnLeft(index) + CARD_INSET}px`}
              style:width={`${COLUMN_WIDTH - 2 * CARD_INSET}px`}
              style:top={`${span.top}px`}
              style:height={`${span.height}px`}
              title={span.title}
            >
              <div class="truncate font-medium">
                {@render spanProjects(span)}
              </div>
              <div class="truncate opacity-90">{span.languages}</div>
              <div class="truncate opacity-75">{span.time}</div>
            </div>
          {/each}
        {/each}
        {#if nowTop !== null}
          <div
            class="absolute z-30 flex h-0.5 w-full items-center bg-red"
            style:left={`${HOUR_LABEL_WIDTH}px`}
            style:top={`${nowTop}px`}
          >
            <div
              class="-ml-16 rounded bg-red px-2 py-1 text-xs text-on-primary"
            >
              NOW
            </div>
          </div>
        {/if}
        {#each positionedCommits as commit}
          {@render commitMarker(commit)}
        {/each}
      </div>
    {:else}
      <div class="flex h-64 items-center justify-center text-muted">
        <div class="text-center">
          <div class="mb-2 text-lg">No users selected</div>
          <div class="text-sm">
            Use the search bar above to add users to the timeline
          </div>
        </div>
      </div>
    {/if}
  </div>
</div>
