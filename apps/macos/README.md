# Nexus for macOS

The native macOS app. SwiftUI, Swift 6 language mode, minimum macOS 27.

## Build and run

From anywhere in the repo:

```sh
mise run macos:build   # build into apps/macos/build
mise run macos:run     # build, then launch the app
mise run macos:open    # open the project in Xcode
```

Without mise, from this folder:

```sh
xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/Nexus.app
```

Builds are signed to run locally, so no Apple developer team is needed.

## Project layout

| Path | What it is |
|---|---|
| `Nexus.xcodeproj` | The Xcode project, with one app target and a shared `Nexus` scheme |
| `Nexus/` | The app's sources and assets |

`Nexus/` is a synchronized folder: files added, moved or removed on disk show
up in Xcode without editing `project.pbxproj`.

The target turns on default `MainActor` isolation and approachable
concurrency, as new Xcode app templates do.

## UI

Follow [`DESIGN.md`](../../DESIGN.md) for every screen, and take every value
from the tokens in [`design/tokens/`](../../design/tokens/).
