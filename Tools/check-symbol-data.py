"""アイコンのピッカーのデータ（docs/symbol-picker.md）を作ったmacOSより、手元のmacOSが新しければ警告を出す。失敗にはしない。

データは新しいアイコンを並べたくなったときに頼まれて作り直すので、新しいmacOSに上げただけでは作り直さない。
"""

import json
import platform
from pathlib import Path

DATA = Path("Packages/SciaCore/Sources/SciaCore/SymbolPalette/Resources/symbols.json")


def version(text: str) -> tuple[int, ...]:
    return tuple(int(part) for part in text.split(".") if part.isdigit())


built = json.loads(DATA.read_text())["macOS"]
local = platform.mac_ver()[0]
if local and version(local) > version(built):
    print(f"{DATA}: warning: アイコンのデータはmacOS {built}で作った。手元はmacOS {local}なので、新しいアイコンを並べるならuv run Tools/build-symbol-data.pyで作り直す")
