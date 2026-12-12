# Design system

This folder holds the Nexus design system's tokens and an interactive page
that shows them. The rules for using them are in [`DESIGN.md`](../DESIGN.md)
at the repo root. If this folder and `DESIGN.md` disagree, `DESIGN.md` wins.

## What's here

| Path | What it is |
|---|---|
| `tokens/nexus.resolver.json` | The entry point to the tokens. Picks light or dark with the `appearance` input. |
| `tokens/base.tokens.json` | Typography, spacing, radius, size, opacity and the version number |
| `tokens/light.tokens.json` | Colors for light mode |
| `tokens/dark.tokens.json` | Colors for dark mode |
| `index.html` | The interactive page: every token and component, in both modes |
| `serve.sh` | Starts a local server for the page and opens it |

The token files use the [W3C Design Tokens format](https://www.designtokens.org/tr/2025.10/format/)
and its [resolver module](https://www.designtokens.org/tr/2025.10/resolver/)
(version 2025.10), so any tool that reads that format can read them.

## Running the page

From anywhere in the repo:

```sh
mise run design          # http://localhost:8000
mise run design 8080     # use another port
```

Without mise, run `design/serve.sh` (or `design/serve.sh 8080`) from the repo
root.

It opens the page in your default browser. Press Ctrl-C to stop it. It needs
`python3`, which comes with Xcode's command line tools.

Opening `index.html` straight from disk won't work. Browsers block a page
opened that way from reading the token files, so the page needs the server.

## Using the page

- **Appearance:** pick System, Light or Dark in the sidebar, or press `t`.
- **Copy a token name:** click an item, or select it and press `y`.
- **Copy a token value:** click the value, or select the item and press `Y`.
  For a color, `Y` copies the hex for the current appearance, and clicking
  either hex copies that one. For a text style, the value is the CSS font
  shorthand, such as `600 20px/28px system-ui, sans-serif`.
- **Move around:** `j`/`k` or ↑↓ move through items, `gg`/`G` jump to the
  first or last, and `⌃d`/`⌃u` move half a screen.
- **Find anything:** `⌘K`, `:` or `/` opens the command palette.
- **Contrast:** the Contrast section computes every ratio from the tokens and
  shows "All pass" or the number failing.

You can turn off the single-key shortcuts in the sidebar.

## Changing a token

Follow "Changing the design system" in [`DESIGN.md`](../DESIGN.md). In
short, you edit the token files and the tables in `DESIGN.md`, then check that
the page's Contrast section says "All pass". Finally, bump
`$extensions.nexus.version` in `base.tokens.json`.

Then regenerate the apps' tokens and commit them with the change: for the
macOS app, `mise run tokens`.
