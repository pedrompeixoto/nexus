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
| `Nexus.xcodeproj` | The Xcode project: the `Nexus` app target, the `NexusTests` unit test target and a shared `Nexus` scheme |
| `Nexus/App/` | The app, its window (a sidebar of views) and its menu commands |
| `Nexus/DesignSystem/` | The Swift tokens and the design system's components |
| `Nexus/GitHub/` | The GitHub client and the `gh` token lookup |
| `Nexus/PullRequests/` | The Pull requests view |
| `NexusTests/` | Unit tests, with Swift Testing |
| `scripts/generate_tokens.py` | Writes `Nexus/DesignSystem/Tokens.generated.swift` from the token files |

`Nexus/` and `NexusTests/` are synchronized folders: files added, moved or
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

To review the Pull requests view's states visually, render them off-screen
in dark and light mode. The renders are a test that's skipped unless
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
