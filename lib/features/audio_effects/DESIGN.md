# Component contract

`AudioEffectsSettings` serializes native commands, merges changes against the last
durable preferences and publishes immutable snapshots. Native code owns preset
parsing, filter validation and frequency response. Failed commands preserve the
committed view; failed audio activation remains eligible for retry.

The sheet uses the shared adaptive presenter and application colors. Each control
belongs to a rounded section. Content scrolls independently of the header, with
local editor/preset navigation consuming back before sheet dismissal. Slider
drafts paint immediately and commit only when dragging ends. Document imports
admit text/JSON up to 64 KiB; cancellation produces no success message.
