<script lang="ts">
  import { Link } from "@inertiajs/svelte";
  import AdminUserMention from "../../../components/AdminUserMention.svelte";
  import DetailField from "../../../components/DetailField.svelte";
  import { adminTrustLevelAuditLogs } from "../../../api";
  import { adminBadge, trustEmoji, trustName } from "../levels";
  type User = {
    id: number;
    display_name: string;
    avatar_url: string | null;
    admin_level: string | null;
    can_impersonate: boolean;
  };
  type Log = {
    id: number;
    created_at_long: string;
    previous_trust_level: string;
    new_trust_level: string;
    reason: string | null;
    notes: string | null;
    user: User;
    changed_by: User | null;
    edited_at_long?: string;
    edited_by?: User;
    original_reason?: string | null;
    original_notes?: string | null;
  };
  let { audit_log }: { audit_log: Log } = $props();
  const indexPath = adminTrustLevelAuditLogs.index.path();
  const changedByBadge = $derived(
    adminBadge(audit_log.changed_by?.admin_level ?? null),
  );
</script>

{#snippet trustLevel(level: string)}
  <div class="text-lg text-surface-content">
    {trustEmoji(level)}
    <strong>{trustName(level)}</strong>
  </div>
{/snippet}

{#snippet longText(label: string, text: string)}
  <DetailField {label} variant="mutedSpaced" class="mb-6">
    <div
      class="whitespace-pre-line rounded-lg bg-darker p-4 text-surface-content"
    >
      {text}
    </div>
  </DetailField>
{/snippet}

{#snippet originalText(label: string, text: string, className: string)}
  <div class="mb-1 text-sm text-muted">{label}</div>
  <div
    class="{className} whitespace-pre-line rounded-lg bg-darker p-4 text-muted"
  >
    {text}
  </div>
{/snippet}

<svelte:head>
  <title>
    Trust level change for {audit_log.user.display_name} · Admin | Hackatime
  </title>
</svelte:head>
<div class="mx-auto max-w-4xl px-4 py-8 sm:px-6 lg:px-8">
  <div class="mb-8 flex items-center justify-between">
    <h1 class="text-3xl font-bold text-surface-content">Trust level change</h1>
    <Link
      href={indexPath}
      class="rounded-lg bg-darkless px-4 py-2 text-surface-content"
    >
      Back to logs
    </Link>
  </div>
  <div class="rounded-lg bg-dark p-8 shadow-xl">
    <div class="grid grid-cols-1 gap-8 md:grid-cols-2">
      <div>
        <h2 class="mb-4 text-xl font-semibold text-surface-content">User</h2>
        <div class="space-y-3">
          <div class="flex items-center justify-between">
            <div class="flex items-center gap-2">
              <AdminUserMention user={audit_log.user} />
            </div>
            <div class="text-sm text-muted">id: {audit_log.user.id}</div>
          </div>
          <div class="pt-4">
            <Link
              href={adminTrustLevelAuditLogs.index.path({
                query: { user_id: audit_log.user.id },
              })}
              class="text-blue"
            >
              All changes to this user
            </Link>
          </div>
        </div>
      </div>
      <div>
        <h2 class="mb-4 text-xl font-semibold text-surface-content">
          Changed by
        </h2>
        {#if audit_log.changed_by}
          <div class="space-y-3">
            <div class="flex items-center justify-between">
              <div class="flex items-center gap-2">
                <AdminUserMention user={audit_log.changed_by} />
                {#if changedByBadge}
                  <span
                    class="inline-flex items-center rounded border px-1.5 py-0.2 text-sm font-medium {changedByBadge.className}"
                  >
                    {changedByBadge.label}
                  </span>
                {/if}
              </div>
              <div class="text-sm text-muted">
                id: {audit_log.changed_by.id}
              </div>
            </div>
            <div class="pt-4">
              <Link
                href={adminTrustLevelAuditLogs.index.path({
                  query: { admin_id: audit_log.changed_by.id },
                })}
                class="text-blue"
              >
                All changes by this admin
              </Link>
            </div>
          </div>
        {:else}
          <p class="text-muted">Deleted user</p>
        {/if}
      </div>
    </div>
    <div class="mt-4">
      <h2 class="mb-4 text-xl font-semibold text-surface-content">Details</h2>
      <div class="mb-6 grid grid-cols-1 gap-6 md:grid-cols-3">
        <DetailField label="Changed at" variant="mutedSpaced">
          <div class="text-surface-content">{audit_log.created_at_long}</div>
        </DetailField>
        <DetailField label="Before" variant="mutedSpaced">
          {@render trustLevel(audit_log.previous_trust_level)}
        </DetailField>
        <DetailField label="After" variant="mutedSpaced">
          {@render trustLevel(audit_log.new_trust_level)}
        </DetailField>
      </div>
      {#if audit_log.reason}
        {@render longText("Reason", audit_log.reason)}
      {/if}
      {#if audit_log.notes}
        {@render longText("Additional Notes", audit_log.notes)}
      {/if}
      {#if audit_log.edited_at_long && audit_log.edited_by}
        <DetailField label="Edited" variant="mutedSpaced" class="mb-6">
          <div class="mb-3 flex items-center gap-2 text-surface-content">
            <AdminUserMention user={audit_log.edited_by} />
            <span class="text-muted">on {audit_log.edited_at_long}</span>
          </div>
          {#if audit_log.original_reason}
            {@render originalText(
              "Original reason",
              audit_log.original_reason,
              "mb-3",
            )}
          {/if}
          {#if audit_log.original_notes}
            {@render originalText(
              "Original notes",
              audit_log.original_notes,
              "",
            )}
          {/if}
        </DetailField>
      {/if}
    </div>
  </div>
</div>
