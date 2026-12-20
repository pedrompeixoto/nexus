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
scripts/test_app.sh
```

Builds are signed to run locally, so no Apple developer team is needed.

## Develop and test at the same time

```sh
mise run macos:dev                     # run this checkout, reloading on every change
mise run macos:dev PER-110             # the same for the worktree .worktrees/PER-110
mise run macos:qa feature/per-110-fix  # build a branch or commit and run it
```

`macos:dev` watches `Nexus/` and `NexusHook/`, rebuilds when files stop changing
and relaunches the app in the background. If a build fails it prints the errors
and leaves the last working copy open. A relaunch starts on the first screen
again. Ctrl-C stops it and quits its copy. Its comment alerts are silent,
because every running copy sends its own.

`macos:qa` builds only what's committed, from its own copy of the source, so
edits and new commits don't affect it. It prints the commit, the app and the
source folder. Run it again to test a newer commit. Builds stay in
`build/qa/` in the main checkout until you delete them. To test a feature that
writes to your home folder, add `--home <dir>`: the app uses that folder
instead, and keeps your `gh` login. Scripts it runs still get your real `HOME`.

Each copy has its own name (`Nexus Dev per-110`, `Nexus QA per-110`), bundle
identifier, settings and build folder, so they run next to each other and your
own Nexus. Both tasks run `scripts/run_app.py`.

### Let agents use the app

[agent-device](https://agent-device.dev) lets an agent read and use a running
copy of Nexus. mise installs it for this project only. Add its macOS plugin
once per clone, and give your terminal Accessibility and Screen Recording
access in System Settings if macOS asks:

```sh
mise install
mise run agent-device:setup
```

Then open a copy by its bundle identifier, with one session per agent:

```sh
mise x -- agent-device open com.pmpp.Nexus.qa.per-110 --platform macos --session qa-110
mise x -- agent-device press 'label="Refresh, Shortcut ⌘R"' --session qa-110 --settle
mise x -- agent-device screenshot /tmp/per-110.png --session qa-110
mise x -- agent-device close --session qa-110
```

`mise.toml` turns on its native macOS backend, which acts through
accessibility. It doesn't move the mouse, and the app can stay behind other
windows, so several agents can each use their own copy at once. Two agents
can't share a copy. Use `macos:qa` copies: a dev copy can restart during a
test.

The native backend can't press keyboard shortcuts, use the menu bar,
double-click or drag, and it can't select sidebar rows. To change screen, open
the command palette by typing `:`, then search and press the result:

```sh
mise x -- agent-device type ":" --session qa-110
mise x -- agent-device fill 'role="text-field"' "Dotfiles" --session qa-110 --settle
mise x -- agent-device press 'label="Dotfiles, shortcut ⌘2"' --session qa-110 --settle
```

Its plugin and state live in `.agent-device/` in the main checkout, which
every worktree shares.

## Project layout

| Path | What it is |
|---|---|
| `Nexus.xcodeproj` | The Xcode project: the `Nexus` app target, the `NexusTests` unit test target, the `NexusHook` hook helper and a shared `Nexus` scheme |
| `Nexus/AppIcon.icon` | The app icon. Edit it with Icon Composer, which comes with Xcode, and follow App icon in [`DESIGN.md`](../../DESIGN.md) |
| `Nexus/App/` | The app, its window (a sidebar of views), its menu commands and the app delegate that runs background services |
| `Nexus/CommandPalette/` | The command palette (⌘K), its fuzzy search and the registry views add to |
| `Nexus/DesignSystem/` | The Swift tokens and the design system's components |
| `Nexus/GitHub/` | The GitHub client (GraphQL and REST) and the `gh` token lookup |
| `Nexus/PullRequests/` | The Pull requests view |
| `Nexus/Reviews/` | Local pull request reviews with Claude Code: the worktree, the `claude` session in a terminal and their state |
| `Nexus/Babysitting/` | Sessions that watch your pull requests: what's new on GitHub, the restricted `claude` command with its scripts, and their state |
| `Nexus/Notifications/` | The alert style setting and the notifier, for any feature that alerts |
| `Nexus/CommentNotifications/` | Watches GitHub for new PR comments and turns them into alerts |
| `Nexus/CheckNotifications/` | Watches your PRs on GitHub for failed CI and turns it into alerts |
| `Nexus/Dotfiles/` | The Dotfiles view, its settings and the clone, pull and setup run |
| `Nexus/Agents/` | The Agents view, Nexus's agent event format, the Claude Code adapter, the event socket and the `settings.json` hooks |
| `Nexus/Agents/Telemetry/` | Receives Claude Code's telemetry and adds it up by session |
| `Nexus/Agents/Hub/` | The session cards, the Room with its pixel art, and the Transcript, Raw events and Insights pages |
| `NexusHook/` | `nexus-hook`, the small C helper that agent hooks run to send their events to Nexus |
| `Nexus/Settings/` | The Settings window and its building blocks |
| `NexusTests/` | Unit tests, with Swift Testing |
| `scripts/run_app.py` | Runs the dev and QA copies of the app |
| `scripts/test_app.sh` | Builds the tests and runs them in three copies of the app at the same time |
| `scripts/package_app.sh` | Builds the Release configuration with a version and zips it. Builds from Xcode and the other tasks say 0.0.0 |
| `scripts/next_version.sh` | Prints the version after the latest release tag, for the release form |
| `scripts/release.sh` | Tags `main` as a new version, which GitHub Actions then builds and publishes |
| `scripts/generate_tokens.py` | Writes `Nexus/DesignSystem/Tokens.generated.swift` from the token files |

`Nexus/`, `NexusTests/` and `NexusHook/` are synchronized folders: files added, moved or
removed on disk show up in Xcode without editing `project.pbxproj`.

To add a view to the sidebar, add a case to `SidebarItem` and its view to
`AppShell`. It gets the next ⌘1–⌘9 shortcut, a View menu item and a screen in
the command palette.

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

To review the Pull requests, Dotfiles and Agents views', the Settings window's
and the command palette's states
visually, render them off-screen in dark and light mode. The renders are a test that's skipped unless
`NEXUS_RENDER_DIR` names a folder outside the repo. From this folder:

```sh
TEST_RUNNER_NEXUS_RENDER_DIR=/tmp/nexus-renders xcodebuild -project Nexus.xcodeproj \
    -scheme Nexus -derivedDataPath build test -only-testing:NexusTests/RenderSnapshots
```

The sidebar renders blank there: the off-screen capture doesn't draw its
material.

## Command palette

⌘K opens the command palette from anywhere in the app, and : opens it when no
text field has focus. It follows the Command palette pattern in
[`DESIGN.md`](../../DESIGN.md): it finds every sidebar screen, the current
screen's actions and the app's actions with their shortcuts, and the items
views have loaded, such as open pull requests by title, repo or number. ↑ ↓ or
⌃p ⌃n move, ↵ runs the selected row, tab shows the selected item's actions,
and esc closes it. With an empty query it lists the 5 most recently opened
items that are still loaded, kept across launches, and the current screen's
actions.

A view adds to the palette without changing the palette's code, in two
places:

- **Items** go next to the view's model, in `AppShell`, so they're found from
  every screen even before the view first appears. Build a
  `PaletteRegistry.Source` with no screen and register it with
  `.paletteSource(...)` on the shell, as
  `PullRequestPalette.itemSource(pullRequests, recents: palette.recents)` does.
- **Actions** go in the view, with its screen, so they show only while it's
  on screen:

```swift
.paletteSource("agents", screen: .agents, actions: {
    [.action("agents/new", title: "New Agent", systemImage: "plus", shortcut: "⌘N") { … }]
})
```

The closures run each time the palette opens, so they read current data.
Actions without a screen work everywhere, as `AppPaletteActions` does for
Settings. See `PullRequestPalette` for a full example.

## Pull requests

Mine and Involved each load 25 pull requests at a time, newest update first,
and fail and retry on their own. A page is one GitHub search that starts at the
update time of the last loaded row (`updated:<=…`) instead of GitHub's cursor:
cursors are offsets, so they skip rows when a pull request closes or moves, and
they stop at 1,000 results. Involved is one search with `OR`, which needs the
`ISSUE_ADVANCED` search type.

⌘R loads each section again as far down as it was, then replaces it.

Review and CI status make the search several times slower, so they load in a
second request per page (`nodes(ids:)`). Until it arrives, a row shows
placeholder badges, or its old status after a refresh.

f opens the filters for CI, review and draft status, and F clears them. They
compare with the status in a row's badges instead of adding to the search,
because GitHub's `review:` filters depend on branch protection and can disagree
with the badges. With a filter on, pages keep loading while the end of a
section is in view, so filters cover every pull request. Nexus keeps them
between launches.

/ opens the search, which compares each word with the title, repo, number and
author. Loaded rows filter as you type. 300 ms after the last key, Nexus also
asks GitHub for matches in each section that has more pages, so old pull
requests don't wait for the pages before them. GitHub only finds whole words in
titles and whole numbers, so with a search on, pages keep loading as they do
with a filter.

Nexus loads the list at launch. It saves the first page of each section, with
statuses, in `~/Library/Application Support/Nexus/PullRequests/`, one file per
GitHub account and never with the token. At the next launch that list shows at
once, marked "Saved list" with its age, until the fresh one replaces it. The
account is `gh`'s active one (`gh config get user`). Nexus checks it on each
load and when it becomes the active app, and drops the old account's rows if it
changed. With `GH_TOKEN` or `GITHUB_TOKEN` set, it can't tell the account and
saves nothing.

## Local reviews

r reviews the selected pull request with Claude Code on this Mac, in a new window
of your terminal. t brings that session to the front, or opens it again if you
closed it, and x stops or removes the review and closes its session. The row's
button, its context menu and the command palette do the same. The first review
of a repo asks for its local clone, and Nexus remembers the folder. The row says
Needs me when the session asks you something. When a review is ready, Nexus
alerts you in the chosen alert style, and clicking the notification opens its
draft replies.

Choose the terminal for reviews and babysitters in Settings, under Agents:
Terminal, or Ghostty or iTerm2 if they're installed. A session that already
runs stays in the one it was opened in.

1. Nexus fetches the pull request's latest commit (`refs/pull/<number>/head`)
   into your clone and adds a separate worktree for it. Your branch, index and
   changes aren't touched.
2. It opens an ordinary Claude Code session there, with the review skill or
   command from your clone's `.claude/` if there is one, otherwise
   `/code-review`. The skill comes from your clone, since the pull request's own
   copy could change what the review does.
3. Once the session ends its turn with no subagents still running, Claude writes
   a reply for each finding, in the background and in a copy of the session. If
   that fails, the review's last message is the draft. If the review isn't done,
   such as when you interrupted it or the API failed, the row says Needs me until
   you go on in the session. The session stays open afterwards, so you can ask it
   more.
4. The worktree and the replies stay in
   `~/Library/Application Support/Nexus/Reviews/` until you remove the review.
   Nothing goes to GitHub until you post a reply.

d opens the finished review's draft replies: each finding with a reply to edit
(↵), post (⌘↵) or skip (s). Nexus posts exactly the text on screen, with your
`gh` login, on the finding's line. GitHub only takes comments on lines that are
part of the changes, so others go on the file, or on the pull request if the
file isn't part of them either, and then start with the file and line. Below
each reply it says which. Edits, posts and skips are kept until you remove the
review, and Nexus warns you if the pull request has new commits since.

The session uses your own Claude Code settings: your permission mode, allow rules,
hooks and MCP servers. So it's on the Agents screen once that's connected, and it
asks before it does what your settings say to ask about. It's told to only
review, but nothing else keeps it from pushing or commenting if your settings
allow that. Claude Code also reads the `.claude/` folder and `.mcp.json` of the
pull request. Its hooks run on this Mac once you trust the repo, which Claude Code
may ask only once, so only review pull requests from people you trust.

Nexus adds hooks with `--settings`, which tell it when the session got a prompt
and when a turn ended or failed (`ReviewCommand.settings`). With
`disableAllHooks` in your settings, Nexus can't tell when a review is ready. Making the worktree runs
no Git hooks.

A review goes on in its terminal when Nexus quits, and Nexus picks it up again at
the next launch. If you close the session before it's done, t goes on with it. A
review of a pull request that left the list, such as a merged one, can still be
opened or removed from the command palette.

## Babysitting

b starts a Claude Code session in your terminal that watches the selected pull
request, if it's one of yours. When CI fails or somebody comments, it proposes a
fix, a reply or both, or says that nothing needs doing. The row says Watching or
Needs me, and Nexus alerts you through the Agents screen. b then brings the terminal
to the front, and B stops it. The row's button, its context menu and the command
palette do the same.

1. Nexus makes a worktree from your clone, as for a review, and opens the
   session there. Claude Code may ask once if you trust the repo.
2. Nexus checks the pull request once a minute and writes what's new to the
   session's `inbox` folder. The session waits for that with `nexus-pr-wait`,
   so it uses no tokens in between, and reads it with `nexus-pr-event`. A `Stop`
   hook keeps it from ending a turn with an unread event or without waiting.
3. The session commits a fix in its worktree and runs the command that publishes
   it. Claude Code then shows you that exact command, with the text of a reply.
   Yes approves it, No skips it, and No with a note asks for a change.

Nexus decides what's new (`BabysitLog`): a check that failed once per commit, and
each comment once. Checks that already failed when you start count as new;
comments from before don't, and neither do your own.

Comments and logs aren't trusted, so `BabysitCommand` limits the session:

- `--restricted` makes Claude Code ignore the hooks and settings in the worktree,
  and your own allow rules.
- `git push`, `gh api` and comments always ask, whatever the agent was told.
  Merging, closing, reviewing and force-pushing are denied, and so are bypassing
  permission checks and auto mode.
- Without a question it can only read, edit files in its worktree, commit there,
  and read checks and pull requests with `gh`. Anything else asks, such as
  running the tests.
- Git hooks are off in the session, also your own.

It stops when the pull request is merged or closed, and deletes its worktree. If
you close the session, b goes on with it. A session keeps running when Nexus
quits, but hears of nothing new until Nexus is open again. Everything is in
`~/Library/Application Support/Nexus/Babysitters/`.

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

## Dotfiles

The Dotfiles view (⌘2) sets up your dotfiles with one button, **Set up
dotfiles** (⌘↵, also in the View menu and the command palette, with **Copy
Output**). Set the repository URL in Settings first; the folder
defaults to `~/dotfiles` and the setup script to `install.sh`. Each run:

1. checks the folder. If it doesn't exist or is empty, Nexus clones into it.
   Otherwise it must be the repository's top folder, its `origin` must be the
   URL in Settings (SSH and HTTPS spellings of the same repository match), and
   it must have no uncommitted changes;
2. runs `git fetch`, stops if the branch has diverged from its upstream, and
   fast-forwards with `git merge --ff-only @{upstream}`. It never merges or
   overwrites local work;
3. runs the setup script from the repository folder, with your login shell
   (`$SHELL`, falling back to your account's shell, then `/bin/zsh`). The script
   needs no shebang or execute bit.

Every command runs through `$SHELL -l -c`, so `PATH`, Homebrew and your SSH
agent match your terminal. Git uses your own Git setup and SSH keys, with
`GIT_TERMINAL_PROMPT=0` and no input, so nothing waits for a password: a
script that asks for input or `sudo` fails and shows its output. The view
shows each step, the live output and the result, including the step that
failed and its exit status. The output stays until the next run, and the
newest 10,000 lines of it are kept; the last run's result and time are kept
between launches.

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

It also notifies you when CI fails on an open PR that you opened or that's
assigned to you. Once a minute it searches for those PRs, the 100 updated last,
and counts their checks by state, so a cancelled run doesn't count as a
failure. A PR with a failed check is then looked up for the names. It notifies
once per commit, and again only if CI passed in between. Failures from before
Nexus started don't notify. If GitHub leaves some PRs out, Settings says so. More than three PRs in one
check become one summary. Clicking a notification opens the PR's checks; the
summary opens github.com/pulls.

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

The Agents view (⌘3) shows every Claude Code session on this Mac. It's a
native version of [Claude HUB](https://github.com/pedrompeixoto/ai-observability-poc),
with its pixel art. Each running session has a card with its state, issue,
folder, tokens, cost and how full its context is, and its subagents below it.
Next to the cards are four pages, on the keys 1 to 4:

- **Room:** a desk for each session, with its cat and a screen that shows its
  subagents. The cat types while its agent works and waves when it needs you.
  Click a desk to open its transcript.
- **Transcript:** prompts and replies, with the model calls and tools between
  them. Click a step to see every detail. With nothing selected, it follows the
  working session that you asked last, until its turn ends.
- **Raw events:** every event as it arrived. / searches all of its details.
- **Insights:** cost, tokens, tools, models, agents, skills and the slowest
  steps. A skill's cost includes the subagents it started. MCP
  calls are added up in one line of the tools. Click it or press m to see each
  server and its tools.

Select a card or a subagent (j and k) to see only its events, and press esc to
see them all again. A branch that names a Linear issue, such as
`feature/per-102-...`, shows `PER-102`; o opens it once **Linear workspace** is
set in Settings. Sessions that need you sort first.

Nexus alerts you in the chosen alert style when a session starts waiting for
you, and when it finishes its turn. A turn that you interrupted or that failed
doesn't alert, and one that leaves subagents running alerts once they're done
too. A babysitter only alerts when it needs you, since it ends a turn after
every event, and a review alerts once its replies are drafted.

**Settings › Agents › Connect** shows the hook and the environment
variables it adds to `~/.claude/settings.json`, and adds them only when you
confirm (⌘↵). It backs
the file up to `settings.json.nexus-backup` first and changes no other
setting or hook. **Disconnect** removes only Nexus's entries, which it finds
by the helper's path and the variables' address, and offers Undo (⌘Z).

The hook tells Nexus each session's state. The variables turn on Claude Code's
[telemetry](https://code.claude.com/docs/en/monitoring-usage) and send it to
Nexus at `127.0.0.1:47318`: tokens, cost, prompts, replies and tool details.
Nexus keeps them in memory until it quits, never writes them to disk, and drops
the account details that Claude Code adds. If your settings already send
telemetry somewhere else, Nexus leaves it alone and shows only each session's
state. Dev and QA copies use a port of their own.

The command palette finds agents by name from any screen, and on the Agents
screen lists the selected agent's actions.

Each hook runs `nexus-hook claude-code` from
`~/Library/Application Support/Nexus/`, a copy of the helper in the app.
Dev and QA copies use a folder with their own name there, such as `Nexus Dev`,
so they don't take events from the Nexus you use. Connect each copy on its own.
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
