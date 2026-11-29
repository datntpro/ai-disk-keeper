# Design tokens

The human reference for the Strata design system. **The code is the source of truth:** colours live in
`Sources/AIDiskKeeperUI/Theme/StrataPalette.swift` (one `switch` per token, four appearances), names in
`Theme/ADKColor.swift`, shape/spacing/type in `Theme/ADKTheme.swift`, elevation in `Theme/ADKElevation.swift`.
`ContrastTests` and `PaletteTests` pin the palette. Use the `adk` tokens (`.adkAccent`, `ADKTheme.Radius.md`, ...)
and never a raw literal; `TokenLintTests` fails on raw colours, `.white`/`.black`, system named colours and
`cornerRadius:` numbers outside its allow-list.

Appearances: Light, Dark, High-Contrast Light, High-Contrast Dark (Increase Contrast).

## Surfaces

| Token | Light | Dark | HC-Light | HC-Dark |
|---|---|---|---|---|
| `bg` | `#F5F3EF` | `#111318` | `#F5F3EF` | `#111318` |
| `surface` | `#FFFFFF` | `#181B21` | `#FFFFFF` | `#181B21` |
| `surface2` | `#FAF8F5` | `#1D2128` | `#FAF8F5` | `#1D2128` |
| `sunken` | `#EFECE6` | `#0C0E12` | `#EFECE6` | `#0C0E12` |
| `line` | `rgba(24,22,18,.09)` | `rgba(255,255,255,.075)` | = `lineStrong` | = `lineStrong` |
| `lineStrong` | `rgba(24,22,18,.16)` | `rgba(255,255,255,.14)` | same | same |

## Text

| Token | Light | Dark | HC-Light | HC-Dark |
|---|---|---|---|---|
| `text` | `#16181D` | `#ECEEF2` | `#16181D` | `#ECEEF2` |
| `text2` | `#585E6B` | `#A6ACB8` | `#3F4450` | `#C4C9D3` |
| `text3` | `#868B96` | `#727987` | `#5C616C` | `#A6ACB8` |

## Accent (teal)

| Token | Light | Dark |
|---|---|---|
| `accent` | `#0B847B` | `#3DCBBE` |
| `accentHover` | `#08706A` | `#5ED8CC` |
| `accentSoft` | `rgba(11,132,123,.11)` | `rgba(61,203,190,.14)` |
| `onAccent` | `#FFFFFF` | `#04201D` |
| `focus` | `rgba(11,132,123,.45)` | `rgba(61,203,190,.5)` |

## Tiers (a glyph always accompanies the colour)

| Tier | solid L | solid D | ink L | ink D | soft L | soft D | HC ink | glyph |
|---|---|---|---|---|---|---|---|---|
| Safe | `#22A060` | `#3CC77E` | `#136B3E` | `#7BE0A8` | `rgba(34,160,96,.13)` | `rgba(60,199,126,.15)` | `#0C0E12` on solid | `circle.fill` |
| Review | `#D69412` | `#F0B232` | `#7E5300` | `#F5CA6E` | `rgba(214,148,18,.16)` | `rgba(240,178,50,.15)` | `#0C0E12` on solid | `diamond.fill` |
| Keep | `#5B66C9` | `#8A94F0` | `#3A43A0` | `#AEB5F6` | `rgba(91,102,201,.13)` | `rgba(138,148,240,.16)` | `#FFFFFF` (HC-L) / `#0C0E12` (HC-D) | `circle` |
| Danger | `#C9452F` | `#F0705A` | `#9A2E1C` | `#F59A88` | `rgba(201,69,47,.12)` | `rgba(240,112,90,.14)` | `#FFFFFF` / `#0C0E12` | `exclamationmark.triangle` |

Under Increase Contrast a soft fill becomes the solid tier colour with a `lineStrong` border and the ink above.
Safe / Review / Keep come from `Shared/TierStyle.swift` only; the UI never re-tiers.

## Category layers (Disk Map, capacity bar, per-tool bars)

`StrataPalette.layer` / `StrataLayer`, light / dark:
`ai #D9733A/#F08A50`, `worktree #6B9B37/#8DBE55`, `build #C9A22A/#E2BC45`, `model #3D6ED6/#6A93F0`,
`docker #3E93B5/#5CB2D4`, `junk #B4615A/#D07D75`, `apps #8E5CA8/#B07FCB`, `media #5E8E86/#7DB0A7`,
`other #A9ABB2/#5C616C`. The age ramp is `StrataPalette.age`.
Tier colours and layer colours never share a region without a labelled legend.

## Type scale (text styles only, so Dynamic Type works)

| Alias (`ADKTheme.Font`) | Style | Use |
|---|---|---|
| `hero` | `HeroNumberText` (scaled metric) | reclaim / capacity number |
| `largeTitle` | `title` semibold | screen titles |
| `title` | `title3` semibold | card titles |
| `headline` | `headline` | group headers, tile titles |
| `body` | `body` | explanations |
| `callout` | `callout` | list metadata |
| `caption` | `caption` | badges, captions |
| `path` | `caption` monospaced | file paths |

`hero` is `HeroNumberText`, not a static `Font`.

## Spacing and radius

| `ADKTheme.Spacing` | pt | `ADKTheme.Radius` | pt |
|---|---|---|---|
| `xs` | 4 | `sm` | 6 |
| `sm` | 8 | `md` | 10 |
| `md` | 12 | `lg` | 14 |
| `lg` | 16 | `xl` | 20 |
| `xl` | 24 | | |

`ADKTheme.hairline` = 1 pt border width.

## Elevation (`ADKElevation`, applied with `.adkElevation(_:)` or `SectionCard(elevation:)`)

| Level | Light | Dark | Use |
|---|---|---|---|
| `flat` | hairline `line`, no shadow | same | context cards |
| `raised` | `0 1px 2px rgba(0,0,0,.06)` + hairline | `0 1px 2px rgba(0,0,0,.4)` + hairline | primary action card, hero, module cards |
| `overlay` | `0 10px 40px rgba(20,16,10,.22)` | `0 12px 44px rgba(0,0,0,.5)` | sheets, popovers |

Implementation notes: SwiftUI's shadow radius is about half the CSS blur, so `raised` uses radius 1 / y 1 and
`overlay` radius 20 / y 10 (light) and 22 / y 12 (dark). The light `overlay` shadow is a neutral black at .22
(the CSS spec uses a warm black).
Under Reduce Transparency `raised` and `overlay` drop the shadow and draw a `lineStrong` border instead.
Under Increase Contrast every level draws the `lineStrong` hairline.
