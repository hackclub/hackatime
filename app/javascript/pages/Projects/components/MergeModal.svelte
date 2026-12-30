<script lang="ts">
  import { encodeProjectName } from "../encodeProjectName";
  import { Form } from "@inertiajs/svelte";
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
    sharedProjects,
    candidates = [],
  }: {
    open: boolean;
    projectName: string;
    isShared: boolean;
    mergedProjects: string[];
    sharedProjects: string[];
    candidates?: string[];
  } = $props();

  let selected = $state<string[]>([]);

  // Merging a shared project turns its own link off.
  const losingLinks = $derived(
    selected.filter((name) => sharedProjects.includes(name)),
  );
  const description = $derived(
    [
      `Time from these projects counts toward ${projectName}.`,
      isShared &&
        "Their names, files and branches will appear on its share link.",
    ]
      .filter(Boolean)
      .join(" "),
  );

  // Start from what is saved each time the modal opens.
  $effect(() => {
    if (open) selected = untrack(() => [...mergedProjects]);
  });
</script>

<Modal
  bind:open
  title="Merge projects"
  {description}
  maxWidth="max-w-md"
  hasBody
  bodyClass="mb-6"
  hasActions
>
  {#snippet body()}
    <MultiSelectCombobox
      label="Projects to merge in"
      placeholder="Search projects"
      emptyText="No other projects"
      options={candidates.map((name) => ({ value: name, label: name }))}
      bind:selected
    />
    {#if losingLinks.length > 0}
      <p class="mt-2 text-sm text-yellow">
        Share links will stop working for: {losingLinks.join(", ")}
      </p>
    {/if}
  {/snippet}

  {#snippet actions()}
    <Form
      class="grid w-full grid-cols-2 gap-3"
      action={myProjectRepoMappings.merge.path({
        projectName: encodeProjectName(projectName),
      })}
      method="patch"
      transform={() => ({ merged_projects: selected })}
      options={{ preserveScroll: true }}
      onSuccess={() => (open = false)}
    >
      {#snippet children({ processing })}
        <Button type="button" variant="dark" onclick={() => (open = false)}>
          Cancel
        </Button>
        <Button type="submit" variant="primary" disabled={processing}>
          Save
        </Button>
      {/snippet}
    </Form>
  {/snippet}
</Modal>
