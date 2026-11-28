# /// script
# requires-python = ">=3.12"
# ///
"""アイコンのピッカーに並べるアイコンのリストを、macOSのCoreGlyphs.bundleから作る（docs/symbol-picker.md）。

並び順はsymbol_order.plist、分類はsymbol_categories.plistとcategories.plist、検索の語はsymbol_search.plist、
使えるOSの版はname_availability.plistから取る。
検索の語には、SF Symbolsのアプリの`symbols_with_enhanced_keywords.plist`の詳しい語（`syringe`の「doctor」など）を足す。
CoreGlyphs.bundleの検索の語にはない語があるため。SF Symbolsのアプリがなければ止める。ビルドとテストには要らない。
symbol_restrictions.stringsにあるアイコン（Appleの製品を指すときだけに使えるもの）は入れない。
「すべて」と「新規」の分類は並べないので、持たない。
言語ごとの字形の変化形（`character.ja`、右から左に書く言語の`.rtl`など）は、元のアイコンがあれば入れない。元のアイコンと同じ形が並ぶため。

使い方: uv run Tools/build-symbol-data.py
"""

import json
import platform
import plistlib
from pathlib import Path

RESOURCES = Path("/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources")
ENHANCED_KEYWORDS = Path("/Applications/SF Symbols.app/Contents/Resources/symbols_with_enhanced_keywords.plist")
OUTPUT = Path("Packages/SciaCore/Sources/SciaCore/SymbolPalette/Resources/symbols.json")

# 分類の名前。iOSの日本語のUIでの言い方に合わせる。
CATEGORY_TITLES = {
    "draw": "描画",
    "variable": "可変カラー",
    "multicolor": "マルチカラー",
    "communication": "コミュニケーション",
    "weather": "天気",
    "maps": "マップ",
    "objectsandtools": "オブジェクトとツール",
    "devices": "デバイス",
    "cameraandphotos": "カメラと写真",
    "gaming": "ゲーム",
    "connectivity": "接続",
    "transportation": "交通機関",
    "automotive": "自動車",
    "accessibility": "アクセシビリティ",
    "privacyandsecurity": "プライバシーとセキュリティ",
    "human": "人",
    "home": "ホーム",
    "fitness": "フィットネス",
    "nature": "自然",
    "editing": "編集",
    "textformatting": "テキストフォーマット",
    "media": "メディア",
    "keyboard": "キーボード",
    "commerce": "コマース",
    "time": "時間",
    "health": "ヘルスケア",
    "shapes": "図形",
    "arrows": "矢印",
    "indices": "インデックス",
    "math": "数学",
}
SKIPPED_CATEGORIES = {"all", "whatsnew"}
# 言語ごとの字形の変化形の、名前の最後に付くマーカー。
LOCALIZED_SUFFIXES = {"ar", "bn", "el", "gu", "he", "hi", "ja", "km", "kn", "ko", "ml", "mni", "mr", "my", "or", "pa", "ru", "rtl", "sat", "si", "ta", "te", "th", "zh"}


def load(name: str):
    with open(RESOURCES / name, "rb") as file:
        return plistlib.load(file)


def main() -> None:
    if not ENHANCED_KEYWORDS.exists():
        raise SystemExit(f"{ENHANCED_KEYWORDS}がない。検索の語を足すのに使うので、AppleのサイトからSF Symbolsのアプリを入れてから作り直す")
    with open(ENHANCED_KEYWORDS, "rb") as file:
        enhanced = plistlib.load(file)
    categories = [entry for entry in load("categories.plist") if entry["key"] not in SKIPPED_CATEGORIES]
    unknown = [entry["key"] for entry in categories if entry["key"] not in CATEGORY_TITLES]
    if unknown:
        raise SystemExit(f"訳のない分類がある: {unknown}")
    index = {entry["key"]: position for position, entry in enumerate(categories)}
    availability = load("name_availability.plist")
    releases = availability["year_to_release"]
    available = availability["symbols"]
    symbol_categories = load("symbol_categories.plist")
    search = load("symbol_search.plist")
    restricted = set(load("symbol_restrictions.strings"))
    order = load("symbol_order.plist")
    names = set(order)
    symbols = []
    for name in order:
        if name in restricted or name not in available:
            continue
        base, _, suffix = name.rpartition(".")
        if suffix in LOCALIZED_SUFFIXES and base in names:
            continue
        entry = {"n": name, "i": releases[available[name]]["iOS"]}
        if found := [index[key] for key in symbol_categories.get(name, []) if key in index]:
            entry["c"] = found
        # 順を保ったまま、重なる語を除いてつなぐ。
        if terms := list(dict.fromkeys(search.get(name, []) + enhanced.get(name, []))):
            entry["k"] = terms
        symbols.append(entry)
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    data = {
        "macOS": platform.mac_ver()[0],
        "categories": [{"key": entry["key"], "title": CATEGORY_TITLES[entry["key"]], "icon": entry["icon"]} for entry in categories],
        "symbols": symbols,
    }
    OUTPUT.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n")
    print(f"{OUTPUT}: {len(symbols)} symbols in {len(categories)} categories, {len(restricted)} restricted symbols skipped")


if __name__ == "__main__":
    main()
