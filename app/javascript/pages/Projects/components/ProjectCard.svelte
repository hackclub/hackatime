<script lang="ts">
  import { encodeProjectName } from "../encodeProjectName";
  import { Form, Link } from "@inertiajs/svelte";
  import Archive from "hcicons-svelte/archive";
  import Clock from "hcicons-svelte/clock";
  import Edit from "hcicons-svelte/edit";
  import GithubFill from "hcicons-svelte/github-fill";
  import Reply from "hcicons-svelte/reply";
  import Terminal from "hcicons-svelte/terminal";
  import Web from "hcicons-svelte/web";
  import Button from "../../../components/Button.svelte";
  import { myProjectRepoMappings } from "../../../api";
  import type { ProjectCard } from "../types";

  let {
    project,
    showArchived,
    intervalQueryString,
    onEditMapping,
    onArchive,
    onShowBrokenInfo,
    editing,
    repoUrlError,
    repoUrlDraft = $bindable(""),
    onCancelEdit,
    highlightQuery = "",
  }: {
    project: ProjectCard;
    showArchived: boolean;
    intervalQueryString: string;
    onEditMapping: (project: ProjectCard) => void;
    onArchive: (project: ProjectCard, restoring: boolean) => void;
    onShowBrokenInfo: () => void;
    editing: boolean;
    repoUrlError?: string;
    repoUrlDraft?: string;
    onCancelEdit: () => void;
    highlightQuery?: string;
  } = $props();

  const key = $derived(project.url_safe ? project.project_key : null);
  const encodedKey = $derived(key ? encodeProjectName(key) : null);
  const showPath = $derived(
    encodedKey
      ? myProjectRepoMappings.show.path({ projectName: encodedKey })
      : null,
  );
  const updatePath = $derived(
    encodedKey
      ? myProjectRepoMappings.update.path({ projectName: encodedKey })
      : null,
  );
  const projectHref = $derived(
    showPath
      ? `${showPath}${intervalQueryString ? `?${intervalQueryString}` : ""}`
      : null,
  );
  const highlightedNameParts = $derived.by(() => {
    const query = highlightQuery.trim();
    if (!query) return [{ text: project.name, highlighted: false }];

    const parts: { text: string; highlighted: boolean }[] = [];
    const normalizedName = project.name.toLocaleLowerCase();
    const normalizedQuery = query.toLocaleLowerCase();
    let cursor = 0;
    let matchStart = normalizedName.indexOf(normalizedQuery);

    while (matchStart >= 0) {
      if (matchStart > cursor) {
        parts.push({
          text: project.name.slice(cursor, matchStart),
          highlighted: false,
        });
      }
      const matchEnd = matchStart + query.length;
      parts.push({
        text: project.name.slice(matchStart, matchEnd),
        highlighted: true,
      });
      cursor = matchEnd;
      matchStart = normalizedName.indexOf(normalizedQuery, cursor);
    }

    if (cursor < project.name.length) {
      parts.push({
        text: project.name.slice(cursor),
        highlighted: false,
      });
    }

    return parts.length > 0
      ? parts
      : [{ text: project.name, highlighted: false }];
  });

  const actionClass =
    "inline-flex h-10 w-10 items-center justify-center rounded-xl border border-surface-200/60 bg-surface-content/5 text-surface-content/70 shadow-sm transition-colors duration-200 ease-out hover:bg-surface-content/10 hover:text-surface-content focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/60 cursor-pointer";
  const chipClass =
    "flex items-center gap-1.5 rounded-full bg-surface-content/5 px-3 py-1.5";
</script>

<article
  class="relative flex min-h-36 min-w-0 flex-col overflow-hidden rounded-2xl border border-surface-200 bg-dark p-5 transition-colors duration-300 ease-out hover:border-surface-300 {projectHref
    ? 'cursor-pointer'
    : ''}"
>
  {#if projectHref}
    <Link
      href={projectHref}
      aria-label={`View ${project.name}`}
      class="absolute inset-0 z-10 rounded-2xl focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/60"
    ></Link>
  {/if}
  <div class="grid gap-3">
    <div class="flex min-w-0 items-start justify-between gap-3">
      <h3
        class="min-w-0 flex-1 truncate text-xl font-bold tracking-tight text-surface-content"
        title={project.name}
      >
        {#each highlightedNameParts as part}
          {#if part.highlighted}
            <mark class="rounded-sm bg-yellow px-0.5 text-black"
              >{part.text}</mark
            >
          {:else}
            {part.text}
          {/if}
        {/each}
      </h3>
      <p class="shrink-0 text-lg font-semibold tabular-nums text-primary/80">
        {project.duration_label}
      </p>
    </div>

    {#if project.repository?.description}
      <p
        class="line-clamp-2 text-sm leading-relaxed text-surface-content/70 text-pretty"
      >
        {project.repository.description}
      </p>
    {/if}

    <div class="relative z-20 flex flex-wrap items-center gap-2">
      {#if project.repository?.homepage}
        <a
          href={project.repository.homepage}
          target="_blank"
          rel="noopener noreferrer"
          title="View project website"
          class={actionClass}
        >
          <Web size={20} />
        </a>
      {/if}
      {#if project.repo_url}
        <a
          href={project.repo_url}
          target="_blank"
          rel="noopener noreferrer"
          title="View repository"
          class={actionClass}
        >
          <GithubFill size={20} />
        </a>
      {/if}
      {#if project.manage_enabled}
        <Button
          type="button"
          unstyled
          class={actionClass}
          title={project.repo_url ? "Edit mapping" : "Link repository"}
          onclick={() => onEditMapping(project)}
        >
          <Edit size={20} />
        </Button>
      {/if}
      {#if key && showArchived}
        <Button
          type="button"
          unstyled
          class={actionClass}
          title="Restore project"
          onclick={() => onArchive(project, true)}
        >
          <Reply size={20} />
        </Button>
      {:else if key && !showArchived}
        <Button
          type="button"
          unstyled
          class={actionClass}
          title="Archive project"
          onclick={() => onArchive(project, false)}
        >
          <Archive size={20} />
        </Button>
      {/if}
    </div>
  </div>

  <div
    class="mt-auto flex flex-wrap items-center gap-2 pt-5 text-sm text-surface-content/55"
  >
    {#if project.repository?.formatted_languages}
      <p class="{chipClass} min-w-0">
        <Terminal size={16} class="text-surface-content/50" />
        <span class="truncate text-surface-content/60"
          >{project.repository.formatted_languages}</span
        >
      </p>
    {/if}

    {#if project.repository?.last_commit_ago}
      <p class="{chipClass} text-surface-content/50">
        <Clock size={16} />
        Last commit {project.repository.last_commit_ago}
      </p>
    {/if}
  </div>

  {#if project.broken_name}
    <Button
      type="button"
      unstyled
      class="mt-4 block w-full cursor-pointer rounded-2xl border border-yellow/30 bg-yellow/10 p-3 text-left hover:bg-yellow/15"
      onclick={onShowBrokenInfo}
    >
      <p class="text-sm leading-relaxed text-yellow/80 text-pretty">
        Time can't be used in Hack Club programs
        <span class="underline underline-offset-2 hover:text-yellow">
          (why?)
        </span>
      </p>
    </Button>
  {/if}

  {#if editing && updatePath}
    <Form
      action={updatePath}
      method="patch"
      class="relative z-20 mt-4 space-y-3 border-t border-surface-200/40 pt-4"
      onSuccess={onCancelEdit}
    >
      <input
        type="url"
        name="project_repo_mapping[repo_url]"
        bind:value={repoUrlDraft}
        placeholder="https://github.com/owner/repo"
        class="w-full rounded-lg border border-surface-200 bg-input px-3 py-2 text-sm text-surface-content focus:border-primary focus:outline-none"
      />
      {#if repoUrlError}
        <p class="text-sm text-red">{repoUrlError}</p>
      {/if}
      <div class="flex gap-2">
        <Button type="submit" variant="primary" size="sm" class="flex-1"
          >Save</Button
        >
        <Button
          type="button"
          variant="dark"
          size="sm"
          class="flex-1"
          onclick={onCancelEdit}
        >
          Cancel
        </Button>
      </div>
    </Form>
  {/if}
</article>
