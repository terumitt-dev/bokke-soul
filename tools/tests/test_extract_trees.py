import io
import json
import zipfile

import laspy
import numpy as np
import pytest

import extract_trees as et

X0, Y0 = 1000.25, 3000.25  # 標高グリッドの、西南の角 (格子点の中心)
COLS, ROWS = 80, 60  # 0.5 m 間隔 = 東西 40 m、南北 30 m


def dem():
    xs = X0 + np.arange(COLS) * 0.5
    ys = Y0 + np.arange(ROWS) * 0.5
    gx, _ = np.meshgrid(xs, ys)
    z = 100.0 + 0.1 * (gx - X0)  # 東へ上る斜面 (0.1 m/m)。木の高さは、地面からの高さで測る
    return xs, ys, z


def ground_z(east):
    return 100.0 + 0.1 * (east - X0)


def cone(east, north, height, radius, count=4000, seed=0):
    """円錐の形に点を撒く。高さは、地面から。頂に点が 1 つ必ず入る。"""
    rng = np.random.default_rng(seed)
    h = rng.uniform(0.5, height, count)
    r = radius * (1.0 - h / height) * np.sqrt(rng.uniform(0, 1, count))
    a = rng.uniform(0, 2 * np.pi, count)
    x, y = east + r * np.cos(a), north + r * np.sin(a)
    z = ground_z(x) + h
    return np.append(x, east), np.append(y, north), np.append(z, ground_z(east) + height)


def chunks_of(*groups, ground_points=True):
    """(x, y, z, クラス) の組。地面の点 (クラス 2) と、それぞれの点 (クラス 1) を、2 つの塊に分けて渡す。"""
    xs, ys, z = dem()
    out = []
    if ground_points:
        gx, gy = np.meshgrid(xs, ys)
        out.append((gx.ravel(), gy.ravel(), z.ravel(), np.full(gx.size, 2, dtype=np.uint8)))
    for x, y, z_, cls in groups:
        out.append((x, y, z_, np.full(len(x), cls, dtype=np.uint8)))
    return out


def tree_groups():
    t1 = cone(1020.0, 3010.0, 10.0, 3.0, seed=1)
    t2 = cone(1030.0, 3020.0, 5.0, 2.0, seed=2)
    bush = cone(1010.0, 3020.0, 1.5, 1.0, seed=3)
    return [(*t1, 1), (*t2, 1), (*bush, 1)]


def test_finds_each_tree_with_position_and_height_above_ground():
    result = et.extract(chunks_of(*tree_groups()), dem())
    trees = result["trees"]
    assert len(trees) == 2  # 低木 (1.5 m) は、木ではない
    by_height = sorted(trees, key=lambda t: -t[3])
    tall, short = by_height
    assert abs(tall[0] - (1020.0 - X0)) < 1.0 and abs(tall[1] - (3010.0 - Y0)) < 1.0
    assert abs(tall[3] - 10.0) < 1.0  # 斜面の上でも、地面からの高さで 10 m
    assert abs(short[0] - (1030.0 - X0)) < 1.0 and abs(short[1] - (3020.0 - Y0)) < 1.0
    assert abs(short[3] - 5.0) < 1.0


def test_tree_base_follows_the_dem_ground():
    result = et.extract(chunks_of(*tree_groups()), dem())
    tall = max(result["trees"], key=lambda t: t[3])
    assert abs(tall[2] - ground_z(1020.0)) < 0.6  # 根元の標高は、標高グリッドの地面


def test_crown_radius_grows_with_height_within_limits():
    result = et.extract(chunks_of(*tree_groups()), dem())
    tall = max(result["trees"], key=lambda t: t[3])
    short = min(result["trees"], key=lambda t: t[3])
    assert tall[4] > short[4]
    assert et.MIN_RADIUS <= short[4] and tall[4] <= et.MAX_RADIUS


def test_ground_and_noise_points_are_not_trees():
    x = np.array([1015.0, 1015.0])
    y = np.array([3015.0, 3015.0])
    noise = (x, y, np.array([ground_z(1015.0) + 30.0, ground_z(1015.0) + 30.0]), 7)  # 高いノイズ
    high = (x + 5, y, np.array([ground_z(1020.0) + 80.0] * 2), 1)  # 高すぎる (鳥など)
    assert et.extract(chunks_of(noise, high), dem())["trees"] == []


def test_origin_shifts_output_but_not_the_trees():
    base = et.extract(chunks_of(*tree_groups()), dem())["trees"]
    shifted = et.extract(chunks_of(*tree_groups()), dem(), origin=(X0 - 10.0, Y0 - 20.0))["trees"]
    assert len(base) == len(shifted)
    for a, b in zip(sorted(base), sorted(shifted)):
        assert abs((b[0] - a[0]) - 10.0) < 0.11 and abs((b[1] - a[1]) - 20.0) < 0.11 and a[2:] == b[2:]


def test_dark_green_trees_are_conifers_and_brown_are_deciduous():
    # 写真 (上が北): 範囲は、東西 40.5 m、南北 30.5 m。茶色の中に、短い木 (東 1030、北 3020) の所だけ、濃い緑
    width, height = 405, 305
    photo = np.zeros((height, width, 3), dtype=np.uint8)
    photo[:, :] = (120, 100, 90)
    east, north = 1030.0 - X0, 3020.0 - Y0
    col, row = int(east / 40.5 * width), int((30.5 - north) / 30.5 * height)
    photo[row - 15: row + 15, col - 15: col + 15] = (30, 70, 40)
    trees = et.extract(chunks_of(*tree_groups()), dem(), photo=photo)["trees"]
    tall = max(trees, key=lambda t: t[3])
    short = min(trees, key=lambda t: t[3])
    assert tall[5] == et.KIND_DECIDUOUS and short[5] == et.KIND_CONIFER


def test_without_photo_all_deciduous():
    assert {t[5] for t in et.extract(chunks_of(*tree_groups()), dem())["trees"]} == {et.KIND_DECIDUOUS}


def test_empty_cloud_gives_no_trees():
    assert et.extract(chunks_of(), dem())["trees"] == []


def make_las_zip(path, groups):
    header = laspy.LasHeader(point_format=3, version="1.2")
    header.scales = np.array([0.01, 0.01, 0.01])
    header.offsets = np.array([1000.0, 3000.0, 90.0])
    xs, ys, z = dem()
    gx, gy = np.meshgrid(xs, ys)
    parts = [(gx.ravel(), gy.ravel(), z.ravel(), 2)] + list(groups)
    las = laspy.LasData(header)
    las.x = np.concatenate([p[0] for p in parts])
    las.y = np.concatenate([p[1] for p in parts])
    las.z = np.concatenate([p[2] for p in parts])
    las.classification = np.concatenate([np.full(len(p[0]), p[3], dtype=np.uint8) for p in parts])
    buffer = io.BytesIO()
    las.write(buffer)
    with zipfile.ZipFile(path, "w") as zf:
        zf.writestr("T.las", buffer.getvalue())


def test_reads_las_from_zip_in_chunks_and_finds_trees(tmp_path, monkeypatch):
    archive = tmp_path / "t.zip"
    make_las_zip(archive, tree_groups())
    monkeypatch.setattr(et, "CHUNK", 3000)  # 小さく分けて、塊の境目で壊れないことも確かめる
    result = et.extract(et.read_las_chunks(archive), dem())
    assert len(result["trees"]) == 2


def test_rejects_zip_without_exactly_one_las(tmp_path):
    archive = tmp_path / "t.zip"
    with zipfile.ZipFile(archive, "w") as zf:
        zf.writestr("a.txt", "x")
    with pytest.raises(ValueError):
        list(et.read_las_chunks(archive))
