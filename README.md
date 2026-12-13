<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Actions Tray icon">
</p>

<h1 align="center">Actions Tray</h1>

<p align="center">
  Watch GitHub Actions runs from your macOS menu bar, without keeping a browser tab open.
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-dark.png">
    <img src="docs/screenshot-light.png" width="466" alt="Actions Tray showing workflow runs for two repositories">
  </picture>
</p>

## Menu bar icon

The icon summarizes runs matching your filters across all watched repositories. A warning takes priority over running, failed, waiting and passing states, in that order.

| Icon | Meaning |
| :---: | --- |
| ⚠️ | Data is stale or unavailable. Open the menu for the affected repository and its last successful check. |
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/tray/idle-dark.png"><img src="docs/tray/idle-light.png" width="56" height="26" alt="idle icon"></picture> | No matching runs, no repositories, or the first refresh is still pending. |
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/tray/passing-dark.png"><img src="docs/tray/passing-light.png" width="56" height="26" alt="passing icon"></picture> | All good. The latest completed runs on watched branches passed, were skipped or were cancelled. |
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/tray/running-dark.png"><img src="docs/tray/running-light.png" width="56" height="26" alt="running icon"></picture> | Runs are queued or in progress. The number is how many. |
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/tray/failed-dark.png"><img src="docs/tray/failed-light.png" width="56" height="26" alt="failed icon"></picture> | A workflow's latest run failed. |
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/tray/approval-dark.png"><img src="docs/tray/approval-light.png" width="56" height="26" alt="approval icon"></picture> | A run is waiting for approval, such as a protected environment deployment. |

## Features

- **Needs attention** groups current failures and pending approvals at the top. Expand a failure to open the failed job or step on GitHub.
- **Repository boards** keep every matching active run visible and show the latest completed result per workflow and branch. Use **Show history** for other recent results.
- **Filters** narrow the board, menu bar status and alerts by branch, workflow, author or **My work**.
- **Notifications** can cover all completions, failures and recoveries, failures only, or none. A recovery is the first success after a failure on the same workflow and branch.
- **Quick actions** let you open a run with a click. Right-click to copy its link, cancel it or re-run failed jobs.
- **Adaptive refresh** checks every 30 seconds when idle and every 5 seconds during active runs. It revalidates cached results and backs off after errors or rate limits.
- **GitHub CLI support** picks up your existing `gh` login automatically.
- **App updates** use [Sparkle in signed releases](docs/updates.md). Other builds link to GitHub Releases in Settings.

## Install

Requires macOS 15 or later.

### Download

1. Grab `ActionsTray-<version>.zip` from the [latest release](../../releases/latest) and move `ActionsTray.app` to `/Applications`.
2. The app isn't notarized, so macOS blocks the first launch. Either open it, then go to **System Settings → Privacy & Security** and click **Open Anyway**, or clear the quarantine flag:

   ```sh
   xattr -dr com.apple.quarantine /Applications/ActionsTray.app
   ```

### Build from source

Requires Xcode 26 or later.

```sh
git clone <this repo>
cd actions-tray
scripts/build-app.sh --install
```

This builds a universal (Apple silicon + Intel) app, copies it to `/Applications` and launches it. Without `--install` the app is left in `build/`.

## Usage

Right-click or Control-click the menu bar icon to **Quit Actions Tray**.

To get started, click the icon in the menu bar, open **Settings** (gear icon) and add repositories as `owner/repo` or by pasting a GitHub URL.

### Choose what to watch

Click the filter icon next to a repository name. Filters combine and persist across launches. **Author** matches the actor who triggered the run. **My work** matches your GitHub login or a linked open pull request you authored. When GitHub omits the pull request link, only the actor can match. Use **Clear filters** to restore the full board.

The board starts with the latest 100 runs per repository. On larger repositories, the app also scans for older pending runs on the first refresh and at the first check after each two-minute interval. It follows them to completion. The history list and filter choices reflect loaded runs.

### Authentication

Actions Tray looks for a token in this order:

1. A personal access token saved in Settings (stored in your Keychain).
2. The GitHub CLI: if you've run `gh auth login`, there's nothing else to do.

A [fine-grained token](https://github.com/settings/personal-access-tokens/new) needs **Actions: read** on the repositories you watch, or **Actions: read and write** to cancel and re-run from the app. **My work** also needs **Pull requests: read** to look up linked pull requests. A classic token needs the `repo` scope for private repositories.

The token is only ever sent to `api.github.com`.

### Settings

| Setting | Default |
| --- | --- |
| Idle refresh interval | 30 seconds |
| Notifications | All finished runs |
| Launch at login | Off (works when the app is in `/Applications`) |

## Development

```sh
swift build                    # debug build
swift test                     # offline regression tests
scripts/build-app.sh           # release app bundle in build/
swift scripts/make-icon.swift  # regenerate the pixel-art icon
```

The app is a SwiftPM executable using SwiftUI's `MenuBarExtra`; `scripts/build-app.sh` wraps it into an app bundle with an ad-hoc signature.

Pushing a `v*` tag builds the app and publishes a GitHub release with the zipped bundle. Follow the [update signing guide](docs/updates.md) to enable automatic updates.

## License

[MIT](LICENSE)
