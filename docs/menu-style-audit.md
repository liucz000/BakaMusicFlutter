# Menu Style Audit

All option menus use the existing Miuix visual system. `BakaMenu` wraps the
window-level Miuix dropdown, so it also works on Material routes and inside
the plugin import sheet. It preserves selected, disabled and destructive states.

Migrated: home platform, player quality, plugin actions, plugin import type,
and collection sorting. Track actions and playlist selection use the shared
Miuix-styled choice sheet with bounded scrolling. Existing library, download
and settings menus already use Miuix and are retained. Confirmation, information
and text-entry dialogs are not option menus and are outside this change.

Home persists the stable plugin ID in `home.platform.v1`. It restores after
startup registry loading, survives ordering and display-name changes, and falls
back while a preferred plugin is unavailable without erasing the preference.

The seek slider reserves 12 pixels on each side, matching its maximum overlay
radius, inside the existing 32-pixel control height. This prevents clipping by
the collapsing controls without changing seek or preview semantics.

Tests cover provider restoration after registry reload, provider reorder and
disable/enable, menus outside MiuixScaffold, disabled items, selection/dismissal,
and seeks to both endpoints. Full Flutter suite: 150 passing tests.
