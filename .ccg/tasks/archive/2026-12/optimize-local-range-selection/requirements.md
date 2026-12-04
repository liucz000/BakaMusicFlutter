# Local range-selection lookup optimization

The local Favorites collection detail supports selecting a contiguous range and removing those favorites in one action. Keep that P0 collection-management journey responsive as the loaded collection grows by avoiding repeated full-snapshot identity scans for each range gesture.

Reuse the existing `BatchSelectionIndex` so repeated gesture lookups use the frozen identity map while preserving first-match behavior for duplicate IDs and visible snapshot ordering. Keep the change limited to this lookup and its snapshot lifecycle; preserve gesture intent, inclusion, selection state, and batch-removal behavior.

Review index creation and retirement on selection start, partial removal, selection exit and owner changes. Validate real local collection gestures in both selection and clearing directions, relevant Flutter tests and analyzer, and an isolated host benchmark. Host timing is not device latency proof.
