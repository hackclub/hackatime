# Hackatime plugin for Capy

Sends WakaTime-compatible heartbeats to [Hackatime](https://hackatime.hackclub.com) while Capy works, so the time counts as AI coding in Hackatime.

## Install

Add the plugin from Capy's **Settings → MCP & plugins** using the GitHub folder link:

https://capy.ai/settings/mcp?github=https://github.com/hackclub/hackatime/tree/main/integrations/capy-hackatime

On a paired device, approve the plugin's hooks in **Settings → Devices → Plugin hooks**.

## Configure

Set `HACKATIME_API_KEY` as a personal environment variable for your Capy project. `HACKATIME_API_URL` is optional and defaults to `https://hackatime.hackclub.com/api/hackatime/v1`.

On a paired device, the plugin also reads `api_key` and `api_url` from your existing `~/.wakatime.cfg`.

## What gets sent

A heartbeat is sent when a run starts, when you prompt Capy, before and after each tool call, every 60 seconds while a run is active, and when a turn ends. The periodic heartbeat covers long tool calls and model reasoning between events, stops when the turn ends, and expires if Capy stops sending hook events so idle time between turns is not counted. Heartbeats are marked as `ai coding` with the editor set to `capy` and include file paths (or `Capy` for non-file tools), project name, branch, thread session ID, operating system, machine name and timestamp. File contents, prompts, shell commands and command output are not sent.

If `include_only_with_project_file = true` is set in `~/.wakatime.cfg`, only repositories containing a `.wakatime-project` file are tracked.

Heartbeat requests time out after two seconds. If Hackatime cannot be reached, the plugin pauses sending for 60 seconds so Capy tool calls are not slowed down.

## Tests

```sh
node --test integrations/capy-hackatime/lib.test.ts
```
