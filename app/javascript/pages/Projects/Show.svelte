<script lang="ts">
  import { Deferred } from "@inertiajs/svelte";
  import Diagram3 from "hcicons-svelte/diagram-3";
  import Share from "hcicons-svelte/share";
  import Button from "../../components/Button.svelte";
  import IntervalSelect from "../Home/signedIn/IntervalSelect.svelte";
  import ProjectStatsContent from "./ProjectStatsContent.svelte";
  import ProjectHeader from "./components/ProjectHeader.svelte";
  import MergeModal from "./components/MergeModal.svelte";
  import ShareModal from "./components/ShareModal.svelte";
  import type { ProjectShowProps } from "../../types/index";
  import { myProjectRepoMappings } from "../../api";
  import { buildIntervalChange, visitWithInterval } from "./intervalNav";

  let {
    page_title,
    project_name,
    since_date,
    repo_url,
    is_shared,
    share_url,
    merged_projects,
    merge_candidates,
    shared_projects,
    interval = "",
    from = "",
    to = "",
    project_stats,
  }: ProjectShowProps = $props();

  let shareModalOpen = $state(false);
  let mergeModalOpen = $state(false);

  const changeInterval = (
    nextInterval: string,
    nextFrom: string,
    nextTo: string,
  ) => {
    visitWithInterval(
      window.location.pathname,
      buildIntervalChange(nextInterval, nextFrom, nextTo),
      ["project_stats", "interval", "from", "to"],
    );
  };
</script>

<svelte:head>
  <title>{page_title}</title>
</svelte:head>

<div class="mx-auto max-w-7xl">
  <ProjectHeader
    backHref={myProjectRepoMappings.index.path()}
    backLabel="← Back to Projects"
    projectName={project_name}
    subtitle={[
      since_date && `Since ${since_date}`,
      merged_projects.length > 0 && `Includes ${merged_projects.join(", ")}`,
    ]
      .filter(Boolean)
      .join(" · ")}
  >
    {#snippet actions()}
      {#if repo_url}
        <Button href={repo_url} native variant="surface" size="sm">
          Repository
        </Button>
      {/if}
      <Button
        type="button"
        variant="surface"
        size="sm"
        onclick={() => (mergeModalOpen = true)}
      >
        <Diagram3 size={16} class="mr-1.5" />
        Merge
      </Button>
      <Button
        type="button"
        variant="surface"
        size="sm"
        onclick={() => (shareModalOpen = true)}
      >
        <Share size={16} class="mr-1.5" />
        Share
      </Button>
    {/snippet}
  </ProjectHeader>

  <div class="mb-6 sm:max-w-3xs">
    <IntervalSelect
      from={from || ""}
      selected={interval || ""}
      to={to || ""}
      onchange={changeInterval}
    />
  </div>

  <Deferred data="project_stats">
    {#snippet fallback()}
      <div class="animate-pulse space-y-6">
        <div class="grid grid-cols-1 gap-4">
          {#each Array(6) as _}
            <div class="h-20 rounded-xl bg-darkless"></div>
          {/each}
        </div>
        <div class="h-40 rounded-xl bg-darkless"></div>
        <div class="grid grid-cols-1 gap-4 lg:grid-cols-2">
          <div class="h-64 rounded-xl bg-darkless"></div>
          <div class="h-64 rounded-xl bg-darkless"></div>
        </div>
      </div>
    {/snippet}

    {#snippet children({ reloading })}
      <div
        class="transition-opacity duration-300 ease-out"
        class:opacity-60={reloading}
      >
        {#if project_stats}
          <ProjectStatsContent {...project_stats} />
        {:else}
          <div
            class="rounded-xl border border-surface-200 bg-dark p-8 text-center"
          >
            <p class="text-muted">
              No activity found for this project in this time range.
            </p>
          </div>
        {/if}
      </div>
    {/snippet}
  </Deferred>
</div>

<MergeModal
  bind:open={mergeModalOpen}
  projectName={project_name}
  isShared={is_shared}
  mergedProjects={merged_projects}
  sharedProjects={shared_projects}
  candidates={merge_candidates}
/>

<ShareModal
  bind:open={shareModalOpen}
  projectName={project_name}
  isShared={is_shared}
  shareUrl={share_url}
/>
