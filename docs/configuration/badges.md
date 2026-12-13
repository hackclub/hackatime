---
title: Badges
---

A project badge shows how much time you have spent on a project, for example in your repository's README. Get a ready-made badge URL from [Settings → Badges](https://hackatime.hackclub.com/my/settings/badges). Badges only work when public stats are enabled.

## Badge for one project

Use `project/` followed by the exact project name, as it appears in Hackatime:

```text
https://hackatime.hackclub.com/api/v1/badge/YOUR_ID/project/hackatime
```

Replace `YOUR_ID` with your Slack ID or username. URL-encode any spaces or special characters in the name, so `Pokemon Hackpad` becomes `Pokemon%20Hackpad`. Names that differ only by a space or a dash are separate projects with separate badges.

## Badge for several projects

Separate project names with commas to show their combined time, like the project filter on your dashboard:

```text
.../api/v1/badge/YOUR_ID/project/Pokemon%20Hackpad,Pokemon-Hackpad
```

If a project name contains a comma, encode that comma as `%2C`. In [Settings → Badges](https://hackatime.hackclub.com/my/settings/badges), pick more than one project to get this URL.

## Badge for a GitHub repository

Use `repo/` followed by the repository owner and name:

```text
https://hackatime.hackclub.com/api/v1/badge/YOUR_ID/repo/hackclub/hackatime
```

This badge adds up the time of every project you have linked to that repository on the [Projects](https://hackatime.hackclub.com/my/projects) page. That keeps the total right when you rename a project or track the same repository under more than one name.

## Customise the badge

Badges are drawn by [shields.io](https://shields.io). Add these options to the end of the URL:

- `label` changes the text on the left. The default is `hackatime`.
- `color` changes the colour on the right. The default is `blue`.
- `aliases` adds the time of other projects, as a comma-separated list of names.
- Other shields.io options, such as `style` or `logo`, are passed straight through.

For example, to get a flat badge with a green value:

```text
.../api/v1/badge/YOUR_ID/repo/hackclub/hackatime?style=flat&color=green
```

## Older badge URLs

Badges without `project/` or `repo/`, such as `/api/v1/badge/YOUR_ID/hackatime` or `/api/v1/badge/YOUR_ID/hackclub/hackatime`, keep working. Hackatime first looks for a project with that exact name, then treats an `owner/repo` path like a `repo/` badge.
