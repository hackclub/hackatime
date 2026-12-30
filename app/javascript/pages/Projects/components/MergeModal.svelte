<script lang="ts">
  import { encodeProjectName } from "../encodeProjectName";
  import { router } from "@inertiajs/svelte";
  import { untrack } from "svelte";
  import Button from "../../../components/Button.svelte";
  import Modal from "../../../components/Modal.svelte";
  import MultiSelectCombobox from "../../../components/MultiSelectCombobox.svelte";
  import { myProjectRepoMappings } from "../../../api";

  let {
    open = $bindable(false),
    projectName,
    isShared,
    mergedProjects,
    candidates = [],
  }: {
    open: boolean;
    projectName: string;
    isShared: boolean;
    mergedProjects: string[];
    candidates?: string[];
  } = $props();

  let selected = $state<string[]>([]);
  let saving = $state(false);

  // Start from what is saved each time the modal opens.
  $effect(() => {
    if (open) selected = untrack(() => [...mergedProjects]);
  });

  const save = () => {
    saving = true;
    router.patch(
      myProjectRepoMappings.merge.path({
        projectName: encodeProjectName(projectName),
      }),
      { merged_projects: selected },
      {
        preserveScroll: true,
        onSuccess: () => (open = false),
        onFinish: () => (saving = false),
      },
    );
  };
</script>

<Modal
  bind:open
  title="Merge projects"
  description={`Count these as part of ${projectName}.${isShared ? " They'll show on your share link too." : ""}`}
  maxWidth="max-w-md"
  hasBody
  bodyClass="mb-6"
  hasActions
>
  {#snippet body()}
    <MultiSelectCombobox
      label="Projects"
      placeholder="Search projects"
      emptyText="No other projects"
      options={candidates.map((name) => ({ value: name, label: name }))}
      bind:selected
    />
  {/snippet}

  {#snippet actions()}
    <div class="grid w-full grid-cols-2 gap-3">
      <Button type="button" variant="dark" onclick={() => (open = false)}>
        Cancel
      </Button>
      <Button type="button" variant="primary" disabled={saving} onclick={save}>
        Save
      </Button>
    </div>
  {/snippet}
</Modal>
