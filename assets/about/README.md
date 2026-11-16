# USDT support QR codes

The About page pairs each QR code with an explicitly selected network:

| Asset | Networks | Address |
| --- | --- | --- |
| `usdt-evm.png` | BNB Smart Chain (BEP20), Ethereum (ERC20) | `0xf8514927a34eac13ff7807a6428e20b7afd49e84` |
| `usdt-tron.png` | Tron (TRC20) | `TPnm9KKrcS7u1v8AZxnxC2CZSPRtwWqFrK` |

Payloads contain the raw address, matching the owner's supplied Binance QR
images. The UI tells the sender to choose the selected USDT network.

Regenerate with `python tool/generate_support_qr.py` after installing
`qrcode[pil]`. The script reads the address constants from `about_page.dart`;
update those constants and regenerate the PNG files together. Decode the
resulting images independently before distributing an address change.
