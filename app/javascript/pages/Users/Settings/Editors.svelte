<script module lang="ts">
  import settingsLayout from "./layout";
  export const layout = settingsLayout;
</script>

<script lang="ts">
  import TextInput from "../../../components/TextInput.svelte";
  import { Form } from "@inertiajs/svelte";
  import Button from "../../../components/Button.svelte";
  import Select from "../../../components/Select.svelte";
  import SectionCard from "./components/SectionCard.svelte";
  import CheckboxField from "../../../components/CheckboxField.svelte";
  import FormField from "../../../components/FormField.svelte";
  import { settingsEditors } from "../../../api";

  type Props = {
    user: {
      hackatime_extension_text_type: string;
      hackatime_extension_text_template: string;
      show_goals_in_statusbar: boolean;
    };
    options: {
      extension_text_types: Array<{ label: string; value: string }>;
    };
  };

  let { user, options }: Props = $props();

  let goalsDisabled = $derived(
    user.hackatime_extension_text_type !== "simple_text",
  );
</script>

<svelte:head>
  <title>Editors · Settings | Hackatime</title>
</svelte:head>

<SectionCard
  id="user_hackatime_extension"
  title="Extension Display"
  description="Choose how coding time appears in the extension status text."
>
  <Form
    id="editors-extension-form"
    action={settingsEditors.update.path()}
    method="patch"
    class="space-y-4"
    options={{ preserveScroll: true }}
  >
    <FormField inputId="extension_type" label="Display style">
      <Select
        id="extension_type"
        name="user[hackatime_extension_text_type]"
        bind:value={user.hackatime_extension_text_type}
        items={options.extension_text_types}
      />
    </FormField>
    {#if user.hackatime_extension_text_type === "custom_text"}
      <FormField inputId="extension_template" label="Custom status text">
        <TextInput
          id="extension_template"
          name="user[hackatime_extension_text_template]"
          bind:value={user.hackatime_extension_text_template}
          maxlength="100"
          placeholder={'Coding for {time} today!'}
        />
        <p class="mt-2 text-xs text-surface-content">
          Use &#123;time&#125; to insert your tracked coding time.
        </p>
      </FormField>
    {/if}
    <CheckboxField
      name="user[show_goals_in_statusbar]"
      bind:checked={user.show_goals_in_statusbar}
      disabled={goalsDisabled}
      align="start"
      label="Show daily goal in status bar"
      description={`Appends your daily goal target (e.g. "30m goal") next to your tracked time. Only applies when display style is "Simple text".`}
    />
  </Form>

  {#snippet footer()}
    <Button type="submit" variant="primary" form="editors-extension-form">
      Save extension settings
    </Button>
  {/snippet}
</SectionCard>
