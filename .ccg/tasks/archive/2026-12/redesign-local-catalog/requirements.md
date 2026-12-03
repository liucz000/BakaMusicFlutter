# Shared local catalog

Both the local Music tab and online local-audio entry use LocalMusicView. Redesign the actual catalog, keeping original-file playback, shared collection details, wallpaper and dock. Reference Halcyon source at 8aaca37f (HomeSortModels.kt, AlbumSortModels.kt, ArtistSortModels.kt, FolderSortModels.kt and library search components); source inspection is not runtime evidence.

## Value clarity — needs improvement
The page should answer “find and play music on this device”. Prioritize songs, albums, artists and folders. Maintenance belongs in overflow. Check: can a listener start browsing without understanding sources?

## Value timeline — immediate
Browsing and playback should be available immediately after indexing. Keep controls compact; reveal the search editor only on request. Check: does the initial viewport show music rather than controls?

## Value perception — needs improvement
Show the active category, its count and chosen sort. Each category retains its own preference; play order must match song order. Check: can a listener tell why these items appear in this order?

## Value discovery — progressive
Provide clear search and sorting affordances alongside categories. Empty states offer a useful next action. Check: can the user locate an album and return without losing their browsing context?

These four dimensions guide copy and hierarchy; no market or device claims are made. This work addresses the existing P0 find-and-play journey, without extending local source policy.

## Layout refinement

User explicitly requests distinctive layouts, also referencing Melox fd1f0b7: AlbumLibraryScreen.kt, ArtistLibraryScreen.kt, FolderLibraryScreen.kt and ResponsiveGrid.kt. Albums default to cover grids, artists to circular portrait grids and folders to artwork/path rows. Each category offers independent persisted list/grid layouts. Songs offer cover and compact numbered rows. These are source-inspired changes, not claims of running either reference app.
