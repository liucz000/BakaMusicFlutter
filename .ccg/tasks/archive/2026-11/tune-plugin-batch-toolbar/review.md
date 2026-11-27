# Review

- Reduced the batch selection title to 17 px and replaced the select-all checkbox/text with an icon action matching clear selection. Tooltip and checked/mixed semantics remain available.
- Made the AppBar Material transparent for active wallpaper outside high contrast and explicitly disabled surface tint. Existing shared header blur, layout, and wallpaper ancestry remain intact.
- Extended wallpaper pixel verification to the header and updated batch tests for the icon action and smaller title.
- Passed 47 plugin and navigation regression tests, including all three required transition suites.
- Static analysis reports only the existing Material import deprecation infos.
- Local diff review and diff whitespace check passed. No external Claude calls.
