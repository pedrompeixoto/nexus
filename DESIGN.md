# Nexus design system

A small design system for Nexus, a developer's daily work hub. Any Nexus app
can implement it, on any platform and in any UI framework. It has three parts:

- **This file**: the spec. Principles, usability rules, tokens, components and
  patterns.
- **[`design/tokens/`](design/tokens/)**: the same tokens in the
  [W3C Design Tokens format](https://www.designtokens.org/) (DTCG 2025.10),
  for apps and tools to read. They're the source of truth for values. See
  [Token files](#token-files).
- **[`design/index.html`](design/index.html)**: a page that renders every
  token and component from the token files, in light and dark mode, with the
  contrast ratios computed from them. Open it with `design/serve.sh`. It shows
  the system; it isn't a spec, so when it and this file disagree, this file
  wins. Its own layout, such as the sidebar and column widths, isn't part of
  the system: those values are page variables at the top of its stylesheet.

Read this whole file before building or changing any UI.

## Principles

In order of priority. When two conflict, the higher one wins.

1. **Usability first: fewest actions.** Nexus is used all day for real work.
   Every screen and action should take as few steps as possible to reach and
   finish. If a choice makes something faster to use but less pretty, choose
   faster.
2. **Keyboard first.** Everything can be done without the mouse. Every common
   action has a shortcut, and the shortcut is shown next to the action.
3. **Native first.** Use the platform's own controls, fonts and behaviors
   (menus, pickers, sheets, standard shortcuts). Tokens set their color, type
   and spacing; they don't replace them with custom widgets.
4. **Dense and calm.** A tool for developers: show a lot on one screen with
   compact controls and clear hierarchy. Keep surfaces neutral and use the
   accent only for the primary action, selection and focus.
5. **Technical and precise.** Monospace for anything a developer might type or
   copy: IDs, branches, paths, commands, counts and shortcuts.
6. **Flat.** Borders and spacing separate content, not shadows. Only floating
   panels, such as the command palette and menus, get a shadow.
7. **Accessible.** Text meets WCAG AA contrast in both modes, focus is always
   visible, and color never carries meaning alone.
8. **Tokens only.** Every color, size and spacing value comes from a token.

## Usability

These rules put principles 1 and 2 into practice. Check every screen against
them.

- **Two actions to anything.** From anywhere, any screen, item or action is at
  most two actions away: open the [command palette](#command-palette) and pick
  it, or press its shortcut.
- **Act in place.** Change things where they're shown. Rows reveal their
  actions on hover or keyboard focus; fields edit inline. Don't open a new
  screen to change one value.
- **Undo, don't confirm.** Make actions undoable and offer undo right after
  them, instead of asking "Are you sure?". Confirm only what can't be undone.
- **Prefill everything.** Fill forms from context: the current project,
  branch, selection or clipboard. Remember the last choice.
- **Keep the place.** Going back returns to the same scroll position,
  selection and filters.
- **Instant feedback.** Respond to every action within 100 ms. Update the UI
  before the server confirms, and roll back with a message if it fails. Show
  progress for anything over a second.
- **No dead ends.** An empty or error state says what happened and offers the
  next action as a button.
- **Show shortcuts.** Put the [shortcut hint](#shortcut-hint) next to the
  action, in buttons, menus, palette rows and tooltips, so shortcuts can be
  learned while working.

### Keyboard conventions

Use these shortcuts for these meanings in every Nexus app. ⌘ means Command on
Apple platforms and Ctrl elsewhere; ⌃ means Control everywhere. Both columns
work: the vim keys are extra ways to do the same thing.

| Shortcut | Vim key | Action |
| --- | --- | --- |
| ⌘K | : | Open the command palette |
| / | / | Focus the search or filter on the current screen |
| ⌘1 – ⌘9 | | Go to the sidebar's first to ninth item |
| ↑ ↓ | k j | Move the selection in a list |
| | gg G | Select the first or last item in a list |
| | ⌃u ⌃d | Move the selection half a screen up or down |
| ↵ | l | Open the selected item |
| esc | h | Go back one level |
| ⌘↵ | | Submit the current form |
| ⌘N | | Create a new item of the current kind |
| ⌘R | | Refresh or sync |
| ⌘Z | u | Undo the last action |
| ⇧⌘C | y | Copy the selected item's ID, branch or link |
| ⌘, | | Open settings |

The platform's own standard shortcuts (copy, paste, quit, close window) keep
their usual meaning. Single-key shortcuts, such as R to reply or S to snooze,
are fine in lists and detail views, but only work while no text field has
focus.

#### Vim keys

The vim keys follow vim's modes, so they never get in the way of typing:

- **Normal mode** is any time no text field has focus. The vim keys work
  here, and a list replaces the platform's type-to-select with them: use / to
  filter instead.
- **Insert mode** is any time a text field has focus. Keys type text. esc
  leaves the field and returns focus to where it was before, so j and k work
  again; a second esc goes back one level.
- **Lists under a text field**, such as the command palette's results, move
  with ↑ ↓ or ⌃p ⌃n, since j and k type into the field.
- **Sequences** such as gg must be typed within one second, or they're
  dropped.
- **Reserved keys:** h j k l g G u y : / mean only what the table says.
  Don't use them for other single-key shortcuts.
- **Turning them off:** settings has a switch for single-key shortcuts, on by
  default. Turning it off disables every single-key shortcut, vim keys
  included, for people whose speech input or other assistive tools send
  letters as keystrokes.

## Tokens

Token names are written `group.name`, such as `color.text-primary` or
`space.md`. Each platform turns them into its own naming style, keeping the
same words:

| Platform | Example |
| --- | --- |
| CSS | `var(--color-text-primary)`, `var(--space-md)` |
| Swift | `Color.textPrimary`, `Spacing.md` |
| Kotlin | `NexusColors.textPrimary`, `Spacing.md` |

Sizes in this file are points. The token files write them in `px`, as the
format requires, and each platform reads that as its own unit: pt on Apple
platforms, px in CSS, dp on Android.

### Token files

The tokens follow the W3C Design Tokens Community Group format, version
2025.10, so standard tools can read them, such as Style Dictionary to generate
Swift or CSS.

| File | Holds |
| --- | --- |
| [`nexus.resolver.json`](design/tokens/nexus.resolver.json) | The entry point. Lists the files in order and picks light or dark with its `appearance` modifier (`light` or `dark`). |
| [`base.tokens.json`](design/tokens/base.tokens.json) | Everything the same in both modes: typography, spacing, radius, size and opacity, plus the system's version. |
| [`light.tokens.json`](design/tokens/light.tokens.json) | The colors for light mode. |
| [`dark.tokens.json`](design/tokens/dark.tokens.json) | The colors for dark mode. |

Read the tokens through the resolver, with the input `{ "appearance": "dark" }`
or `{ "appearance": "light" }`. Both color files define the same tokens.

- Each token has a `$value`, a `$type` (set once on its group) and a
  `$description` that matches the Use column in this file.
- Colors are sRGB, with a `hex` value that matches the tables here.
- Text styles are `typography` tokens. Their `fontFamily` points to a family
  token, such as `{font.family.ui}`. The format stores line height as a
  multiple of the size, so the title's 28 is `1.4` × 20. Round the result to
  a whole point.

### Color

Every color has a light and a dark value. Apps follow the system appearance
and switch between them automatically. Design and review in dark mode first,
since that's where Nexus is used most, then check light mode.

| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| `color.background` | `#F6F5FA` | `#0E0D13` | Window and page background. |
| `color.surface` | `#FFFFFF` | `#17171E` | Cards, text fields, sheets and anything raised above the background. |
| `color.border` | `#E3E3EB` | `#26262F` | Dividers and card outlines. Decorative only. |
| `color.border-strong` | `#8B8A9B` | `#686779` | Outlines of interactive controls, such as text fields and secondary buttons. Meets 3:1. |
| `color.text-primary` | `#16151C` | `#EAEAF0` | Body text, titles and icons. |
| `color.text-secondary` | `#58576B` | `#A4A3B3` | Supporting text: subtitles, captions, placeholders, metadata. |
| `color.accent` | `#6433D4` | `#B09CFF` | Primary actions, links, selection and focus. Use sparingly. |
| `color.on-accent` | `#FFFFFF` | `#160E33` | Text and icons on an accent fill. |
| `color.success` | `#006729` | `#4CC17A` | Completed, passing, healthy. |
| `color.warning` | `#785100` | `#E0A93B` | Needs attention, but nothing is broken. |
| `color.error` | `#B21417` | `#FE7C72` | Failed, broken, destructive actions. |

Contrast is checked in both modes, on every fill this file puts text on:

- Text, accent and status colors reach at least 4.5:1 on `background` and
  `surface`, and on each of them under a selected row, a hovered or pressed
  row, and a pressed selected row. Each also reaches 4.5:1 on its own
  [badge](#badge) fill.
- `accent` and `error` reach 4.5:1 on their own pressed overlay, as the
  labels of plain and destructive buttons.
- `on-accent` reaches 4.5:1 on `accent`, hovered and pressed.
- `text-secondary` reaches 4.5:1 on `border`, as the neutral badge.
- `border-strong` reaches 3:1 on `background` and `surface`. `border` is
  decorative and isn't held to a ratio.

The Contrast section of the design page computes every one of these ratios
from the token files. When a new component puts text on a new fill, add the
pair to it.

### Typography

Two font families, both taken from the platform:

| Token | Value | Use |
| --- | --- | --- |
| `font.family.ui` | `system-ui` | The platform's default UI font: SF Pro on Apple platforms, Segoe UI on Windows, `system-ui` on the web. |
| `font.family.mono` | `ui-monospace` | The platform's default monospace font: SF Mono on Apple platforms, Cascadia Mono on Windows, `ui-monospace` on the web. |

Five text styles. Use only these.

| Token | Family | Size | Line height | Weight | Use |
| --- | --- | --- | --- | --- | --- |
| `font.style.title` | ui | 20 | 28 | 600 | Screen and window titles. At most one per screen. |
| `font.style.headline` | ui | 14 | 20 | 600 | Section and card headings. |
| `font.style.body` | ui | 13 | 18 | 400 | Default text, buttons and inputs. |
| `font.style.caption` | ui | 12 | 16 | 400 | Labels, metadata, helper text and badges. |
| `font.style.code` | mono | 12 | 18 | 400 | Code, IDs, branch names, file paths, commands and shortcut hints. |

Where the platform lets users scale text (Dynamic Type, browser zoom), scale
these sizes with it instead of fixing them.

### Spacing

| Token | Value | Use |
| --- | --- | --- |
| `space.xs` | 4 | Between tightly related items, such as an icon and its label. |
| `space.sm` | 8 | Inside compact components and between items in a group. |
| `space.md` | 12 | Default padding inside controls and between list items. |
| `space.lg` | 16 | Padding inside cards and between components. |
| `space.xl` | 24 | Between sections. |
| `space.2xl` | 32 | Screen margins and between major regions. |

### Radius

| Token | Value | Use |
| --- | --- | --- |
| `radius.sm` | 4 | Small elements inside other components, such as shortcut hints and code chips. |
| `radius.md` | 6 | Buttons, text fields and list row highlights. |
| `radius.lg` | 10 | Cards, sheets, panels and the command palette. |
| `radius.full` | 9999 | Pills: badges and avatars. |

### Size

| Token | Value | Use |
| --- | --- | --- |
| `size.control` | 28 | Height of buttons and text fields. |
| `size.row` | 32 | Minimum height of a list row. |
| `size.row-title` | 240 | Narrowest a list row's title gets. When the row's badges don't fit beside it, they show only their icons. |
| `size.badge` | 18 | Height of a badge and a shortcut hint. |
| `size.icon` | 16 | Inline icons in buttons, rows and text fields. |
| `size.icon-sm` | 12 | Icons in badges and other elements of `size.badge` height. |
| `size.border` | 1 | Width of every border and divider. |
| `size.focus-ring` | 2 | Width of the focus ring, drawn outside the component, `size.focus-gap` away from it. |
| `size.focus-gap` | 2 | Gap between a component and its focus ring. |
| `size.palette` | 560 | Width of the command palette. |
| `size.settings` | 560 | Width of the settings window. |
| `size.sidebar` | 220 | Width an app's sidebar opens at, and its minimum, so a label fits beside its badge and shortcut hint. |
| `size.meter` | 4 | Height of a [meter](#meter). |
| `size.bar` | 8 | Height of a bar in a [bar list](#bar-list). |
| `size.sprite` | 40 | Width and height of an agent's pixel-art cat outside the [Room](#agents). |
| `size.agents` | 280 | Width of the column of session cards on the [Agents](#agents) screen. |
| `size.window` | 1100 | Width an app's main window opens at the first time, so rows show everything. |
| `size.window-height` | 700 | Height an app's main window opens at the first time. |

### Opacity

| Token | Value | Use |
| --- | --- | --- |
| `opacity.hover` | 0.06 | Overlay of the component's content color on hover. |
| `opacity.pressed` | 0.1 | Overlay of the component's content color while pressed. |
| `opacity.tint` | 0.1 | Fill of a color at low strength, such as badge backgrounds and selected rows. |
| `opacity.disabled` | 0.4 | Opacity of a whole disabled component. |

## States

Every interactive component handles these states the same way:

| State | Treatment |
| --- | --- |
| Hover | Overlay the component's content color at `opacity.hover`. Skip on touch-only platforms. |
| Pressed | Overlay the component's content color at `opacity.pressed`. |
| Focus | A `size.focus-ring` ring in `color.accent`, outside the component, following its radius, `size.focus-gap` away from it. Show it for keyboard focus; the platform's own focus ring is fine where it has one. |
| Disabled | The whole component at `opacity.disabled`. No hover or pressed state, and it can't take focus. |

The content color is the text color of the component: `color.on-accent` for a
primary button, `color.text-primary` for a secondary button or list row.

## Components

These are the only custom components. For anything else, use the platform's
native control styled with tokens.

### Button

| Part | Spec |
| --- | --- |
| Height | `size.control` |
| Horizontal padding | `space.md` |
| Radius | `radius.md` |
| Label | `font.style.body`, weight 600 |
| Icon (optional) | `size.icon`, `space.xs` from the label |
| Shortcut hint (optional) | After the label, `space.xs` from it |

| Variant | Fill | Border | Label | When |
| --- | --- | --- | --- | --- |
| Primary | `color.accent` | none | `color.on-accent` | The main action on a screen or dialog. At most one per view. |
| Secondary | `color.surface` | `size.border` `color.border-strong` | `color.text-primary` | Every other action. |
| Destructive | `color.surface` | `size.border` `color.border-strong` | `color.error` | Deleting or discarding. Offer undo; confirm only if it can't be undone. |
| Plain | none | none | `color.accent` | Low-emphasis actions inline with content, such as "Show more". |

**Compact size**, for row actions only: height `size.badge`, horizontal
padding `space.sm`, label `font.style.caption` at weight 600. Any variant
except primary.

**Icon only**, for a toolbar control whose icon is clear on its own, such as
switching the appearance: `size.control` wide and high, with the `size.icon`
icon centered and no padding. Any variant except primary. It has no visible
label, so give it an accessible name and a tooltip with the action and its
shortcut, such as "Appearance: Dark (t)". Prefer a labeled button whenever
there's room.

Write labels as verbs that say what happens: "Create issue", not "OK".
Never truncate a button's label. When a header or toolbar runs out of room,
move its other text to a second line, such as a status under the screen's
title, and keep the button whole.

### Text field

| Part | Spec |
| --- | --- |
| Height | `size.control` (single line) |
| Horizontal padding | `space.md` |
| Radius | `radius.md` |
| Fill | `color.surface` |
| Border | `size.border` `color.border-strong` |
| Text | `font.style.body`, `color.text-primary`; `font.style.code` for IDs, branches and paths |
| Placeholder | `font.style.body`, `color.text-secondary` |
| Label | `font.style.caption`, `color.text-secondary`, `space.xs` above the field |
| Helper or error text | `font.style.caption`, `space.xs` below the field |
| Leading icon (search) | `size.icon`, `color.text-secondary`, `space.sm` from the edge |
| Shortcut hint (search) | Inside the field, `space.xs` from the trailing edge |
| Multi-line | For text of more than a line, such as a comment: at least three lines high, and as high as its text, with `space.sm` vertical padding. ↵ starts a new line and ⌘↵ submits |

| State | Change |
| --- | --- |
| Focus | Border becomes `color.accent`, plus the focus ring. |
| Error | Border becomes `color.error`. Helper text becomes `color.error` and says how to fix it. |
| Disabled | `opacity.disabled`. |

Always give a field a visible label, except a search field with a search icon.
Don't rely on the placeholder as the label. Validate as the user types, not
only on submit.

### Card

| Part | Spec |
| --- | --- |
| Fill | `color.surface` |
| Border | `size.border` `color.border` |
| Radius | `radius.lg` |
| Padding | `space.lg` |
| Heading (optional) | `font.style.headline`, `color.text-primary`, `space.sm` above the content |
| Gap between cards | `space.md` |

Cards group related content. Don't put a card inside a card. A card that
holds a list drops its padding on the list's sides, so rows reach its edges.

### List row

| Part | Spec |
| --- | --- |
| Min height | `size.row` |
| Padding | `space.md` horizontal, `space.sm` vertical |
| Leading icon (optional) | `size.icon`, `color.text-secondary`, `space.md` from the text |
| Title | `font.style.body`, `color.text-primary` |
| Subtitle (optional) | `font.style.caption`, `color.text-secondary`; monospace for IDs |
| Trailing (optional) | A badge, caption text, shortcut hint or disclosure chevron, `space.sm` from the text |
| Row actions (optional) | Compact buttons that replace the trailing content on hover or keyboard focus. When that content has to stay visible, such as status badges, one plain icon button in the gap before it instead |
| Divider | `size.border` `color.border` between rows, starting at the text, not the icon |
| Child row (optional) | A row that belongs to the row above it, such as a task's subtasks: indented by `size.icon` + `space.md`, so its icon lines up with its parent's title |

| State | Change |
| --- | --- |
| Hover, pressed | The standard overlays, filling the row with `radius.md`. |
| Selected | Fill of `color.accent` at `opacity.tint`, with `radius.md`. Text colors stay the same. |
| Needs attention | A `size.focus-ring` wide bar of `color.warning` along the row's leading edge, and a warning badge that says what's needed. Sort these rows first. |

Lists are keyboard-driven: ↑ ↓ or k j move the selection, gg and G jump to
the first and last item, ↵ or l opens, and the row actions have shortcuts. Sidebar lists have no dividers. Truncate long titles
at the end with an ellipsis. Don't wrap them. When a subtitle of several parts
doesn't fit, shorten a path to its last part, then leave out the least
useful part, before truncating any of them. A title gets at least
`size.row-title`, or all of its own width if that's less: when the trailing
badges don't fit beside that, they show [only their icons](#badge), all of
them together. The row keeps its height either way.

### Badge

| Part | Spec |
| --- | --- |
| Height | `size.badge` |
| Horizontal padding | `space.sm` |
| Radius | `radius.full` |
| Label | `font.style.caption`, weight 600 |
| Icon (optional) | `size.icon-sm`, `space.xs` from the label |

| Variant | Fill | Label |
| --- | --- | --- |
| Neutral | `color.border` | `color.text-secondary` |
| Accent | `color.accent` at `opacity.tint` over `color.surface` | `color.accent` |
| Success | `color.success` at `opacity.tint` over `color.surface` | `color.success` |
| Warning | `color.warning` at `opacity.tint` over `color.surface` | `color.warning` |
| Error | `color.error` at `opacity.tint` over `color.surface` | `color.error` |
| Placeholder | `color.surface`, with a `size.border` `color.border` border | `color.text-secondary` |

The tinted fills are opaque: mix the color over `color.surface` and draw the
result, so a badge looks the same on any background, including a selected
row.

Use a **placeholder** for a status that's still loading, so it never looks
like a status that's known to be none. Its icon is an ellipsis, its label names
the status, such as "CI", and its accessible name says it's loading, such as
"CI status loading".

Badges show status or counts. They aren't buttons. Keep labels to one or two
words, such as "Done" or "In review".

**Icon only**, for a [list row](#list-row) too narrow for its badges' labels:
the same badge without its label, so `size.icon-sm` wide plus its padding.
Only a badge with an icon can drop its label. Give it the label as its
accessible name and tooltip.

### Meter

Shows how full something is, such as an agent's context window.

| Part | Spec |
| --- | --- |
| Height | `size.meter`, `radius.full` |
| Track | `color.border` |
| Fill | `color.accent`, or `color.warning` from 80% |

Always put the value next to it as text, such as "45% context".

### Bar list

Compares a few amounts, such as tokens by model. Each line has a label, a bar
and the value.

| Part | Spec |
| --- | --- |
| Label and value | `font.style.code`; the label in `color.text-primary`, the value in `color.text-secondary`, lined up at the trailing edge |
| Bar | Height `size.bar`, `radius.sm`, `color.accent` on a `color.border` track. The longest bar fills the track |
| Failed part | `color.error`, at the bar's end. The value says how many failed |

Sort by value, largest first.

### Code block

Shows code or a file's contents to read or copy, such as a change Nexus is
about to make.

| Part | Spec |
| --- | --- |
| Fill | `color.background` |
| Border | `size.border` `color.border` |
| Radius | `radius.md` |
| Padding | `space.md` |
| Text | `font.style.code`, `color.text-primary`, selectable |

Keep the code's own line breaks and indentation. Wrap lines that don't fit,
rather than scrolling sideways.

### Shortcut hint

Shows the keyboard shortcut for an action.

| Part | Spec |
| --- | --- |
| Height and min width | `size.badge` |
| Horizontal padding | `space.xs` |
| Radius | `radius.sm` |
| Fill | `color.background` |
| Border | `size.border` `color.border` |
| Label | `font.style.code`, `color.text-secondary` |

Write a whole shortcut in one hint, with modifier symbols and no spaces or
plus signs: `⇧⌘C`, not `⇧ + ⌘ + C`. Use the symbols ⌘ ⌥ ⌃ ⇧ ↵ ↑ ↓ and short
lowercase names for other keys: `esc`, `tab`, `space`. Write letters in
lowercase, and a capital letter for Shift with a letter, as vim does: `G`, not
`⇧g`. Write a sequence as it's typed: `gg`. Inside a primary button the hint
has no fill or border and uses `color.on-accent`.

Show one hint per action: its shortcut from the first column of
[Keyboard conventions](#keyboard-conventions), or its vim key when that column
is empty, such as `gg`.

## Patterns

Patterns combine components. They aren't new components.

### Command palette

The fastest way to anything. Every app has one, opened with ⌘K from
anywhere, or with : when no text field has focus.

| Part | Spec |
| --- | --- |
| Panel | `color.surface`, `size.border` `color.border`, `radius.lg`, width `size.palette`, centered near the top of the window, with the platform's standard floating shadow |
| Query | `font.style.headline` at weight 400, with a search icon and an `esc` hint; `space.lg` side padding; `size.border` `color.border` below |
| Groups | `font.style.caption` `color.text-secondary` heading, then list rows without dividers |
| Rows | List rows. The selected row uses the selected state and shows a `↵` hint; action rows show their shortcut |
| Footer | `font.style.caption` `color.text-secondary` with hints for the palette's keys |

- It finds screens, items (issues, pull requests, branches) and actions. Type
  to filter with fuzzy matching, and highlight the matched characters in
  `color.accent`.
- With an empty query, it lists recent items and the current screen's actions.
- The first result is selected, so ↵ always does something. ↑ ↓ or ⌃p ⌃n
  move, tab shows actions for the selected item, and esc closes the palette
  in one press, without first leaving the query field.
- Every action in the app is in the palette, with its shortcut shown.

### Paged list

A list that loads more as it's read, such as pull requests. Use it when the
whole list can take more than a second to load.

| Part | Spec |
| --- | --- |
| Count | A neutral [badge](#badge) in `font.style.code` after the list's heading: `25 of 216` while there's more to load, `216` once everything is loaded |
| Page row | The last row while there's more to load: the platform's small progress indicator in place of the leading icon, and `font.style.caption` `color.text-secondary` text, such as "Loading more pull requests…" |
| Failed page | The same row with an icon in `color.error`, what happened and a secondary "Retry" button for that page. The button has no shortcut hint, because ⌘R refreshes the whole list; the command palette has the same action. The loaded rows stay |

- Show the first page as soon as it arrives. Lists on the same screen load
  and fail separately.
- Load the next page when the page row comes into view, or when the selection
  gets within 5 rows of it. Moving down at the last loaded row waits for the
  page, and moves on to the next list if the page failed.
- The list's focus ring is on the selected row. When a button in the list has
  focus, the ring is on that button only, and ↵ runs it.
- Rows on screen stay where they are when others load, or refresh, above
  them. At the top of the list, new rows come into view instead.
- A refresh loads as far down as before and then replaces the rows, so the
  selection and the place are kept.
- A failed page is taller than the page row. If all of the page row was in
  view, scroll until the failed page is too. Otherwise keep the rows on
  screen in place, as when a page row above them shrinks again or goes.
- Only lay out the rows near the view, so a long list loads a page as fast
  as a short one.
- Keep the list, and so the window, at least as wide as a row with a
  `size.row-title` title and the widest icon-only badges it can have, so a
  row that loads later fits its card with a readable title.
- Never show a total that's known to be wrong.
- Don't make rows wait for their slowest part. Load a status that takes longer
  than its row separately, with a [placeholder badge](#badge) until it arrives.
- A list may show the rows saved from the last launch while it loads. Say that
  they're saved, and how old they are, until the fresh rows replace them.

### Agents

Shows what every agent on this Mac is doing: a column of session cards, and
next to it one of four pages about them. The pages are in a segmented control,
with the keys 1 to 4.

| Part | Spec |
| --- | --- |
| Session card | A [card](#card), `size.agents` wide with its padding, with `space.md` padding. A `size.focus-ring` wide bar along its leading edge in the state's color: `color.accent` working, `color.warning` needs you, `color.success` finished, `color.border-strong` idle. One that needs the user also has a `color.warning` tint at `opacity.tint` |
| Card content | The cat at `size.sprite`, the name in `font.style.body` weight 600, the state as words in `font.style.caption` in the state's color, then tokens, cost and a context [meter](#meter) |
| Subagents | One line each under their session: a state icon, the name and its cost. Finished ones after the first few are counted, not listed |
| Selected | The selected state of a [list row](#list-row). The pages then show only that session or subagent, and say so next to a "Show all" button |
| Room | One desk per session, with its cat and a screen that shows its subagents |

- Cards that need the user come first, as [list rows](#list-row) do.
- ↵ opens the selected session's transcript, / searches the events, and esc
  clears the selection.
- Insights lists the cost of each agent and each skill, the most expensive
  first. Without any skill, that list is left out.
- Insights adds up all MCP calls in one line of its tools. The line has a
  disclosure chevron and opens in place, with m, to a line for each server and
  under it one for each of its tools. Each level is indented by `space.lg`, its
  bars included.
- The Room and the cats are pictures, like the [app icon](#app-icon). Their
  scenery has fixed colors that look the same in both modes and aren't tokens.
  What carries meaning does use tokens, in their dark values: a cat's eyes and
  its screen take its state's color.
- A picture never says something that isn't also there as text: each desk has
  its session's name and state under it.
- A cat types on a keyboard while its agent works, and waves when it needs the
  user. Between waves it rests, so it's noticed without being a distraction.
  Finished and idle cats don't move. With reduced motion every cat is still,
  with its paws on the keys or one raised.

### Search

Find one item in a list, such as a pull request by its title or number.

| Part | Spec |
| --- | --- |
| Field | A [text field](#text-field) with a search icon, no visible label and up to `size.row-title` wide, above the list at its leading edge. [Filters](#filters) come after it |
| Trailing | A `/` hint while the field is empty and unfocused. With text in it, an icon button that clears it |
| No matches | Says what was searched for, with a primary "Clear search" button and its `esc` hint. With filters on, "Clear filters" is next to it |

- Loaded rows filter as the user types, within 100 ms. Each word has to be
  somewhere in the row, in any order, and case and accents don't matter.
- Also find rows that aren't loaded. A [paged list](#paged-list) keeps loading
  pages until the matches fill the view, and its count says "3 so far".
- Search and filters work together, and both have to match.
- The first match is selected. From the field, ↑ ↓ and ⌃p ⌃n move the
  selection and ↵ opens it.
- esc leaves the field and keeps the text. A second esc clears the search.
- The search isn't kept between launches.

### Filters

Narrow a list to what needs action, such as pull requests by CI status.

| Part | Spec |
| --- | --- |
| Filter button | A secondary [button](#button) with an icon and an `f` hint, above the list at its leading edge, after the [search](#search) |
| Choices | A popover, `size.row-title` wide, with a `font.style.caption` weight 600 `color.text-secondary` heading for each group and the platform's checkboxes in `size.control` rows. The current one uses the selected state of a [list row](#list-row) |
| Active filters | Next to the button, a compact secondary button for each group, such as "CI: Failing or Pending ×", which removes it. If they don't fit, "2 filters" |
| Clear | A compact plain button with an `F` hint, after the active filters |

- Choices in a group widen the results, and groups narrow them.
- Filters apply at once, to the whole list and not only its loaded rows: a
  [paged list](#paged-list) keeps loading pages until the rows that match fill
  the view. Until everything is loaded, its count says "3 so far".
- A row shows only once everything its filters compare is known, so its badges
  never disagree with them. Say how many rows are still being checked, or
  couldn't be.
- In the popover, ↑ ↓ move, ↵ and space switch a choice, and esc closes it.
- Filters are kept between launches. If none of the rows match, say so and
  offer to clear the filters.

### Background task on a row

Work that Nexus does for one item while the user goes on, such as a local
review of a pull request.

| Part | Spec |
| --- | --- |
| State | A [badge](#badge) after the row's other badges: neutral while it runs, `color.success` when it's done, `color.warning` when it needs the user and `color.error` when it failed, each with an icon and words, such as "Review ready" or "Needs me" |
| Action | The row action, with the most useful one for the state: start, stop, open the result, or fix the problem. A row with two kinds of work, such as a review and a babysitter, has one button for each, side by side. Its tooltip has the name and the shortcut. The row's context menu and the [command palette](#command-palette) have all of them |
| Problem | A card above the list with an icon in `color.error`, what happened and to which item, and what fixes it as the primary button. It can be dismissed, and the row keeps its failed badge |

- Starting takes one action. Ask only for what can't be found out, such as a
  folder, and remember the answer.
- It can always be stopped, and stopping cleans up what it made.
- It goes on when the user switches screens or closes the window.
- Ask before a finished result, or a question the user hasn't answered, is
  deleted or replaced, since that can't be undone.
- When it needs the user, or its result is ready, it says so on the row and
  with a notification. Clicking the notification shows the item.
- It never publishes anything, such as a push or a comment, that the user
  didn't approve, and it shows exactly what it will publish.

### Draft replies

What a local review found in a pull request, each finding with a reply that's
ready to edit and post. It takes the place of the list it was opened from.

| Part | Spec |
| --- | --- |
| Header | An icon-only back button, the title, then the pull request in `font.style.code` and how many replies are left |
| Finding | A [card](#card): its severity as a [badge](#badge), warning for important and neutral for minor, and its file and line in `font.style.code`; then the problem in `font.style.body` |
| Reply | A multi-line [text field](#text-field), with where the comment will go as its helper text |
| Actions | "Post comment" (⌘↵), primary on the selected finding and secondary on the others, and "Skip" (s) |
| Posted | A success badge, the text as it was posted and a link to the comment |
| Skipped | A neutral badge and a "Bring back" button, without the reply |
| Selected | The selected state of a [list row](#list-row) |

- Post exactly the text on screen. When Nexus adds to it, such as the line for
  a comment that can't be on it, the helper text shows what.
- ↵ edits the selected reply, and esc goes back to the list. After a post or a
  skip, the next open reply is selected.
- Post without asking again, since the text and the place are on screen. u
  brings back the last skipped finding.
- Edits are kept between launches. A failed post keeps the text and says why
  below it, with another way to post it.
- Say when the pull request has commits that the review didn't see.

### Settings

One window for every setting, opened with ⌘, from anywhere. Changes apply
as soon as they're made and are kept between launches, so there's no Save
button.

| Part | Spec |
| --- | --- |
| Window | Width `size.settings`, `color.background`, `space.2xl` margins. Its height fits its content, up to the height of the screen; then the page scrolls |
| Sections | One per area, `space.xl` apart. A `font.style.headline` heading, then a card that holds rows, `space.sm` below it |
| Rows | [List rows](#list-row) with dividers. The title names the setting and the subtitle explains the current value. The trailing content is the setting's native control, such as a picker, switch or button, `space.md` from the text |
| Status | A status color with an icon and a word, such as "Allowed" or "Off". When a status needs action, the row's control is the button that fixes it |
| Text rows | For a setting typed as text, such as a URL or a path: a [text field](#text-field) across the row, with its label above and its helper or error text below, in place of the title, subtitle and trailing control. Same padding as other rows. A field for a folder or file has a secondary "Choose…" button `space.sm` after it that opens the platform's picker |
| Preview | A row below the setting with a [code block](#code-block) of the change, a primary button that makes it (⌘↵) and a secondary Cancel (esc). Opening it scrolls its buttons into view |

- Keep every section on one page, in one scroll, so any setting is one ⌘,
  away. Add a section for a new area; don't add tabs.
- Prefer a control that changes the value in one click, such as a segmented
  picker for up to four options, over a menu.
- A text setting applies as it's typed, like any other, and its helper text
  says how to fix an invalid value. Features that read it treat an invalid
  value as not set.
- A setting that depends on the system, such as notification permission,
  shows the system's current state and links to the right pane of the
  system's settings.
- A setting that writes to another app's files, such as adding hooks to a
  tool's config, is the exception to "Undo, don't confirm": show the exact
  change in a preview row and write only when the user confirms. Offer undo
  for the reverse action, such as removing what Nexus added.

## App icon

The Nexus mark is an N made of two streams that meet at a hub. Every Nexus app
uses it. The source is an Icon Composer file,
[`apps/macos/Nexus/AppIcon.icon`](apps/macos/Nexus/AppIcon.icon), with one SVG
per layer on a 1024 × 1024 canvas.

| Part | Spec |
| --- | --- |
| Background | `color.on-accent` (dark) by default, `color.background` (dark) in dark mode |
| Streams | `color.accent` (dark) |
| Hub | `color.text-primary` (dark), in front of the streams |

- The icon uses the dark values in both modes; only its background changes. It
  can't read the token files, so when one of these colors changes, change it in
  the icon too.
- Fills are solid. The platform adds the rounded shape, the light and the
  shadows, and draws the tinted and clear versions, so don't draw them in. The
  rules on accent and shadows below are for screens, not for the icon.
- Keep it readable at 16 points: no thin lines, text or extra parts.

## Rules

Do:

- Take every color, size, spacing, radius and opacity from a token.
- Give every common action a shortcut from the conventions above, and show it.
- Put every action in the command palette.
- Use the platform's native control when it has one, styled with tokens.
- Support light and dark mode on every screen, by switching tokens, never by
  checking the mode in view code.
- Pair status colors with a word or icon, so meaning doesn't depend on color.
- Keep motion short (150 ms or less) and turn it off when the system's reduce
  motion setting is on.

Don't:

- Add a step, click or screen that a default, prefill or inline action could
  remove.
- Ask "Are you sure?" for something that can be undone.
- Hardcode a color, font size or spacing value, even one that matches a token.
- Add a new color, text style or spacing step for one screen. If a screen needs
  something the system lacks, change the design system first.
- Use the accent color for decoration or large areas.
- Use shadows anywhere but floating panels, or gradients or custom fonts
  anywhere.
- Use `color.border` for a control's outline. Controls need `color.border-strong`.

## Changing the design system

1. Change the token files in `design/tokens/`. A new or changed color goes in
   both `light.tokens.json` and `dark.tokens.json`.
2. Update the matching tables in this file in the same change.
3. Open the design page with `design/serve.sh` and check the change in both
   modes. For a color, the Contrast section must still say "All pass".
4. Bump the version in `base.tokens.json` (`$extensions.nexus.version`): major
   for a removed or renamed token, minor for a new token, patch for a changed
   value.
