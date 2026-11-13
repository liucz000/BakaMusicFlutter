"""Pack libpag's 90 transparent reference frames into RGB alpha tiles.

Usage: python tool/pack_player_wave_mask.py INPUT_DIRECTORY OUTPUT.png
Requires Pillow. --decode-video additionally requires opencv-python and writes
the 90 alpha-frame intermediates from the extracted packed-alpha H.264 video.
"""

import argparse
from pathlib import Path

from PIL import Image


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--decode-video", action="store_true")
    args = parser.parse_args()
    if args.decode_video:
        import cv2

        capture = cv2.VideoCapture(str(args.input / "point-mask.mp4"))
        try:
            if (capture.get(cv2.CAP_PROP_FRAME_WIDTH),
                    capture.get(cv2.CAP_PROP_FRAME_HEIGHT),
                    capture.get(cv2.CAP_PROP_FPS),
                    capture.get(cv2.CAP_PROP_FRAME_COUNT)) != (750, 712, 30, 90):
                raise ValueError("Expected original 750x712 packed-alpha video, 30 FPS, 90 frames")
            for frame in range(90):
                ok, pixels = capture.read()
                if not ok:
                    raise ValueError(f"Missing source frame {frame}")
                # Top half contains RGB; bottom half is the monochrome alpha
                # plane. Its 356-line padded video bounds start at canvas y=44.
                # Cross-checked against libpag output (max 1/255 alpha error).
                alpha = Image.fromarray(cv2.cvtColor(pixels, cv2.COLOR_BGR2GRAY)[356:])
                canvas = Image.new("RGBA", (750, 400), (255, 255, 255, 0))
                full_alpha = Image.new("L", canvas.size)
                full_alpha.paste(alpha, (0, 44))
                canvas.putalpha(full_alpha)
                canvas.save(args.input / f"frame-{frame:03d}.png")
            if capture.read()[0]:
                raise ValueError("Unexpected trailing source frames")
        finally:
            capture.release()
    width, height = 375, 200
    stride_x, stride_y = width + 2, height + 2
    atlas = Image.new("RGB", (stride_x * 5, stride_y * 6))
    for tile in range(30):
        channels = []
        for channel in range(3):
            frame = tile * 3 + channel
            with Image.open(args.input / f"frame-{frame:03d}.png") as image:
                if image.size != (750, 400) or image.mode != "RGBA":
                    raise ValueError(f"Frame {frame} must be transparent 750x400 RGBA")
                channels.append(image.getchannel("A").resize(
                    (width, height), Image.Resampling.LANCZOS
                ))
        atlas.paste(Image.merge("RGB", channels), (
            tile % 5 * stride_x + 1,
            tile // 5 * stride_y + 1,
        ))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    atlas.save(args.output, optimize=True)
    print(f"Packed 90 frames into {atlas.size}: {args.output.stat().st_size} bytes")


if __name__ == "__main__":
    main()
