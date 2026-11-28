# Plugin management

The page serves listeners who add music sources, choose resolvers and maintain
their installed plugins. Copy describes listening actions and results; package
IDs, protocol namespaces and conversion details stay in implementation data.

## Page structure

- Separate music plugins and resolver plugins with two compact icon tabs.
- Keep import in the top-right add action, without a duplicate in-page button.
  Put occasional maintenance actions in the page menu.
- Use a consistent source row: name, original displayed version, author and
  state. Show the chosen resolver only on sources that can use one.
- Music plugin cards and native V2 resolver cards use the extension icon. LX
  conversions and retired LX records use the waveform icon. Determine LX origin
  from `conversion.format == 'lx-to-v2'` or the retired record, never its name.
- Keep plugin details, variables, update and removal in contextual actions.
- Retired installations remain visible and stopped, with the existing explicit
  replacement flow. Successful replacement retires their original installation.

## Selection and overlays

Selection changes the app bar into selection controls. Batch actions remain in a
fixed bottom dock outside the scrolling list, with safe-area and content spacing.
Scrolling to the last source must not hide update or removal. Enable switches
remain on each source row.

Choose a resolver through the shared adaptive choice sheet. A contextual menu
must close before opening another overlay. Dismissing the sheet leaves the page
interactive; choosing a resolver awaits the saved binding before showing success.

## Metadata boundaries

LX `conversion.originalVersion` is the listener-facing version when present.
The validated V2 manifest version remains the runtime/update contract version.
Resolver compatibility captions show uppercase main-series codes, such as WY,
QQ and SODA. Derive them from installed direct `cc.baka.<series>` providers whose
declared `sourceId` appears in the resolver's `sources` and which declare
`media.prepare`. Include disabled installation metadata; omit uninstalled,
foreign, internal and nested providers. Plugin titles retain manifest names.

Every direct `cc.baka.<series>` main provider with `media.prepare` can select an
enabled compatible resolver. This includes Apple Music, Bilibili and future
series without an application allowlist. Match the actual declared protocol;
never infer a source version from the series. Internal, foreign and nested
providers remain excluded. This is an application policy, independent of the
generic V2 contract, and saved bindings follow the same rule on restoration.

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
