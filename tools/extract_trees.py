"""VIRTUAL SHIZUOKA の点群 (LAS) から、木の位置と高さを求めて、<タイル>.trees.json に書く。

点群の、地面 (クラス 2) 以外の点 (木、草、建物) の、地面からの高さを、1 m 角の格子に集めて (樹冠の高さのモデル)、
その山の頂 (3 m 以上) を、木の頂とする。樹冠の半径は、高さから見積もる。
種類 (落葉樹か、針葉樹か) は、正射写真の色 (濃い緑なら、針葉樹) で決める。写真がなければ、すべて落葉樹。

使い方:
    python tools/extract_trees.py <点群の zip> <標高 (DEM.txt)> <出力 (.trees.json)> [--ortho <写真 (.jpg)>] [--origin 東 北]

地面の高さは、地形メッシュと同じ標高グリッド (DEM) から求める (点群の地面の点ではなく)。ゲームの地面に、木の根元が合う。
出力は、測量座標の原点 (東、北。地形の .json の origin) からの、東と北の距離で持つ。
出典: VIRTUAL SHIZUOKA (静岡県) https://registry.opendata.aws/virtual_shizuoka/ (CC BY 4.0)
"""

import argparse
import json
import zipfile
from pathlib import Path

import laspy
import numpy as np
from PIL import Image
from scipy import ndimage

from dem_to_mesh import load_dem

CELL = 1.0  # 樹冠の高さを集める格子の大きさ (m)
MIN_HEIGHT = 3.0  # これより低いものは、木とは見なさない (草、低木)
MAX_HEIGHT = 50.0  # これより高いものは、ノイズ (鳥、電線など)
PEAK_WINDOW = 3  # 山の頂を探す窓 (格子の数。3 m)。木どうしの、最も近い間隔の目安。大きいと、間の木を拾えない
SMOOTH_SIGMA = 0.8  # 山の頂を探す前の、なめらかにする幅 (格子の数)
CROWN_RATIO = 0.28  # 樹冠の半径 = 高さ x この値 (下限と上限あり)
MIN_RADIUS, MAX_RADIUS = 1.0, 4.5
CHUNK = 2_000_000  # 点群を、この数ずつ読む (1 タイルは約 3,500 万点)
IGNORED_CLASSES = {2, 7, 18}  # 地面、低いノイズ、高いノイズ
CONIFER_GREENNESS = 5.0  # 写真の、緑 - (赤 + 青) / 2 が、これ以上で、
CONIFER_MAX_BRIGHTNESS = 100.0  # かつ、明るさ (赤緑青の平均) が、これ以下なら、針葉樹 (冬の落葉樹は、茶色や灰色で、明るい。濃い緑は、針葉樹の林)
CONIFER_STRONG_GREENNESS = 8.0  # 緑がこれ以上に強ければ、明るくても、針葉樹 (日の当たる若い針葉樹)
KIND_DECIDUOUS, KIND_CONIFER = 0, 1


def ground_lookup(xs: np.ndarray, ys: np.ndarray, z: np.ndarray):
    """標高グリッドから、(東, 北) の地面の高さを返す関数を作る (いちばん近い格子点)。欠けた所は NaN。"""
    step_x, step_y = float(xs[1] - xs[0]), float(ys[1] - ys[0])

    def at(east: np.ndarray, north: np.ndarray) -> np.ndarray:
        col = np.rint((east - xs[0]) / step_x).astype(np.int64)
        row = np.rint((north - ys[0]) / step_y).astype(np.int64)
        inside = (col >= 0) & (col < len(xs)) & (row >= 0) & (row < len(ys))
        out = np.full(east.shape, np.nan)
        out[inside] = z[row[inside], col[inside]]
        return out

    return at


def canopy_heights(chunks, ground, origin: tuple[float, float], shape: tuple[int, int]) -> np.ndarray:
    """点群 (x, y, z, classification の組を、順に) から、1 m 角ごとの、地面からの最も高い点の高さを求める。点がない所は 0。"""
    rows, cols = shape
    chm = np.zeros(shape)
    for x, y, z, classification in chunks:
        keep = ~np.isin(classification, list(IGNORED_CLASSES))
        x, y, z = x[keep], y[keep], z[keep]
        height = z - ground(x, y)  # 地面がない (NaN) 所は、あとで落ちる
        ok = np.isfinite(height) & (height >= 0.5) & (height <= MAX_HEIGHT)
        x, y, height = x[ok], y[ok], height[ok]
        col = np.floor((x - origin[0]) / CELL).astype(np.int64)
        row = np.floor((y - origin[1]) / CELL).astype(np.int64)
        inside = (col >= 0) & (col < cols) & (row >= 0) & (row < rows)
        np.maximum.at(chm, (row[inside], col[inside]), height[inside])
    return chm


def find_trees(chm: np.ndarray) -> list[tuple[float, float, float]]:
    """樹冠の高さの格子から、木の頂を探す。[(東の位置 m、北の位置 m、高さ m)] を返す (格子の左下の角から)。

    山の頂は、なめらかにした高さで探し (点の疎密で、1 本が 2 本に割れないように)、高さは、元の格子の、頂のまわり (3 x 3) の最大で測る。
    """
    smooth = ndimage.gaussian_filter(chm, sigma=SMOOTH_SIGMA)
    peaks = (smooth == ndimage.maximum_filter(smooth, size=PEAK_WINDOW)) & (smooth >= MIN_HEIGHT * 0.5)
    labels, count = ndimage.label(peaks)  # 平らな頂 (同じ高さが並ぶ所) は、1 本にまとめる
    if count == 0:
        return []
    top = ndimage.maximum_filter(chm, size=3)
    centers = ndimage.center_of_mass(peaks, labels, range(1, count + 1))
    trees = []
    for row, col in centers:
        r, c = min(int(round(row)), chm.shape[0] - 1), min(int(round(col)), chm.shape[1] - 1)
        height = float(top[r, c])
        if height >= MIN_HEIGHT:
            trees.append(((col + 0.5) * CELL, (row + 0.5) * CELL, height))
    return trees


def classify(trees, photo: np.ndarray | None, origin: tuple[float, float], extent: tuple[float, float]) -> list[int]:
    """写真の色 (濃い緑なら針葉樹) で、種類を決める。photo は、origin から extent (東西、南北の長さ) の範囲に重なる、行 x 列 x RGB。"""
    if photo is None:
        return [KIND_DECIDUOUS] * len(trees)
    height, width = photo.shape[:2]
    kinds = []
    for east, north, _ in trees:
        col = int(np.clip(east / extent[0] * width, 0, width - 1))
        row = int(np.clip((extent[1] - north) / extent[1] * height, 0, height - 1))  # 写真は、上が北
        half = max(1, int(round(1.5 / extent[0] * width)))
        window = photo[max(0, row - half): row + half + 1, max(0, col - half): col + half + 1].reshape(-1, 3).astype(float)
        red, green, blue = window.mean(axis=0)
        greenness = green - (red + blue) / 2.0
        dark_green = greenness >= CONIFER_GREENNESS and (red + green + blue) / 3.0 <= CONIFER_MAX_BRIGHTNESS
        kinds.append(KIND_CONIFER if dark_green or greenness >= CONIFER_STRONG_GREENNESS else KIND_DECIDUOUS)
    return kinds


def read_las_chunks(archive: Path):
    """zip の中の LAS を、CHUNK 点ずつ読む。(x, y, z, classification) を返す。"""
    with zipfile.ZipFile(archive) as zf:
        names = [n for n in zf.namelist() if n.lower().endswith(".las")]
        if len(names) != 1:
            raise ValueError("zip に、LAS が 1 つ必要です")
        with zf.open(names[0]) as stream, laspy.open(stream) as reader:
            for points in reader.chunk_iterator(CHUNK):
                yield np.asarray(points.x), np.asarray(points.y), np.asarray(points.z), np.asarray(points.classification)


def extract(
    chunks,
    dem: tuple[np.ndarray, np.ndarray, np.ndarray],
    photo: np.ndarray | None = None,
    origin: tuple[float, float] | None = None,
) -> dict:
    """点群と標高から、木の一覧を作る。origin (東、北) は、出力の基準 (地形の .json の origin)。省略は、標高グリッドの西南の角。"""
    xs, ys, z = dem
    corner = (float(xs[0]), float(ys[0]))
    base = origin if origin is not None else corner
    extent = (float(xs[-1] - xs[0]) + CELL, float(ys[-1] - ys[0]) + CELL)
    shape = (int(np.ceil(extent[1] / CELL)), int(np.ceil(extent[0] / CELL)))
    chm = canopy_heights(chunks, ground_lookup(xs, ys, z), corner, shape)
    found = find_trees(chm)
    kinds = classify(found, photo, corner, extent)
    ground = ground_lookup(xs, ys, z)
    trees = []
    for (east, north, height), kind in zip(found, kinds):
        e, n = corner[0] + east, corner[1] + north
        base_z = ground(np.array([e]), np.array([n]))[0]
        if not np.isfinite(base_z):
            continue
        radius = float(np.clip(height * CROWN_RATIO, MIN_RADIUS, MAX_RADIUS))
        trees.append([round(float(e - base[0]), 1), round(float(n - base[1]), 1), round(float(base_z), 2), round(float(height), 1), round(radius, 1), int(kind)])
    return {"version": 1, "origin": [base[0], base[1]], "fields": ["east", "north", "ground_z", "height", "radius", "kind"], "trees": trees}


def main() -> None:
    parser = argparse.ArgumentParser(description="点群 (LAS) から、木の位置と高さを求める")
    parser.add_argument("archive", type=Path, help="点群の zip (2019/LP/Ground/ のもの)")
    parser.add_argument("dem", type=Path, help="標高グリッド (08OF3006_DEM.txt)")
    parser.add_argument("output", type=Path, help="出力 (.trees.json)")
    parser.add_argument("--ortho", type=Path, help="正射写真 (.jpg。fetch_ortho.py の出力)。針葉樹を見分ける")
    parser.add_argument("--origin", type=float, nargs=2, metavar=("EAST", "NORTH"), help="出力の基準 (地形の .json の origin の 東、北)")
    args = parser.parse_args()

    dem = load_dem(args.dem)
    photo = np.asarray(Image.open(args.ortho).convert("RGB")) if args.ortho else None
    result = extract(read_las_chunks(args.archive), dem, photo, tuple(args.origin) if args.origin else None)
    temporary = args.output.with_suffix(args.output.suffix + ".tmp")
    temporary.write_text(json.dumps(result, separators=(",", ":")), encoding="utf-8")
    temporary.replace(args.output)
    conifers = sum(1 for t in result["trees"] if t[5] == KIND_CONIFER)
    print(f"{args.output.name}: 木 {len(result['trees'])} 本 (針葉樹 {conifers}、落葉樹 {len(result['trees']) - conifers})")


if __name__ == "__main__":
    main()
