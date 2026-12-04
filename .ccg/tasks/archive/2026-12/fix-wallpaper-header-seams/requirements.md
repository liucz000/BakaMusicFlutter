# Seamless wallpaper headers

The user identified thin or thick dark horizontal bands where wallpaper top bars
meet page content, including a thick band above local music's category controls.
ADB inspection of the installed page confirmed the location, which the user
explicitly verified. Correct shared small and collapsing top bars rather than
adding per-page separator overrides. Keep the wallpaper, actual background blur,
sharp foreground controls, retained state, scrolling and accessibility behavior.

Validate source blur as well as edge pixels: a mask that makes the backdrop
transparent can hide a seam by accidentally removing all blur. Preserve normal
and high-contrast surfaces. Distinguish inspecting the installed older build
from testing the repaired source; do not claim device repair without installation.
