<script module lang="ts">
  import settingsLayout from "./layout";
  export const layout = settingsLayout;
</script>

<script lang="ts">
  import { router } from "@inertiajs/svelte";
  import { secondsToDisplay } from "../../../utils";
  import Button from "../../../components/Button.svelte";
  import Modal from "../../../components/Modal.svelte";
  import MultiSelectCombobox from "../../../components/MultiSelectCombobox.svelte";
  import Select from "../../../components/Select.svelte";
  import SectionCard from "./components/SectionCard.svelte";
  import { settingsGoals } from "../../../api";

  type ProgrammingGoal = {
    id: string;
    period: "day" | "week" | "month";
    target_seconds: number;
    languages: string[];
    projects: string[];
  };

  type Props = {
    programming_goals: ProgrammingGoal[];
    options: {
      goals: {
        periods: Array<{ label: string; value: string }>;
        preset_target_seconds: number[];
        selectable_languages: Array<{ label: string; value: string }>;
        selectable_projects: Array<{ label: string; value: string }>;
      };
    };
    goal_form?: {
      open: boolean;
      mode: "create" | "edit";
      goal_id: string | null;
      period: string;
      target_seconds: number;
      languages: string[];
      projects: string[];
      errors: string[];
    } | null;
  };

  // Matches Goal::MAX_GOALS, which the server enforces.
  const MAX_GOALS = 5;
  const QUICK_TARGETS = [
    { label: "15m", seconds: 900 },
    { label: "30m", seconds: 1800 },
    { label: "1h", seconds: 3600 },
    { label: "2h", seconds: 7200 },
    { label: "4h", seconds: 14400 },
  ];
  const UNIT_OPTIONS = [
    { value: "minutes", label: "Minutes" },
    { value: "hours", label: "Hours" },
  ];
  const PERIOD_LABELS: Record<ProgrammingGoal["period"], string> = {
    day: "Daily",
    week: "Weekly",
    month: "Monthly",
  };

  let { programming_goals, options, goal_form }: Props = $props();

  const goals = $derived(programming_goals || []);
  const hasReachedGoalLimit = $derived(goals.length >= MAX_GOALS);

  const defaultPeriod = () =>
    (options.goals.periods[0]?.value as ProgrammingGoal["period"]) || "day";

  // goal is the goal being edited, or null when creating one. errors belong to
  // this opening of the modal only. The modal is closed when this whole
  // object is null.
  let goalModal = $state<{
    goal: ProgrammingGoal | null;
    errors: string[];
  } | null>(null);
  let targetAmount = $state(30);
  let targetUnit = $state<"minutes" | "hours">("minutes");
  let selectedPeriod = $state<ProgrammingGoal["period"]>(defaultPeriod());
  let selectedLanguages = $state<string[]>([]);
  let selectedProjects = $state<string[]>([]);
  let submitting = $state(false);

  // After a rejected save the server sends goal_form, so reopen the modal with
  // what was submitted and the errors.
  $effect(() => {
    if (!goal_form?.open) {
      goalModal = null;
      return;
    }
    const editedGoal =
      goal_form.mode === "edit" && goal_form.goal_id
        ? (goals.find((g) => g.id === goal_form.goal_id) ?? null)
        : null;
    openModal(
      editedGoal,
      {
        period:
          (goal_form.period as ProgrammingGoal["period"]) || defaultPeriod(),
        target_seconds: goal_form.target_seconds || 1800,
        languages: goal_form.languages || [],
        projects: goal_form.projects || [],
      },
      goal_form.errors,
    );
  });

  const currentTargetSeconds = $derived(
    Math.round(Number(targetAmount) * (targetUnit === "hours" ? 3600 : 60)),
  );

  function scopeSubtitle(goal: ProgrammingGoal) {
    const parts = [];
    if (goal.languages.length > 0)
      parts.push(`Languages: ${goal.languages.join(", ")}`);
    if (goal.projects.length > 0)
      parts.push(`Projects: ${goal.projects.join(", ")}`);
    return parts.join(" AND ") || "All programming activity";
  }

  function setFromSeconds(seconds: number) {
    const unit = seconds % 3600 === 0 ? "hours" : "minutes";
    targetUnit = unit;
    targetAmount = unit === "hours" ? seconds / 3600 : seconds / 60;
  }

  function openModal(
    goal: ProgrammingGoal | null,
    fields: Omit<ProgrammingGoal, "id">,
    errors: string[] = [],
  ) {
    selectedPeriod = fields.period;
    setFromSeconds(fields.target_seconds);
    selectedLanguages = [...fields.languages];
    selectedProjects = [...fields.projects];
    goalModal = { goal, errors };
  }

  function openCreateModal() {
    openModal(null, {
      period: defaultPeriod(),
      target_seconds: options.goals.preset_target_seconds[0] || 1800,
      languages: [],
      projects: [],
    });
  }

  function submit(
    method: "patch" | "post" | "delete",
    url: string,
    data: Record<string, unknown> = {},
  ) {
    if (submitting) return;
    submitting = true;
    const visitOptions = {
      preserveScroll: true,
      onSuccess: () => {
        goalModal = null;
      },
      onFinish: () => {
        submitting = false;
      },
    };
    if (method === "delete") {
      router.delete(url, visitOptions);
    } else {
      router[method](url, data as never, visitOptions);
    }
  }

  function saveGoal(editingGoal: ProgrammingGoal | null) {
    const data = {
      goal: {
        period: selectedPeriod,
        target_seconds: currentTargetSeconds,
        languages: selectedLanguages,
        projects: selectedProjects,
      },
    };
    if (editingGoal) {
      submit(
        "patch",
        settingsGoals.update.path({ goalId: editingGoal.id }),
        data,
      );
    } else {
      submit("post", settingsGoals.create.path(), data);
    }
  }
</script>

<svelte:head>
  <title>Goals · Settings | Hackatime</title>
</svelte:head>

<SectionCard
  id="user_programming_goals"
  title="Programming Goals"
  description={`Set up to ${MAX_GOALS} goals for your daily, weekly, or monthly coding targets.`}
  footerClass="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between"
>
  <div class="flex items-center justify-between gap-3">
    <p
      class="text-xs font-semibold uppercase tracking-wider text-secondary/80 sm:text-sm"
    >
      {goals.length} Active Goal{goals.length === 1 ? "" : "s"}
    </p>
  </div>

  {#if goals.length === 0}
    <div
      class="mt-4 rounded-md border border-surface-200 bg-darker/30 px-4 py-5 text-center"
    >
      <p class="text-sm text-muted">
        Set a goal to track your coding consistency.
      </p>
    </div>
  {:else}
    <div
      class="mt-4 overflow-hidden rounded-md border border-surface-200 bg-darker/30"
    >
      {#each goals as goal (goal.id)}
        <article
          class="flex flex-wrap items-start justify-between gap-3 border-b border-surface-200 px-4 py-3 last:border-b-0"
        >
          <div class="min-w-0">
            <p class="text-sm font-semibold text-surface-content">
              {PERIOD_LABELS[goal.period]}: {secondsToDisplay(
                goal.target_seconds,
              )}
            </p>
            <p class="mt-1 truncate text-xs text-muted">
              {scopeSubtitle(goal)}
            </p>
          </div>
          <div class="flex items-center gap-2">
            <Button
              type="button"
              variant="surface"
              size="xs"
              class="rounded-md"
              onclick={() => openModal(goal, goal)}
              disabled={submitting}
            >
              Edit
            </Button>
            <Button
              type="button"
              variant="surface"
              size="xs"
              class="rounded-md"
              onclick={() =>
                submit(
                  "delete",
                  settingsGoals.destroy.path({ goalId: goal.id }),
                )}
              disabled={submitting}
            >
              Delete
            </Button>
          </div>
        </article>
      {/each}
    </div>
  {/if}

  {#snippet footer()}
    <p class="text-sm text-muted">
      {#if hasReachedGoalLimit}
        Goal limit reached. Delete an existing goal before adding another.
      {:else}
        Add a goal to stay accountable across languages and projects.
      {/if}
    </p>
    <Button
      type="button"
      variant="primary"
      class="rounded-md px-3 py-2"
      onclick={openCreateModal}
      disabled={hasReachedGoalLimit || submitting}
    >
      New goal
    </Button>
  {/snippet}
</SectionCard>

<Modal
  data={goalModal && { ...goalModal, submitting }}
  onClose={() => (goalModal = null)}
  title={goalModal?.goal ? "Edit target" : "Set a new target"}
  maxWidth="max-w-2xl"
  bodyClass="mb-6"
  hasBody
  hasActions
>
  {#snippet body({ errors })}
    <div class="space-y-4">
      <div
        class="grid grid-cols-1 gap-3 sm:grid-cols-[auto_auto_auto_auto] sm:items-center"
      >
        <span class="text-sm text-surface-content">I want to code for</span>
        <input
          type="number"
          min="1"
          step="1"
          bind:value={targetAmount}
          class="w-24 rounded-md border border-surface-200 bg-input px-3 py-2 text-sm text-surface-content focus:border-primary focus:outline-none"
        />
        <Select
          id="goal_target_unit"
          bind:value={targetUnit}
          items={UNIT_OPTIONS}
        />
        <div class="flex items-center gap-2">
          <span class="text-sm text-muted">per</span>
          <Select
            id="goal_period"
            bind:value={selectedPeriod}
            items={options.goals.periods}
          />
        </div>
      </div>

      <div class="flex flex-wrap gap-2">
        {#each QUICK_TARGETS as q}
          {@const isActive = q.seconds === currentTargetSeconds}
          <Button
            type="button"
            variant={isActive ? "primary" : "surface"}
            size="xs"
            class={isActive
              ? "rounded-full ring-2 ring-primary/40 ring-offset-1 ring-offset-surface"
              : "rounded-full"}
            onclick={() => setFromSeconds(q.seconds)}
          >
            {q.label}
          </Button>
        {/each}
      </div>

      <div class="grid grid-cols-1 gap-3 md:grid-cols-2">
        <MultiSelectCombobox
          label="Languages (optional)"
          placeholder="Filter by language..."
          emptyText="No languages found"
          options={options.goals.selectable_languages}
          bind:selected={selectedLanguages}
        />
        <MultiSelectCombobox
          label="Projects (optional)"
          placeholder="Filter by project..."
          emptyText="No projects found"
          options={options.goals.selectable_projects}
          bind:selected={selectedProjects}
        />
      </div>

      {#if errors.length > 0}
        <p
          class="rounded-md border border-red/40 bg-red/10 px-3 py-2 text-xs text-red"
        >
          {errors.join(", ")}
        </p>
      {/if}
    </div>
  {/snippet}

  {#snippet actions({ goal, submitting })}
    <div class="flex flex-col-reverse gap-3 sm:flex-row sm:justify-end">
      <Button
        type="button"
        variant="dark"
        class="h-10 rounded-md border border-surface-300 text-muted"
        onclick={() => (goalModal = null)}
      >
        Cancel
      </Button>
      <Button
        type="button"
        variant="primary"
        class="h-10 rounded-md"
        onclick={() => saveGoal(goal)}
        disabled={submitting}
      >
        {submitting ? "Saving..." : goal ? "Update Goal" : "Create Goal"}
      </Button>
    </div>
  {/snippet}
</Modal>
