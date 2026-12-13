"""変換した地形 (GLB の隣の .json) ごとに、VIRTUAL SHIZUOKA の正射写真を切り出して、同じ名前の .jpg にする。

地形と同じ提供元 (静岡県、CC BY 4.0) の、同じタイルの正射写真 (2019/LP/Ortho/)。0.2 m/ピクセルで、地形の座標系 (EPSG:6676) と同じなので、
座標の変換はせず、地形メッシュの範囲 (.json の origin と size) に切り出すだけで、そのまま重なる。上が北。
ゲームは、実行中に写真を取りに行かず、この .jpg を読む。

使い方:
    python tools/fetch_ortho.py data/processed           # .jpg がない地形に作る
    python tools/fetch_ortho.py data/processed --force   # ある .jpg (例: 国土地理院の写真) も、作り直す

取ったファイルは、data/cache/virtual-shizuoka-ortho/ にためる (同じ zip を何度も取りに行かない)。
出典: VIRTUAL SHIZUOKA (静岡県) https://registry.opendata.aws/virtual_shizuoka/ (CC BY 4.0)
"""

import argparse
import io
import json
import re
import urllib.request
import zipfile
from collections.abc import Callable
from pathlib import Path

import numpy as np
from PIL import Image

URL = "https://virtual-shizuoka.s3.amazonaws.com/2019/LP/Ortho/{a}/{b}/{c}/{tile}.zip"
CACHE = Path(__file__).resolve().parent.parent / "data" / "cache" / "virtual-shizuoka-ortho"
TILE_PATTERN = re.compile(r"^(\d{2})([A-Z]{2})(\d{2})(\d{2})$")
MAX_PIXELS = 4096  # 出力の 1 辺の上限 (想定外に大きな範囲で、メモリを使い切らない)
MAX_ZIP_BYTES = 64 * 1024 * 1024  # zip の中の tif の、大きさの上限 (想定外に大きなファイルで、メモリを使い切らない)
MAX_SOURCE_PIXELS = 40_000_000  # 写真の画素数の上限 (展開すると巨大になる画像で、メモリを使い切らない。実際は 3,000,000)

# 取得: タイルの番号 → zip の中身 (バイト列)
Fetch = Callable[[str], bytes]


def tile_code(world_id: str) -> str | None:
    """世界の名前 (08OF3006-3ca2682b) から、タイルの番号 (08OF3006) を取り出す。タイルの名前でなければ None。"""
    code = world_id.split("-")[0]
    return code if TILE_PATTERN.match(code) else None


def ortho_url(tile: str) -> str:
    match = TILE_PATTERN.match(tile)
    if match is None:
        raise ValueError(f"タイルの番号ではありません: {tile}")
    return URL.format(a=match.group(1), b=match.group(2), c=match.group(3), tile=tile)


def download(tile: str, cache: Path = CACHE) -> bytes:
    """タイルの正射写真の zip を取る。取ったものは、cache にためる。"""
    path = cache / f"{tile}.zip"
    if path.exists():
        return path.read_bytes()
    request = urllib.request.Request(ortho_url(tile), headers={"User-Agent": "bokke-soul/fetch_ortho"})
    with urllib.request.urlopen(request, timeout=120) as response:
        data = response.read()
    zipfile.ZipFile(io.BytesIO(data)).testzip()  # zip として読めることを確かめてから、ためる
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".part")
    temporary.write_bytes(data)
    temporary.replace(path)  # 途中で止まっても、壊れた zip が、キャッシュに残らない
    return data


def read_ortho(archive: bytes) -> tuple[np.ndarray, tuple[float, float, float, float, float, float]]:
    """zip から、写真 (行 x 列 x RGB の配列) と、ワールドファイル (tfw の 6 つの数) を読む。"""
    with zipfile.ZipFile(io.BytesIO(archive)) as zf:
        images = [i for i in zf.infolist() if i.filename.lower().endswith((".tif", ".tiff"))]
        worlds = [i for i in zf.infolist() if i.filename.lower().endswith((".tfw", ".wld"))]
        if len(images) != 1 or len(worlds) != 1:
            raise ValueError("zip に、写真 (.tif) と、ワールドファイル (.tfw) が、1 つずつ必要です")
        if images[0].file_size > MAX_ZIP_BYTES:
            raise ValueError("写真が大きすぎます")
        image = Image.open(io.BytesIO(zf.read(images[0])))
        if image.width * image.height > MAX_SOURCE_PIXELS:
            raise ValueError("写真の画素数が多すぎます")
        image = image.convert("RGB")
        values = [float(v) for v in zf.read(worlds[0]).decode("ascii").split()]
    if len(values) != 6:
        raise ValueError("ワールドファイルが、6 つの数ではありません")
    return np.asarray(image), (values[0], values[1], values[2], values[3], values[4], values[5])


def render(
    origin: tuple[float, float],
    size: tuple[float, float],
    pixels: np.ndarray,
    world: tuple[float, float, float, float, float, float],
    meters_per_pixel: float | None = None,
) -> Image.Image:
    """測量座標の範囲 (origin = 西南の角の 東, 北。size = 東西, 南北の長さ) を、写真から切り出す。上が北。

    写真は、座標が回転していない (ワールドファイルの回転の項が 0)。範囲が写真の外へ少しはみ出す所は、いちばん端の色で埋める
    (隣のタイルの最初の列を足したメッシュは、写真より、0.5 m ほど広い)。
    """
    pixel_x, rotation_y, rotation_x, pixel_y, left, top = world
    if rotation_x != 0.0 or rotation_y != 0.0:
        raise ValueError("回転した写真には、対応していません")
    if pixel_x <= 0.0 or pixel_y >= 0.0:
        raise ValueError("上が北、左が西の写真だけに対応しています")
    step = meters_per_pixel if meters_per_pixel else pixel_x
    width = max(1, round(size[0] / step))
    height = max(1, round(size[1] / step))
    if width > MAX_PIXELS or height > MAX_PIXELS:
        raise ValueError(f"範囲が大きすぎます: {size[0]:.0f} x {size[1]:.0f} m")

    # 出力の各ピクセルの中心 → 写真の中の位置 (ピクセルの中心が整数)
    east = origin[0] + (np.arange(width) + 0.5) * size[0] / width
    north = origin[1] + size[1] - (np.arange(height) + 0.5) * size[1] / height
    col = (east - left) / pixel_x
    row = (north - top) / pixel_y
    source = pixels.astype(np.float64)
    c0 = np.clip(np.floor(col).astype(int), 0, source.shape[1] - 2)
    r0 = np.clip(np.floor(row).astype(int), 0, source.shape[0] - 2)
    fc = np.clip(col - c0, 0.0, 1.0)[None, :, None]
    fr = np.clip(row - r0, 0.0, 1.0)[:, None, None]
    c1, r1 = c0 + 1, r0 + 1
    out = (
        source[np.ix_(r0, c0)] * (1 - fr) * (1 - fc)
        + source[np.ix_(r0, c1)] * (1 - fr) * fc
        + source[np.ix_(r1, c0)] * fr * (1 - fc)
        + source[np.ix_(r1, c1)] * fr * fc
    )
    return Image.fromarray(np.clip(np.rint(out), 0, 255).astype(np.uint8))


def sidecar_extent(sidecar: dict) -> tuple[str, tuple[float, float], tuple[float, float]]:
    """.json から、(タイルの番号、origin の 東 北、東西 南北の長さ) を読む。足りなければ ValueError。"""
    origin, size, world_id = sidecar.get("origin"), sidecar.get("size"), sidecar.get("world_id")
    if not (isinstance(origin, list) and len(origin) == 3 and isinstance(size, list) and len(size) == 3):
        raise ValueError("origin と size がありません")
    tile = tile_code(world_id) if isinstance(world_id, str) else None
    if tile is None:
        raise ValueError("world_id から、タイルの番号を読めません")
    # size は、GLB の軸 (x = 東、y = 高さ、z = 南) の順
    return tile, (float(origin[0]), float(origin[1])), (float(size[0]), float(size[2]))


def build(directory: Path, fetch: Fetch = download, force: bool = False) -> list[Path]:
    """directory の、全ての地形 (.json) に、写真 (.jpg) を作る。作った .jpg を返す。"""
    written = []
    for sidecar_path in sorted(directory.glob("*.json")):
        output = sidecar_path.with_suffix(".jpg")
        if output.exists() and not force:
            print(f"そのまま: {output.name}")
            continue
        try:
            sidecar = json.loads(sidecar_path.read_text(encoding="utf-8"))
            tile, origin, size = sidecar_extent(sidecar)
        except (ValueError, json.JSONDecodeError) as error:
            print(f"飛ばす: {sidecar_path.name} ({error})")
            continue
        pixels, world = read_ortho(fetch(tile))
        image = render(origin, size, pixels, world)
        image.save(output, quality=92)
        print(f"作った: {output.name} ({image.width} x {image.height})")
        written.append(output)
    return written


def main() -> None:
    parser = argparse.ArgumentParser(description="地形ごとに、VIRTUAL SHIZUOKA の正射写真 (.jpg) を作る")
    parser.add_argument("directory", type=Path, help="変換した地形の置き場 (例: data/processed)")
    parser.add_argument("--force", action="store_true", help="ある .jpg も、作り直す")
    args = parser.parse_args()
    build(args.directory, force=args.force)


if __name__ == "__main__":
    main()
