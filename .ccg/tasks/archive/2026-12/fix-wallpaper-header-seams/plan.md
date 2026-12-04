# Header boundary repair

Investigate shared small and collapsing headers, local browse TabBar and Material
secondary top bars. Keep wallpaper, blur, foreground readability, scroll ownership
and navigation ancestry intact. Exclude concurrent local file deletion edits.

Lead owns shared header fixes and pixel tests. Read-only investigator checks the
shared scaffold/package implementation and likely dark seam causes independently.
Reproduce before choosing a correction; verify both theme modes, scroll state and
header boundary pixels. Run required navigation regression suites, local music
and wallpaper tests. Local review, archive and atomic commit follow.

External Claude calls remain disabled by user instruction.
