---
title: Capy
sidebar: { icon: "/images/editor-icons/capy-32.webp" }
---
![Capy](../../public/images/editor-icons/capy-128.png)

Capy is an AI coding agent that runs threads on cloud machines or your own computer. The Hackatime plugin for Capy sends a heartbeat while Capy works, so that time counts as AI coding in Hackatime.

## Step 1: Make a Hackatime account

Go to [Hackatime](https://hackatime.hackclub.com) and make an account. Then log in.

## Step 2: Get your API key

Open the [API key page](https://hackatime.hackclub.com/api-key) and copy your key. If you already ran the [setup flow](https://hackatime.hackclub.com/setup), the key is also in `~/.wakatime.cfg`.

## Step 3: Add the Hackatime plugin to Capy

Open [Capy's plugin settings](https://capy.ai/settings/mcp?github=https://github.com/hackclub/hackatime/tree/main/integrations/capy-hackatime) and add the plugin from the Hackatime repository. Pick **Only me** for **Access** and choose the project you want to track.

The plugin uses Capy agent hooks. On a paired device, open **Settings → Devices** and approve the Hackatime plugin's hooks under **Plugin hooks** before starting a thread.

## Step 4: Give the plugin your API key

In Capy, open your project's **Environment variables** page, go to the **Personal** tab and add:

```text
HACKATIME_API_KEY=your_api_key
```

You can set `HACKATIME_API_URL` too, but it is optional and defaults to `https://hackatime.hackclub.com/api/hackatime/v1`.

On a paired device, the plugin also reads `api_key` and `api_url` from your existing `~/.wakatime.cfg`, so running the Hackatime setup flow is enough there.

## What gets tracked

Capy sends a heartbeat when a run starts, when you prompt it, before and after each tool call, every 60 seconds while a run is active and when it finishes a turn. The periodic heartbeat covers long tool calls and model reasoning between events, stops when the turn ends and expires if Capy stops sending hook events so idle time between turns is not counted. Every heartbeat is marked as `ai coding` with the editor set to Capy, and includes:

- the file path for file tools (`edit`, `write`, `read`, `apply_patch`), or `Capy` for other tools
- the project name from the repository folder, or the first line of `.wakatime-project`
- the current git branch, thread session ID, operating system and machine name
- the timestamp

File contents, prompts, shell commands and command output are not sent.

If `include_only_with_project_file = true` is set in `~/.wakatime.cfg`, the plugin only sends heartbeats for repositories that contain a `.wakatime-project` file.

Heartbeat requests time out after two seconds. If Hackatime cannot be reached, the plugin pauses sending for 60 seconds so Capy tool calls are not slowed down.

## Troubleshooting

- **No time is showing up:** Make sure `HACKATIME_API_KEY` is set as a personal environment variable for the Capy project, or that `~/.wakatime.cfg` has your key on a paired device. On a paired device, also check the plugin's hooks are approved in **Settings → Devices**.
- **The key was added while a cloud thread was running:** personal environment variables are injected when a machine boots, so start a new thread or restart the machine after adding the key.
- **Still stuck?** Ask for help in [Hack Club Slack](https://hackclub.slack.com) in the #hackatime-help channel.

## Next steps

Once configured, your Capy time will appear under **AI Coding** on your [Hackatime dashboard](https://hackatime.hackclub.com).
