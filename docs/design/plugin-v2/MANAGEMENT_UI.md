# Plugin management

The page serves listeners who add music sources, choose LX scripts and maintain
their installed plugins. Copy describes listening actions and results; package
IDs, protocol namespaces and conversion details stay in implementation data.

## Page structure

- Separate music sources and LX scripts with two compact tabs.
- Keep import in the top-right add action, without a duplicate in-page button.
  Put occasional maintenance actions in the page menu.
- Use a consistent source row: name, original displayed version, author and
  state. Show the chosen LX script only on sources that can use one.
- Keep plugin details, variables, update and removal in contextual actions.
- Retired installations remain visible and stopped, with the existing explicit
  replacement flow. Successful replacement retires their original installation.

## Selection and overlays

Selection changes the app bar into selection controls. Batch actions remain in a
fixed bottom dock outside the scrolling list, with safe-area and content spacing.
Scrolling to the last source must not hide update or removal. Enable switches
remain on each source row.

Choose an LX script through the shared adaptive choice sheet. A contextual menu
must close before opening another overlay. Dismissing the sheet leaves the page
interactive; choosing a script awaits the saved binding before showing success.

## Metadata boundaries

LX `conversion.originalVersion` is the listener-facing version when present.
The validated V2 manifest version remains the runtime/update contract version.
Display known source namespaces as uppercase platform codes: WY, QQ, KG, KW and
MG. Preserve unknown source names without inventing support.

Only the exact public WY, QQ, KG, KW and MG provider/source pairs with
`media.prepare` expose LX selection. Apple Music, Bilibili and internal providers
do not. This is an application policy, independent of the generic V2 contract.

## Validation

Cover narrow and wide layouts, scrolling during selection, the real contextual
menu-to-choice flow, source eligibility, retained migration/import journeys and
original LX metadata. Widget rendering establishes host UI evidence; device
playback and platform builds require separate verification.

## Custom wallpaper

Each plugin route owns the shared `ThemeWallpaper` background. Both scaffold
layers remain transparent, with scoped translucent surfaces and the shared header
blur. The page uses the global image, fit, blur and scrim preferences; it adds no
independent background configuration. High-contrast mode retains stronger
surfaces. Toggling wallpaper preserves the page state and selection.
