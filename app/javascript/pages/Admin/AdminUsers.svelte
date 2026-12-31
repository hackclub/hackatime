<script lang="ts">
  import { Form, router } from "@inertiajs/svelte";
  import Button from "../../components/Button.svelte";
  import TextInput from "../../components/TextInput.svelte";
  import { adminAdminUsers } from "../../api";
  import type { AdminLevel } from "../../types";
  type User = {
    id: number;
    display_name: string;
    avatar_url: string;
    slack_uid: string | null;
    admin_level: AdminLevel;
    allowed_levels: AdminLevel[];
    admin_api_keys?: AdminApiKey[];
  };
  type AdminApiKey = {
    id: number;
    name: string;
    token_preview: string;
    last_used_at: string | null;
  };
  let {
    groups,
    current_user_id,
    search_results = null,
  }: {
    groups: Record<string, User[]>;
    current_user_id: number;
    search_results?: { query: string; users: User[] } | null;
  } = $props();
  let query = $state("");
  const results = $derived(
    search_results?.query === query.trim() ? search_results.users : null,
  );
  let timer: ReturnType<typeof setTimeout>;

  // Highest level first, which is also the order of the groups on the page.
  const LEVELS: Record<
    AdminLevel,
    {
      label: string;
      rank: number;
      heading: string;
      button: string;
      role: string;
    }
  > = {
    ultraadmin: {
      label: "Ultraadmin",
      rank: 4,
      heading: "text-purple-400",
      button: "bg-purple-400 text-on-primary hover:bg-purple-400",
      role: "bg-purple-400/20 text-purple-400",
    },
    superadmin: {
      label: "Superadmin",
      rank: 3,
      heading: "text-red",
      button: "bg-red text-on-primary hover:bg-red",
      role: "bg-red/20 text-red",
    },
    admin: {
      label: "Admin",
      rank: 2,
      heading: "text-yellow",
      button: "bg-yellow text-on-primary hover:bg-yellow",
      role: "bg-yellow/20 text-yellow",
    },
    viewer: {
      label: "Viewer",
      rank: 1,
      heading: "text-blue",
      button: "bg-blue text-on-primary hover:bg-blue",
      role: "bg-blue/20 text-blue",
    },
    default: {
      label: "Default",
      rank: 0,
      heading: "",
      button: "bg-surface-100 text-surface-content hover:bg-surface-100",
      role: "bg-surface-100/20 text-muted",
    },
  };
  const GROUPED_LEVELS = (Object.keys(LEVELS) as AdminLevel[]).filter(
    (level) => level !== "default",
  );

  const groupHasActions = (level: AdminLevel) =>
    groups[level].some((user) => user.allowed_levels.length);

  const confirmation = (user: User, level: AdminLevel) => {
    if (level === "default") {
      const keyCount = user.admin_api_keys?.length ?? 0;
      const keyWarning = keyCount
        ? ` Their ${keyCount} active admin API ${keyCount === 1 ? "key" : "keys"} will be revoked the next time ${keyCount === 1 ? "it is" : "they are"} used.`
        : "";
      return `Remove ${user.display_name}'s ${user.admin_level === "viewer" ? "viewer" : "admin"} privileges?${keyWarning}`;
    }
    const verb =
      LEVELS[level].rank > LEVELS[user.admin_level].rank ? "Promote" : "Demote";
    return `${verb} ${user.display_name} to ${LEVELS[level].label}?`;
  };
  function search() {
    clearTimeout(timer);
    const q = query.trim();
    if (q.length < 2) return;

    timer = setTimeout(() => {
      router.visit(adminAdminUsers.index.path({ query: { q } }), {
        only: ["search_results"],
        preserveState: true,
        preserveScroll: true,
        replace: true,
      });
    }, 100);
  }
</script>

<svelte:head><title>Admin management · Admin | Hackatime</title></svelte:head>
<div class="max-w-6xl mx-auto p-6 space-y-6">
  <header class="text-center mb-8">
    <h1 class="text-4xl font-bold text-surface-content mb-2">
      Admin Management
    </h1>
    <p class="text-muted">Who can access the admin panel?</p>
  </header>
  <div class="border border-primary rounded-xl p-6 bg-dark">
    <h2 class="text-2xl font-semibold text-green mb-4">Promote</h2>
    <div class="mb-4">
      <TextInput
        bind:value={query}
        oninput={search}
        placeholder="Search by name or Slack ID..."
        class="w-full px-4 py-2 bg-darker border border-surface-200 rounded-lg text-surface-content placeholder-gray-500 focus:outline-none focus:border-primary"
      />
    </div>
    {#if results}
      {#each results as user}
        {@render SearchResult(user)}
      {/each}
    {/if}
  </div>
  {#each GROUPED_LEVELS as level}
    <div class="border border-primary rounded-xl p-6 bg-dark">
      <h2 class="mb-4 text-2xl font-semibold {LEVELS[level].heading}">
        {LEVELS[level].label}s ({groups[level].length})
      </h2>
      {#if groups[level].length}
        <div class="overflow-x-auto">
          <table class="w-full text-left">
            <thead>
              <tr class="border-b border-surface-200">
                <th class="py-3 px-4">User</th>
                <th class="py-3 px-4">Slack ID</th>
                <th class="py-3 px-4">Admin API keys</th>
                {#if groupHasActions(level)}
                  <th class="py-3 px-4">Actions</th>
                {/if}
              </tr>
            </thead>
            <tbody>
              {#each groups[level] as user}
                {@render GroupRow(user)}
              {/each}
            </tbody>
          </table>
        </div>
      {:else}
        <p class="text-muted">No {level}s found</p>
      {/if}
    </div>
  {/each}
</div>

<!-- Search results act straight away; group rows ask before changing a level. -->
{#snippet SearchResult(user: User)}
  <div
    class="flex items-center justify-between p-3 hover:bg-surface-100/50 bg-darker border border-surface-200"
  >
    <div>
      {@render UserName(user)}
      <div class="mt-1 flex items-center gap-2 pl-10">
        <span class="text-sm text-muted">{user.slack_uid || "No Slack ID"}</span
        >
        <span
          class="rounded-full px-2 py-0.5 text-xs {LEVELS[user.admin_level]
            .role}"
        >
          {LEVELS[user.admin_level].label}
        </span>
      </div>
    </div>
    {@render Actions(user)}
  </div>
{/snippet}

{#snippet GroupRow(user: User)}
  <tr class="border-b border-surface-200 hover:bg-surface-100/50">
    <td class="py-3 px-4">{@render UserName(user)}</td>
    <td class="py-3 px-4 text-muted">{user.slack_uid || "N/A"}</td>
    <td class="py-3 px-4">{@render Keys(user.admin_api_keys ?? [])}</td>
    {#if groupHasActions(user.admin_level)}
      <td class="py-3 px-4">
        {#if user.allowed_levels.length}
          {@render Actions(user, true)}
        {:else if user.id === current_user_id}
          <span class="text-muted text-sm">Cannot modify yourself</span>
        {/if}
      </td>
    {/if}
  </tr>
{/snippet}

{#snippet UserName(user: User)}
  <div class="flex items-center gap-2">
    <img src={user.avatar_url} alt="Avatar" class="w-8 h-8 rounded-full" />
    <span class="text-surface-content">{user.display_name}</span>
    {#if user.id === current_user_id}
      <span
        class="px-2 py-0.5 text-xs rounded-full {user.admin_level ===
        'ultraadmin'
          ? 'bg-purple-400/20 text-purple-400'
          : 'bg-blue/20 text-blue'}"
      >
        (you)
      </span>
    {/if}
  </div>
{/snippet}

{#snippet Actions(user: User, confirmChange = false)}
  <div class="flex gap-2">
    {#each user.allowed_levels as level}
      <Form
        action={adminAdminUsers.update.path({
          id: user.id,
          query: { admin_level: level },
        })}
        method="patch"
        onBefore={() => !confirmChange || confirm(confirmation(user, level))}
      >
        <Button
          unstyled
          type="submit"
          class="cursor-pointer rounded px-3 py-1 text-sm font-medium transition-colors {LEVELS[
            level
          ].button}"
        >
          → {LEVELS[level].label}
        </Button>
      </Form>
    {/each}
  </div>
{/snippet}

{#snippet Keys(keys: AdminApiKey[])}
  {#if keys.length}
    <ul class="space-y-1">
      {#each keys as key (key.id)}
        <li class="text-sm">
          <span class="text-surface-content">{key.name}</span>
          <code class="text-xs text-muted">{key.token_preview}</code>
          <div class="text-xs text-muted">
            {key.last_used_at ? `Last used ${key.last_used_at}` : "Never used"}
          </div>
        </li>
      {/each}
    </ul>
  {:else}
    <span class="text-sm text-muted">None</span>
  {/if}
{/snippet}
