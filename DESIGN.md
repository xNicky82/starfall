# Starfall design standard

This is the bar. Every screen, sheet, row and pixel that ships has to clear it, and it doesn't matter which assistant or person wrote the code. If a change can't meet it, don't ship the change. Ask first.

The test for anything new is whether it feels like it was always part of the app, designed by the same hand on the same day. If it looks like a default iOS screen dropped into a custom app, it's wrong even when it works.

## 1. The one idea
Starfall is one living field of orbs. Nothing navigates. Tabs, sheets and onboarding move the orbs and lay a thin layer of type over them. Every decision protects that idea.

- **Your orb always exists, and there is only ever one of it.** It flies, shrinks, splits into choices, becomes letters or sits on a page, but it never duplicates, pops in or lingers in the background. If two copies of your orb are visible at once, that's a bug.
- **Things move like matter.** Orbs have mass and drag and they goo where they touch. Nothing teleports, snaps or blinks in. Anything that appears grows, fades or rises from somewhere.
- **The field is the interface.** Before you add a button, ask whether the orb itself could be the control (tap the orb for a photo, pull a colour out to say more). Buttons are a last resort.

## 2. Look
- **Ground** `#D7D7D5` with the micro dot grid. Sheets sit on `#EDEDEB`. Cards on the ground are white at 70%. Person cards are ink `#0A0A0C` with paper text `#F5F5F3`.
- **Colour belongs to people.** The five energies (ember, tide, grove, sol, aether) only ever appear as someone's colours: orb bands, chips, interest dots, bars. UI chrome is ink, paper and grey. The one exception is `Element.ember` for a destructive action and `Element.tide` for an unread dot.
- **Type.** Nanum Myeongjo Bold (`Font.display`) for titles, names and thread titles. Albert Sans (`Font.app`) for everything else. Never `.system` fonts and never SF Pro in visible text. The type scale is 32 page titles, 24 card names, 20 section titles, 17 sheet titles, 16 body and rows, 15 secondary, 13 labels and section headers. Stay on it.
- **Shapes.** Capsules for buttons and chips, 16pt continuous corners for white cards, 28pt for person cards, 30pt for sheets, circles for orbs. No square corners and no hairline boxes around things.
- **Icons.** SF Symbols at medium weight, 13 to 19pt, ink at 70% when they sit next to text. Tab icons are the orb's own shapes, drawn in Metal, never symbols.
- **Shadows.** Only orbs and floating cards cast them, and they're soft and low (the field's own shadow, or `black 22%, radius 25, y 18` for cards).

## 3. Words
- **No subtitle or explainer text under a title. Ever.** A title stands alone. If a screen needs explaining, the design is wrong.
- No em dashes and no exclamation points. Sentence case everywhere ("Play onboarding", not "Play Onboarding").
- Say it in as few words as possible. Labels are nouns ("Read receipts"). Buttons are verbs ("Say hi", "Start over").
- Never show a number the person didn't ask for. Percentages live in the Friends read, not on every card.

## 4. Building blocks (reuse them, don't reinvent them)
| Need | Use |
|---|---|
| Page title with a trailing control | `OrbitHeader` |
| Glass button or capsule | `.glassCapsule()` |
| A person's orb outside the field | `SoloOrb`, `PairOrbs`, `OrbSnapView` (the field's own shader, so it matches pixel for pixel) |
| Top of a dark card | `CardHead` |
| Chips | `OrbChip` |
| Facts with icons | `CardFacts` |
| Drag bars | `LightBar`, `horizontalDrag` |
| Settings rows | the `card { }` and `settingsRow()` pattern in `DetailsSheet` |
| Haptics | `Resonator.shared.play(...)` or `.tick()`. Never call UIKit feedback generators directly |

**Banned:** `Form`, `List` and `.insetGrouped` styling on anything visible in the main app, `NavigationStack` title bars on sheets, `.alert` for anything that isn't destructive, default blue tint, stock `Button` styling, `Divider()` (use `OrbPalette.hair` at 0.5pt), and placeholder grey boxes.

## 5. Motion
- Springs everywhere: `response 0.3 to 0.45, dampingFraction 0.8 to 0.85` for UI, the engine's physics for orbs.
- Fades of 0.2 to 0.35s. Nothing over 0.6s unless it's a story beat.
- Every touch that changes something gets a haptic tick. Every arrival (a choice made, an orb landing) gets a snap. No haptic is louder than the moment.
- A scroll view scrolls everything in it, orb included. Nothing stays pinned behind the content except the page title and its control.

## 6. Parity with the studio
The design studio artifact (Orbit Likeness) is the reference. When the app and the studio disagree, the studio wins unless the owner says otherwise. If you change one, change the other in the same piece of work, or log in AGENTS.md exactly what still differs.

## 7. Before you push
1. Build is green (`build.yml`).
2. Run `shots.yml` and look at every screen you touched next to the studio, at full size. Check alignment, type, spacing and that your orb exists exactly once.
3. Read your diff for copy: no subtitles, no em dashes, no exclamation points, sentence case.
4. Remove anything you added that doesn't do something yet. A switch that does nothing is worse than no switch.
5. Add a line to the handoff log in AGENTS.md.

If you're unsure, do less, make it perfect and ask.
