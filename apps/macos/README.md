# Nexus for macOS

The native macOS app. SwiftUI, Swift 6 language mode, minimum macOS 27.

## Build and run

From anywhere in the repo:

```sh
mise run macos:build   # build into apps/macos/build
mise run macos:run     # build, then launch the app
mise run macos:test    # run the unit tests
mise run macos:open    # open the project in Xcode
```

Without mise, from this folder:

```sh
xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/Nexus.app
xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug -derivedDataPath build test
```

Builds are signed to run locally, so no Apple developer team is needed.

## Project layout

| Path | What it is |
|---|---|
| `Nexus.xcodeproj` | The Xcode project: the `Nexus` app target, the `NexusTests` unit test target, the `NexusHook` hook helper and a shared `Nexus` scheme |
| `Nexus/App/` | The app, its window (a sidebar of views), its menu commands and the app delegate that runs background services |
| `Nexus/DesignSystem/` | The Swift tokens and the design system's components |
| `Nexus/GitHub/` | The GitHub client (GraphQL and REST) and the `gh` token lookup |
| `Nexus/PullRequests/` | The Pull requests view |
| `Nexus/Notifications/` | The alert style setting and the notifier, for any feature that alerts |
| `Nexus/CommentNotifications/` | Watches GitHub for new PR comments and turns them into alerts |
| `Nexus/Agents/` | The Agents view, Nexus's agent event format, the Claude Code adapter, the event socket and the `settings.json` hooks |
| `NexusHook/` | `nexus-hook`, the small C helper that agent hooks run to send their events to Nexus |
| `Nexus/Settings/` | The Settings window and its building blocks |
| `NexusTests/` | Unit tests, with Swift Testing |
| `scripts/generate_tokens.py` | Writes `Nexus/DesignSystem/Tokens.generated.swift` from the token files |

`Nexus/`, `NexusTests/` and `NexusHook/` are synchronized folders: files added, moved or
removed on disk show up in Xcode without editing `project.pbxproj`.

To add a view to the sidebar, add a case to `SidebarItem` and its view to
`AppShell`. It gets the next ⌘1–⌘9 shortcut and a View menu item.

The target turns on default `MainActor` isolation and approachable
concurrency, as new Xcode app templates do.

## UI

Follow [`DESIGN.md`](../../DESIGN.md) for every screen, and take every value
from the tokens in [`design/tokens/`](../../design/tokens/).

The app reads the tokens from `Nexus/DesignSystem/Tokens.generated.swift`:
`Color.textPrimary`, `Spacing.md`, `Radius.md`, `Size.row`, `Opacity.hover`,
and the text styles as `.textStyle(.body)`. `space.2xl` is `Spacing.xxl`.
Colors switch with the system appearance on their own. Don't edit the file:
after changing the tokens, regenerate it and commit the result.

```sh
mise run tokens         # regenerate the Swift tokens
mise run tokens:check   # fail if they're out of date
```

The script reads the tokens through `nexus.resolver.json` once per
appearance. It needs only `python3`, which comes with Xcode's command line
tools.

To review the Pull requests and Agents views' and the Settings window's states
visually, render them off-screen in dark and light mode. The renders are a test that's skipped unless
`NEXUS_RENDER_DIR` names a folder outside the repo. From this folder:

```sh
TEST_RUNNER_NEXUS_RENDER_DIR=/tmp/nexus-renders xcodebuild -project Nexus.xcodeproj \
    -scheme Nexus -derivedDataPath build test -only-testing:NexusTests/RenderSnapshots
```

The sidebar renders blank there: the off-screen capture doesn't draw its
material.

## GitHub sign-in

Nexus signs in to GitHub with the [GitHub CLI](https://cli.github.com)'s
login: it runs `gh auth token` when it loads data and keeps the token in
memory only. It never writes the token to disk, defaults or the keychain.
Install `gh` and run `gh auth login` once. Nexus looks for `gh` on `PATH`,
then in `/opt/homebrew/bin` and `/usr/local/bin`.

Running `gh` from the app means the App Sandbox is off for now.

## Settings

⌘, opens the Settings window. It's one page of sections, following the
Settings pattern in [`DESIGN.md`](../../DESIGN.md). To add settings for a new
area, add a `SettingsSection` of `SettingsRow`s to `SettingsView`.

## Comment notifications

While Nexus runs, it checks GitHub about once a minute and sends a macOS
notification when someone else:

- comments on, or reviews, a PR you opened;
- replies on a PR where you've commented, including in a review thread;
- mentions you in a PR.

It reads `GET /notifications` with GitHub's `ETag` and `Last-Modified`, so an
unchanged feed is a 304 that doesn't count against the rate limit. It waits as
long as GitHub's `X-Poll-Interval` says (at least a minute), and for each
changed PR fetches its conversation comments, review comments and reviews.
Your own comments and anything from before launch never notify. More than
three new comments in one check become one summary, such as "5 new comments on
3 PRs". Clicking a notification opens the comment on GitHub; the summary opens
github.com/notifications. Nexus never marks notifications as read.

Settings has the **Alert style**: Beep (a banner and a sound), Speak (a banner
read aloud with the Spoken Content voice) or Silent (a banner only). Beep is
the default. Settings also shows whether macOS allows Nexus's notifications,
with a link to System Settings when it doesn't, and a button to send a test
notification.

Other features that alert use the same `Notifier` and alert style: give it
an `Alert` with a title, body, spoken text and link.

To see each check, stream the debug log:

```sh
log stream --level debug --predicate 'subsystem == "com.pmpp.Nexus"'
```

## Agents

The Agents view (⌘2) lists every Claude Code session on this Mac, with its
subagents nested under it: its name, folder, branch, status (Working,
Needs me, Idle or Ended), current activity, and when it started and last
updated. A branch that names a Linear issue, such as `feature/per-102-...`,
shows `PER-102`; ↵ opens it once **Linear workspace** is set in Settings.
Sessions that need you sort first, and Nexus alerts you in the chosen alert
style when one starts waiting for you. Ended sessions are cleared after an
hour.

**Settings › Agents › Connect** shows the hook it adds to
`~/.claude/settings.json`, and adds it only when you confirm (⌘↵). It backs
the file up to `settings.json.nexus-backup` first and changes no other
setting or hook. **Disconnect** removes only Nexus's entries, which it finds
by the helper's path, and offers Undo (⌘Z).

Each hook runs `nexus-hook claude-code` from
`~/Library/Application Support/Nexus/`, a copy of the helper in the app.
It sends the hook's JSON to the `agents.sock` socket in the same folder and
always exits 0 with no output. With Nexus closed, the connect fails at once
and the hook takes a few milliseconds. Nexus accepts connections only from
your user, caps each message at 1 MiB and checks every field before using
it.

Nexus's own event format (`AgentEvent`) doesn't depend on Claude Code: to
add another agent CLI, add an `AgentSource` case and an adapter that maps its
payloads, and point its hooks at `nexus-hook <source>`.

Nexus also reads Claude Code's undocumented `~/.claude/sessions/` list, when
it's there, to fill in session names, show sessions that started before
Nexus, and end sessions whose process exited.

To try the helper by hand while Nexus runs:

```sh
echo '{"session_id":"demo","cwd":"'"$PWD"'","hook_event_name":"SessionStart"}' \
    | ~/Library/Application\ Support/Nexus/nexus-hook claude-code
```
