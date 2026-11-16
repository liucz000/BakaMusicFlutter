"""Regenerate About support QR assets from the addresses used by the UI.

Run from any directory with Python and qrcode[pil] installed.
QR payloads contain the address only; the selected network is shown in the UI.
"""
from pathlib import Path
import re

import qrcode

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "lib/features/settings/about_page.dart"
OUTPUT = ROOT / "assets/about"


def main():
    source = SOURCE.read_text(encoding="utf-8")
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for name, filename in (
        ("_usdtEvmAddress", "usdt-evm.png"),
        ("_usdtTronAddress", "usdt-tron.png"),
    ):
        match = re.search(rf"const {name}\s*=\s*'([^']+)';", source)
        if not match:
            raise ValueError(f"Missing address constant: {name}")
        qr = qrcode.QRCode(
            error_correction=qrcode.constants.ERROR_CORRECT_H,
            box_size=12,
            border=4,
        )
        qr.add_data(match[1])
        qr.make(fit=True)
        qr.make_image(fill_color="black", back_color="white").save(OUTPUT / filename)
        print(f"Generated {filename}: {match[1]}")


if __name__ == "__main__":
    main()
