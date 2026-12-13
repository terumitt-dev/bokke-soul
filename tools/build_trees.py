"""変換した地形 (data/processed/*.json) の全てに、木の一覧 (<タイル>.trees.json) を作る。

タイルごとに、点群の zip (data/cache/virtual-shizuoka-ground/<タイル>.zip。なければ、取る。1 つ約 650 MB)、標高グリッド
(data/raw/virtual-shizuoka/2019-LP-Grid-<タイル>/<タイル>_DEM.txt)、正射写真 (<タイル>.jpg。あれば、針葉樹を見分ける) から、extract_trees で作る。

使い方:
    python tools/build_trees.py data/processed
    python tools/build_trees.py data/processed --force   # ある .trees.json も、作り直す

出典: VIRTUAL SHIZUOKA (静岡県) https://registry.opendata.aws/virtual_shizuoka/ (CC BY 4.0)
"""

import argparse
import json
import re
import urllib.request
from pathlib import Path

import numpy as np
from PIL import Image

import extract_trees
from dem_to_mesh import load_dem

ROOT = Path(__file__).resolve().parent.parent
GROUND_CACHE = ROOT / "data" / "cache" / "virtual-shizuoka-ground"
RAW = ROOT / "data" / "raw" / "virtual-shizuoka"
TILE_PATTERN = re.compile(r"^(\d{2})([A-Z]{2})(\d{2})(\d{2})$")  # 08OF3006 → 08 / OF / 30 / 06
GROUND_URL = "https://virtual-shizuoka.s3.amazonaws.com/2019/LP/Ground/{a}/{b}/{c}/{tile}.zip"


def tile_code(world_id: str) -> str | None:
    """世界の名前 (08OF3006-3ca2682b) から、タイルの番号 (08OF3006) を取り出す。タイルの名前でなければ None。"""
    code = world_id.split("-")[0]
    return code if TILE_PATTERN.match(code) else None


def ground_zip(tile: str, cache: Path = GROUND_CACHE) -> Path:
    """点群の zip。なければ、取る (途中で止まっても、壊れた zip が残らないよう、一時ファイル経由)。"""
    path = cache / f"{tile}.zip"
    if path.exists():
        return path
    match = TILE_PATTERN.match(tile)
    if match is None:
        raise ValueError(f"タイルの番号ではありません: {tile}")
    url = GROUND_URL.format(a=match.group(1), b=match.group(2), c=match.group(3), tile=tile)
    cache.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".part")
    request = urllib.request.Request(url, headers={"User-Agent": "bokke-soul/build_trees"})
    with urllib.request.urlopen(request, timeout=120) as response, temporary.open("wb") as out:
        while chunk := response.read(1 << 20):
            out.write(chunk)
    temporary.replace(path)
    return path


def read_photo(path: Path) -> np.ndarray | None:
    """正射写真 (針葉樹を見分ける用)。なければ、壊れていれば、None (写真なしで、すべて落葉樹として進める。数タイルの処理を止めない)。"""
    if not path.exists():
        return None
    try:
        return np.asarray(Image.open(path).convert("RGB"))
    except (OSError, ValueError) as error:  # 壊れた画像 (PIL の UnidentifiedImageError は OSError の仲間)
        print(f"写真を読めないので、写真なしで進めます: {path.name} ({error})")
        return None


def build(directory: Path, force: bool = False, cache: Path = GROUND_CACHE, raw: Path = RAW) -> list[Path]:
    written = []
    for sidecar_path in sorted(directory.glob("*.json")):
        if sidecar_path.name.endswith(".trees.json"):
            continue
        output = sidecar_path.with_name(sidecar_path.stem + ".trees.json")
        if output.exists() and not force:
            print(f"そのまま: {output.name}")
            continue
        try:
            sidecar = json.loads(sidecar_path.read_text(encoding="utf-8"))
            tile = tile_code(sidecar.get("world_id", "")) if isinstance(sidecar.get("world_id"), str) else None
            origin = sidecar.get("origin")
            if tile is None or not (isinstance(origin, list) and len(origin) == 3):
                raise ValueError("world_id (タイルの番号) と origin が要ります")
            dem_path = raw / f"2019-LP-Grid-{tile}" / f"{tile}_DEM.txt"
            if not dem_path.exists():
                raise ValueError(f"標高グリッドがありません: {dem_path}")
        except (ValueError, json.JSONDecodeError) as error:
            print(f"飛ばす: {sidecar_path.name} ({error})")
            continue
        photo = read_photo(sidecar_path.with_suffix(".jpg"))
        result = extract_trees.extract(
            extract_trees.read_las_chunks(ground_zip(tile, cache)), load_dem(dem_path), photo, (float(origin[0]), float(origin[1]))
        )
        temporary = output.with_suffix(output.suffix + ".tmp")
        temporary.write_text(json.dumps(result, separators=(",", ":")), encoding="utf-8")
        temporary.replace(output)
        conifers = sum(1 for t in result["trees"] if t[5] == extract_trees.KIND_CONIFER)
        print(f"作った: {output.name} (木 {len(result['trees'])} 本、針葉樹 {conifers})")
        written.append(output)
    return written


def main() -> None:
    parser = argparse.ArgumentParser(description="地形ごとに、木の一覧 (.trees.json) を作る")
    parser.add_argument("directory", type=Path, help="変換した地形の置き場 (例: data/processed)")
    parser.add_argument("--force", action="store_true", help="ある .trees.json も、作り直す")
    args = parser.parse_args()
    build(args.directory, force=args.force)


if __name__ == "__main__":
    main()
