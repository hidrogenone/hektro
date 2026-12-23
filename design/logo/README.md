# Hektro logo: the pinwheel board

Four paper cards (300×120, 2.5:1) turn around one violet centre square (140×140), on a 3×3 grid. It reads as a board of
cards and as a pinwheel at the same time.

## Colours

| Part | Hex |
| --- | --- |
| Icon body (rounded square) | `#1d1d1f` |
| Cards | `#f5f5f7` |
| Centre square | `#9b6fd6` |
| Mark on light backgrounds: cards | `#7227b8` (brand) |

## Grid rule

- The mark sits in a 460×460 box split as 120 + 40 + 140 + 40 + 120: outer cells 120, centre cell 140, gutters 40.
- Each card is 300×120: it spans an outer cell, a gutter and the centre cell (120 + 40 + 140).
- Corner radius 30 on every shape.
- In `hektro-icon.svg` (1024 master) the same mark is drawn inside the macOS body, 100 px from each edge.

## Files

- `hektro-icon.svg`: the 1024 master with the macOS body. The PNG slots in
  `HidroVibe/Resources/Assets.xcassets/AppIcon.appiconset/` are rendered from it.
- `hektro-mark.svg`: the mark alone, one path, `currentColor`.
- `hektro-mark-purple.svg`: the mark in brand purple with the violet centre, for light backgrounds (site, documents).
- `hektro-mark-on-dark.svg`: paper cards and the violet centre, for dark backgrounds; used in the app's
  launcher (`HektroMark` image set, vector data preserved).
