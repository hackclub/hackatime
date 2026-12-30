<script lang="ts">
  import { encodeProjectName } from "../encodeProjectName";
  import { router } from "@inertiajs/svelte";
  import Button from "../../../components/Button.svelte";
  import Modal from "../../../components/Modal.svelte";
  import Select from "../../../components/Select.svelte";
  import { myProjectRepoMappings } from "../../../api";

  let {
    open = $bindable(false),
    projectName,
    mergedProjects,
    candidates = [],
  }: {
    open: boolean;
    projectName: string;
    mergedProjects: string[];
    candidates?: string[];
  } = $props();

  let selected = $state("");
  let saving = $state(false);

  const submit = (path: string, data: Record<string, string> = {}) => {
    saving = true;
    router.patch(path, data, {
      preserveScroll: true,
      onSuccess: () => {
        selected = "";
        open = false;
      },
      onFinish: () => (saving = false),
    });
  };

  const merge = () =>
    submit(
      myProjectRepoMappings.merge.path({
        projectName: encodeProjectName(selected),
      }),
      { into: projectName },
    );

  const unmerge = (name: string) =>
    submit(
      myProjectRepoMappings.unmerge.path({
        projectName: encodeProjectName(name),
      }),
    );
</script>

<Modal
  bind:open
  title="Merge projects"
  description={`Show another project's time as part of ${projectName} on your dashboard, projects and profile. Its name is listed as included, and its files and branches appear on the share link if you have one. You can undo this at any time.`}
  maxWidth="max-w-sm"
  hasBody
  bodyClass="mb-4"
  hasActions
>
  {#snippet body()}
    <div class="space-y-3">
      {#if mergedProjects.length > 0}
        <ul class="space-y-2">
          {#each mergedProjects as name (name)}
            <li class="flex items-center justify-between gap-3">
              <span class="truncate text-sm text-surface-content" title={name}>
                {name}
              </span>
              <Button
                type="button"
                variant="surface"
                size="sm"
                disabled={saving}
                onclick={() => unmerge(name)}
              >
                Unmerge
              </Button>
            </li>
          {/each}
        </ul>
      {/if}
      <Select
        bind:value={selected}
        items={candidates.map((name) => ({ value: name, label: name }))}
        placeholder="Choose a project to merge in"
      />
    </div>
  {/snippet}

  {#snippet actions()}
    <Button
      type="button"
      variant="primary"
      class="w-full"
      disabled={saving || !selected}
      onclick={merge}
    >
      Merge into this project
    </Button>
  {/snippet}
</Modal>
