<script module lang="ts">
  import settingsLayout from "./layout";
  export const layout = settingsLayout;
</script>

<script lang="ts">
  import { Form } from "@inertiajs/svelte";
  import { untrack } from "svelte";
  import Button from "../../../components/Button.svelte";
  import Select from "../../../components/Select.svelte";
  import SectionCard from "./components/SectionCard.svelte";
  import FormField from "../../../components/FormField.svelte";
  import MultiSelectCombobox from "../../../components/MultiSelectCombobox.svelte";
  import { settingsPrivacy } from "../../../api";

  type Props = {
    badge_themes: string[];
    badges: {
      general_badge_url: string;
      project_badge_base_url?: string | null;
      // repo_path is the badge path: "repo/<owner>/<name>" or "project/<name>".
      projects: Array<{ display_name: string; repo_path: string }>;
      markscribe_template: string;
      markscribe_reference_url: string;
      markscribe_preview_image_url: string;
      heatmap_badge_url: string;
      heatmap_config_url: string;
      hackabox_repo_url: string;
      hackabox_preview_image_url: string;
    };
    allow_public_stats_lookup: boolean;
  };

  // Matches MAX_LISTED_PROJECTS in Api::V1::BadgesController.
  const MAX_BADGE_PROJECTS = 20;

  let { badge_themes, badges, allow_public_stats_lookup }: Props = $props();

  let selectedTheme = $state(
    untrack(() =>
      badge_themes.includes("darcula")
        ? "darcula"
        : badge_themes[0] || "default",
    ),
  );
  let selectedProjects = $state(
    untrack(() => badges.projects.slice(0, 1).map((p) => p.display_name)),
  );

  // One project keeps its own badge path; several are joined with commas,
  // like the dashboard's project filter.
  const selectedProjectPath = $derived.by(() => {
    if (selectedProjects.length > MAX_BADGE_PROJECTS) return "";
    if (selectedProjects.length === 1) {
      return badges.projects.find((p) => p.display_name === selectedProjects[0])
        ?.repo_path;
    }
    if (selectedProjects.length === 0) return "";

    const names = selectedProjects.map((name) =>
      name.split("/").map(encodeURIComponent).join("/"),
    );
    return `project/${names.join(",")}`;
  });

  const badgeUrl = $derived.by(() => {
    const url = new URL(badges.general_badge_url);
    url.searchParams.set("theme", selectedTheme);
    return url.toString();
  });

  const projectBadgeUrl = $derived(
    badges.project_badge_base_url && selectedProjectPath
      ? `${badges.project_badge_base_url}${selectedProjectPath}`
      : "",
  );
</script>

{#snippet badgePreview(src: string, alt: string, url: string)}
  <div class="rounded-md border border-surface-200 bg-darker p-4">
    <img {src} {alt} class="settings-image-outline max-w-full rounded" />
    <pre class="mt-3 overflow-x-auto text-xs text-surface-content">{url}</pre>
  </div>
{/snippet}

<svelte:head>
  <title>Badges · Settings | Hackatime</title>
</svelte:head>

{#if !allow_public_stats_lookup}
  <div
    class="rounded-2xl border border-warning/30 bg-warning/10 p-4 text-sm text-surface-content"
  >
    <p class="font-medium">Public stats are disabled</p>
    <p class="mt-1 text-muted">
      Badges require public stats to be enabled so they can be viewed by others.
      Enable public stats to use badges.
    </p>
    <Form
      action={settingsPrivacy.update.path()}
      method="patch"
      options={{ preserveScroll: true }}
    >
      {#snippet children({ processing })}
        <input
          type="hidden"
          name="user[allow_public_stats_lookup]"
          value="true"
        />
        <Button
          type="submit"
          variant="primary"
          size="sm"
          class="mt-3"
          disabled={processing}
        >
          {processing ? "Enabling public stats..." : "Enable public stats"}
        </Button>
      {/snippet}
    </Form>
  </div>
{/if}

<div
  class={allow_public_stats_lookup
    ? "space-y-5"
    : "space-y-5 pointer-events-none opacity-50"}
>
  <SectionCard
    id="user_stats_badges"
    title="Stats Badges"
    description="Generate links for profile badges that display your coding stats."
    wide
  >
    <div class="space-y-4">
      <FormField inputId="badge_theme" label="Theme">
        <Select
          id="badge_theme"
          bind:value={selectedTheme}
          items={badge_themes.map((theme) => ({
            value: theme,
            label: theme,
          }))}
        />
      </FormField>

      {@render badgePreview(
        badgeUrl,
        "General coding stats badge preview",
        badgeUrl,
      )}
    </div>

    {#if badges.projects.length > 0 && badges.project_badge_base_url}
      <div class="mt-6 border-t border-surface-200 pt-6">
        <MultiSelectCombobox
          label="Projects"
          placeholder="Choose projects..."
          emptyText="No projects found"
          options={badges.projects.map((p) => ({
            value: p.display_name,
            label: p.display_name,
          }))}
          bind:selected={selectedProjects}
        />
        <p class="mt-2 text-xs text-muted">
          Pick more than one project to show their combined time, up to {MAX_BADGE_PROJECTS}.
        </p>
        {#if selectedProjects.length > MAX_BADGE_PROJECTS}
          <p class="mt-2 text-xs text-warning">
            A badge can combine at most {MAX_BADGE_PROJECTS} projects. Remove {selectedProjects.length -
              MAX_BADGE_PROJECTS} to get a URL.
          </p>
        {/if}
        {#if projectBadgeUrl}
          <div class="mt-4">
            {@render badgePreview(
              projectBadgeUrl,
              "Project stats badge preview",
              projectBadgeUrl,
            )}
          </div>
        {/if}
      </div>
    {/if}
  </SectionCard>

  <SectionCard
    id="user_markscribe"
    title="Markscribe Template"
    description="Use this snippet with markscribe to include your coding stats in a README."
    wide
  >
    <div class="rounded-md border border-surface-200 bg-darker p-4">
      <pre
        class="overflow-x-auto text-sm text-surface-content">{badges.markscribe_template}</pre>
    </div>
    <p class="mt-3 text-sm text-muted">
      Reference:
      <a
        href={badges.markscribe_reference_url}
        target="_blank"
        class="text-primary underline"
      >
        markscribe template docs
      </a>
    </p>
    <img
      src={badges.markscribe_preview_image_url}
      alt="Example markscribe output"
      class="settings-image-outline mt-4 w-full max-w-3xl rounded-md"
    />
  </SectionCard>

  <SectionCard
    id="user_heatmap"
    title="Activity Heatmap"
    description="A customizable heatmap for your coding activity."
    wide
  >
    <p class="text-sm text-muted">
      Configuration:
      <a
        class="text-primary underline"
        href={badges.heatmap_config_url}
        target="_blank">open heatmap builder</a
      >
    </p>
    <div class="mt-4 rounded-md border border-surface-200 bg-darker p-4 pb-3">
      <a href={badges.heatmap_config_url} target="_blank" class="block">
        <img
          src={badges.heatmap_badge_url}
          alt="Heatmap badge preview"
          class="settings-image-outline max-w-full"
        />
      </a>
      <pre
        class="mt-2 overflow-x-auto text-xs text-surface-content">{badges.heatmap_badge_url}</pre>
    </div>
  </SectionCard>

  <SectionCard
    id="user_hackabox"
    title="Hackabox Gist"
    description="Fork the Hackabox template repository to create a pinned profile gist with your coding stats, updated daily."
    wide
  >
    <p class="mt-3 text-sm text-muted">
      Reference:
      <a
        href={badges.hackabox_repo_url}
        target="_blank"
        class="text-primary underline"
      >
        hackabox setup instructions
      </a>
    </p>
    <img
      src={badges.hackabox_preview_image_url}
      alt="Example hackabox output"
      class="settings-image-outline mt-4 w-full max-w-3xl rounded-md"
    />
  </SectionCard>
</div>
