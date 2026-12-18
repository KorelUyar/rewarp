# DESIGN.md: Rewarp
Native Mac app. English and German, with a language picker.

## Brand
- Rename a file's ending in Finder and the file really becomes that format. A screen must make one thing obvious: what the file is now, and that it can be undone.
- App colour: the blue of a selected file name (light #0A66F0, dark #3385FF). Icon: the Ribbon.

## What we take
1. The file name is the interface: the progress is the blue selection sweeping over the old ending, no separate bar.
2. One small panel under the menu bar icon with one button. It never takes the keyboard and leaves by itself, but stays while the pointer is on it.
3. The empty menu teaches with three real names instead of a tour.

## Tokens (where this app differs)
| Token | Value | Why |
|---|---|---|
| Font | SF Pro, 15 semibold for names | Native app |
| Signal | `Look.blue` | Finder's selection, the thing the user just typed |
| Ground | white / near-black `Look.ground` | |

## Components
- `Ending`: the old ending stays whole while the blue sweeps over it; at the end the new ending takes its place in one step. Never two names in one frame.
- `CapsuleRow`: running (Cancel), done (sizes, Undo), repackaged, taken back, failed (one sentence, «Name back»). One card per file.
- `MenuView`: recent list with Undo, or the empty state. `SettingsView`: standard grouped form.
- Menu bar icon: a dot and an ending; the ending fills while converting, still at rest.

## Do / Don't
- Do: say sizes as «267 KB, now 187 KB». Never show 100 % while work is left.
- Don't: rename a failed file back without being asked. Don't animate anything at rest. Reduce Motion only fades.
