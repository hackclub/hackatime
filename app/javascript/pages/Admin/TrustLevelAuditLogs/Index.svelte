<script lang="ts">
  import { Form, Link } from "@inertiajs/svelte";
  import Button from "../../../components/Button.svelte";
  import TextInput from "../../../components/TextInput.svelte";
  import { adminTrustLevelAuditLogs } from "../../../api";
  import { adminBadge, trustEmoji, trustName } from "../levels";

  type User = {
    id: number;
    display_name: string;
    avatar_url: string | null;
    admin_level: string | null;
  };
  type Log = {
    id: number;
    created_at: string;
    previous_trust_level: string;
    new_trust_level: string;
    reason: string | null;
    user: User;
    changed_by: User | null;
  };
  let {
    audit_logs,
    filters,
    filtered_user,
    filtered_admin,
  }: {
    audit_logs: Log[];
    filters: {
      user_search: string | null;
      admin_search: string | null;
      trust_level: string;
    };
    filtered_user: string | null;
    filtered_admin: string | null;
  } = $props();
  const indexPath = adminTrustLevelAuditLogs.index.path();
  const headings = ["Time", "User", "Change", "Changed by", "Reason", "Link"];
  const labelClass = "mb-2 block text-sm font-medium text-muted";
  const searchInputClass =
    "w-full rounded-md bg-darkless px-3 py-2 text-surface-content placeholder-gray-400 focus:outline-none focus:ring-2 focus:ring-blue";
</script>

{#snippet trustLevel(level: string)}
  {trustEmoji(level)}
  <strong>{trustName(level)}</strong>
{/snippet}

{#snippet changedBy(user: User | null)}
  {@const badge = adminBadge(user?.admin_level ?? null)}
  <div class="flex items-center">
    {#if user?.avatar_url}
      <img class="mr-2 h-6 w-6 rounded-full" src={user.avatar_url} alt="" />
    {/if}
    <div class="text-sm text-surface-content">
      {user?.display_name ?? "Deleted user"}
      {#if user && badge}
        <span
          class="inline-flex items-center rounded border px-1.5 py-0.2 text-sm font-medium {badge.className}"
        >
          {badge.label}
        </span>
      {/if}
    </div>
  </div>
{/snippet}

{#snippet logRow(log: Log)}
  <tr class="hover:bg-darkless">
    <td class="whitespace-nowrap px-6 py-4 text-sm text-muted">
      {log.created_at}
    </td>
    <td class="whitespace-nowrap px-6 py-4">
      <div class="flex items-center">
        {#if log.user.avatar_url}
          <img
            class="mr-3 h-8 w-8 rounded-full"
            src={log.user.avatar_url}
            alt=""
          />
        {/if}
        <div>
          <div class="text-sm font-medium text-surface-content">
            {log.user.display_name}
          </div>
          <div class="text-sm text-muted">ID: {log.user.id}</div>
        </div>
      </div>
    </td>
    <td class="whitespace-nowrap px-6 py-4 text-sm text-muted">
      {@render trustLevel(log.previous_trust_level)}
      → {@render trustLevel(log.new_trust_level)}
    </td>
    <td class="whitespace-nowrap px-6 py-4">
      {@render changedBy(log.changed_by)}
    </td>
    <td class="px-6 py-4 text-sm text-muted">
      {#if log.reason}
        <div class="max-w-xs truncate" title={log.reason}>{log.reason}</div>
      {:else}
        <span class="italic text-muted">No reason given</span>
      {/if}
    </td>
    <td class="whitespace-nowrap px-6 py-4 text-sm font-medium">
      <Link
        href={adminTrustLevelAuditLogs.show.path({ id: log.id })}
        class="text-blue hover:text-blue"
      >
        Details
      </Link>
    </td>
  </tr>
{/snippet}

<svelte:head><title>Trust level logs · Admin | Hackatime</title></svelte:head>
<div class="mx-auto max-w-7xl px-4 py-8 sm:px-6 lg:px-8">
  <div class="mb-8">
    <h1 class="mb-2 text-3xl font-bold text-surface-content">
      Trust level logs
    </h1>
    <p class="text-muted">Every trust level change made by an admin.</p>
  </div>
  <div class="mb-6 rounded-lg bg-dark p-6">
    <Form action={indexPath} method="get" class="space-y-4">
      <div class="grid grid-cols-1 gap-4 md:grid-cols-3">
        <div>
          <label for="user_search" class={labelClass}>User</label>
          <TextInput
            id="user_search"
            name="user_search"
            value={filters.user_search ?? ""}
            placeholder="Name, email, Slack ID or user ID"
            class={searchInputClass}
          />
        </div>
        <div>
          <label for="admin_search" class={labelClass}>Changed by</label>
          <TextInput
            id="admin_search"
            name="admin_search"
            value={filters.admin_search ?? ""}
            placeholder="Name, email, Slack ID or user ID"
            class={searchInputClass}
          />
        </div>
        <div>
          <label for="trust_level_filter" class={labelClass}>
            New trust level
          </label>
          <select
            id="trust_level_filter"
            name="trust_level_filter"
            value={filters.trust_level}
            class="w-full rounded-md bg-darkless px-3 py-2 text-surface-content focus:outline-none focus:ring-2 focus:ring-blue"
          >
            <option value="all">All Changes</option>
            <option value="to_convicted">🔴 Set to Convicted</option>
            <option value="to_trusted">🟢 Set to Trusted</option>
            <option value="to_suspected">🟡 Set to Suspected</option>
            <option value="to_unscored">🔵 Set to Unscored</option>
          </select>
        </div>
      </div>
      <div class="flex items-center gap-4">
        <Button
          unstyled
          type="submit"
          class="rounded-md bg-blue px-4 py-2 font-medium text-on-primary transition-colors hover:bg-blue"
        >
          Search
        </Button>
        <Link
          href={indexPath}
          class="rounded-md bg-surface-100 px-4 py-2 font-medium text-surface-content transition-colors hover:bg-darkless"
        >
          Clear filters
        </Link>
        <span class="text-md text-muted">
          found {audit_logs.length} result{audit_logs.length === 1 ? "" : "s"}
        </span>
      </div>
    </Form>
  </div>

  {#if filtered_user || filtered_admin}
    <div class="mb-6 rounded-lg border border-blue/30 bg-dark p-4">
      <div class="flex items-center justify-between">
        <div>
          {#if filtered_user}
            <p class="text-sm text-blue">
              Showing changes to <strong>{filtered_user}</strong>
            </p>
          {/if}
          {#if filtered_admin}
            <p class="text-sm text-blue">
              Showing changes by <strong>{filtered_admin}</strong>
            </p>
          {/if}
        </div>
        <Link
          href={indexPath}
          class="rounded bg-blue px-3 py-1 text-sm text-on-primary"
        >
          Clear filter
        </Link>
      </div>
    </div>
  {/if}

  <div class="overflow-hidden rounded-lg bg-dark shadow-xl">
    <div class="overflow-x-auto">
      <table class="min-w-full">
        <thead>
          <tr>
            {#each headings as heading}
              <th class="px-6 py-3 text-left text-sm font-medium text-muted">
                {heading}
              </th>
            {/each}
          </tr>
        </thead>
        <tbody class="divide-y divide-gray-950">
          {#each audit_logs as log}
            {@render logRow(log)}
          {/each}
        </tbody>
      </table>
    </div>
    {#if audit_logs.length === 0}
      <div class="py-12 text-center">
        <div class="mb-2 text-lg text-muted">No trust level changes found</div>
        <p class="text-muted">New changes will show up here.</p>
      </div>
    {/if}
  </div>
</div>
