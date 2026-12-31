<script lang="ts">
  import { Form, Link } from "@inertiajs/svelte";
  import Button from "../../components/Button.svelte";
  import ValueRing from "../../components/ValueRing.svelte";
  import type { LeaderboardExtraCell } from "../../types";
  import { adminExtensionPages } from "../../api";

  type Person = {
    id: number;
    display_name: string;
    avatar_url: string | null;
    profile_path: string | null;
    detail: string;
    values: (LeaderboardExtraCell & { label: string })[];
    link: { label: string; href: string };
  };

  type Setting = {
    label: string;
    value: number;
    min: number;
    max: number;
    hints: Record<string, string>;
  };

  let {
    id,
    title,
    description,
    empty_text,
    people,
    setting,
  }: {
    id: string;
    title: string;
    description: string;
    empty_text: string;
    people: Person[];
    setting?: Setting | null;
  } = $props();

  let value = $state(0);
  $effect(() => {
    if (setting) value = setting.value;
  });
</script>

<svelte:head>
  <title>{title} · Admin | Hackatime</title>
</svelte:head>

<div class="mx-auto max-w-5xl space-y-6">
  <header class="flex items-start justify-between gap-4">
    <div>
      <h1 class="text-2xl font-bold text-surface-content sm:text-3xl">
        {title}
      </h1>
      <p class="mt-2 text-sm text-muted">{description}</p>
    </div>
    <div
      class="shrink-0 rounded-full border border-surface-200 px-3 py-1 text-sm text-muted tabular-nums"
    >
      {people.length}
      {people.length === 1 ? "person" : "people"}
    </div>
  </header>

  {#if setting}
    <Form
      action={adminExtensionPages.update.path({ id })}
      method="patch"
      options={{ preserveScroll: true }}
      class="rounded-xl border border-surface-200 bg-elevated p-4"
    >
      {#snippet children({ processing }: { processing: boolean })}
        <div class="flex items-baseline justify-between gap-4">
          <label
            for="extension-setting"
            class="text-sm font-medium text-surface-content"
            >{setting.label}</label
          >
          <output
            for="extension-setting"
            class="text-lg font-semibold text-surface-content tabular-nums"
            >{value}%</output
          >
        </div>
        <input
          id="extension-setting"
          type="range"
          name="value"
          min={setting.min}
          max={setting.max}
          bind:value
          aria-describedby="extension-setting-hint"
          class="mt-3 w-full cursor-pointer accent-primary"
        />
        <div class="mt-3 flex items-center justify-between gap-4">
          <p
            id="extension-setting-hint"
            class="text-sm text-muted tabular-nums"
          >
            {setting.hints[value]}
          </p>
          <Button
            type="submit"
            size="sm"
            class="shrink-0"
            disabled={processing || value === setting.value}
            >{processing ? "Saving..." : "Save"}</Button
          >
        </div>
      {/snippet}
    </Form>
  {/if}

  {#if people.length === 0}
    <div
      class="rounded-xl border border-dashed border-surface-200 py-16 text-center text-sm text-muted"
    >
      {empty_text}
    </div>
  {:else}
    <ul
      class="divide-y divide-surface-200 overflow-hidden rounded-xl border border-surface-200 bg-elevated"
    >
      {#each people as person (person.id)}
        <li
          class="flex flex-col gap-3 p-4 sm:flex-row sm:items-center sm:justify-between"
        >
          <div class="flex min-w-0 items-center gap-3">
            {#if person.avatar_url}
              <img
                src={person.avatar_url}
                alt=""
                loading="lazy"
                class="size-9 shrink-0 rounded-full border border-surface-200"
              />
            {/if}
            <div class="min-w-0">
              {#if person.profile_path}
                <Link
                  href={person.profile_path}
                  class="block truncate font-medium text-blue hover:underline"
                  >{person.display_name}</Link
                >
              {:else}
                <span class="block truncate font-medium text-surface-content"
                  >{person.display_name}</span
                >
              {/if}
              <p class="mt-0.5 text-sm text-muted">{person.detail}</p>
            </div>
          </div>
          <div
            class="flex shrink-0 flex-wrap items-center justify-between gap-2 sm:gap-4"
          >
            <div class="flex flex-wrap gap-3 sm:gap-4">
              {#each person.values as value (value.label)}
                <div class="flex items-center gap-2">
                  <ValueRing cell={value} />
                  <span class="text-xs whitespace-nowrap text-muted"
                    >{value.label}</span
                  >
                </div>
              {/each}
            </div>
            <Button
              href={person.link.href}
              native
              target="_blank"
              rel="noopener noreferrer"
              variant="surface"
              size="sm"
              aria-label={`${person.link.label}: ${person.display_name}`}
              >{person.link.label}</Button
            >
          </div>
        </li>
      {/each}
    </ul>
  {/if}
</div>
