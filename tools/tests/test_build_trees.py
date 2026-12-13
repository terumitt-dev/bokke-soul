import json

import numpy as np
import pytest

import build_trees as bt
from test_extract_trees import X0, Y0, dem, make_las_zip, tree_groups


def write_dem(path):
    xs, ys, z = dem()
    rows = [f"{x:.2f} {y:.2f} {z[j, i]:.3f}" for j, y in enumerate(ys) for i, x in enumerate(xs)]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(rows) + "\n")


def setup(tmp_path, world_id="08OF3006-abcd1234"):
    processed, cache, raw = tmp_path / "processed", tmp_path / "cache", tmp_path / "raw"
    processed.mkdir(parents=True)
    cache.mkdir(parents=True)
    (processed / "a.json").write_text(json.dumps({"origin": [X0, Y0, 100.0], "size": [40.0, 4.0, 30.0], "world_id": world_id}))
    write_dem(raw / "2019-LP-Grid-08OF3006" / "08OF3006_DEM.txt")
    make_las_zip(cache / "08OF3006.zip", tree_groups())
    return processed, cache, raw


def test_tile_code():
    assert bt.tile_code("08OF3006-3ca2682b") == "08OF3006"
    assert bt.tile_code("amagi-08OF3006") is None
    assert bt.tile_code("") is None


def test_build_writes_trees_next_to_sidecar(tmp_path):
    processed, cache, raw = setup(tmp_path)
    written = bt.build(processed, cache=cache, raw=raw)
    assert [p.name for p in written] == ["a.trees.json"]
    data = json.loads((processed / "a.trees.json").read_text())
    assert data["version"] == 1 and data["origin"] == [X0, Y0] and len(data["trees"]) == 2
    tall = max(data["trees"], key=lambda t: t[3])
    assert abs(tall[0] - (1020.0 - X0)) < 1.0 and abs(tall[1] - (3010.0 - Y0)) < 1.0  # 原点 (.json の origin) からの距離


def test_build_keeps_existing_unless_forced_and_skips_trees_files(tmp_path, capsys):
    processed, cache, raw = setup(tmp_path)
    bt.build(processed, cache=cache, raw=raw)
    capsys.readouterr()
    assert bt.build(processed, cache=cache, raw=raw) == []  # 2 回目は、作り直さない
    assert "a.trees.json" not in capsys.readouterr().out.replace("そのまま: a.trees.json", "")  # a.trees.json 自身を、地形として読まない (飛ばす知らせも出ない)
    assert [p.name for p in bt.build(processed, force=True, cache=cache, raw=raw)] == ["a.trees.json"]
    assert sorted(p.name for p in processed.iterdir()) == ["a.json", "a.trees.json"]  # 一時ファイルは、残らない


def test_build_skips_sidecars_without_tile_or_dem(tmp_path):
    processed, cache, raw = setup(tmp_path, world_id="amagi-x")
    assert bt.build(processed, cache=cache, raw=raw) == []
    processed2, cache2, _ = setup(tmp_path / "second")
    assert bt.build(processed2, cache=cache2, raw=tmp_path / "missing") == []  # 標高グリッドがない


def test_ground_zip_rejects_bad_tile_and_uses_cache(tmp_path):
    with pytest.raises(ValueError):
        bt.ground_zip("../../etc", cache=tmp_path)
    (tmp_path / "08OF3006.zip").write_bytes(b"x")
    assert bt.ground_zip("08OF3006", cache=tmp_path) == tmp_path / "08OF3006.zip"  # あれば、取りに行かない


def test_broken_photo_does_not_stop_the_tile(tmp_path, capsys):
    processed, cache, raw = setup(tmp_path)
    (processed / "a.jpg").write_bytes(b"not an image")  # 壊れた写真
    written = bt.build(processed, cache=cache, raw=raw)
    assert [p.name for p in written] == ["a.trees.json"]
    data = json.loads((processed / "a.trees.json").read_text())
    assert len(data["trees"]) == 2 and {t[5] for t in data["trees"]} == {0}  # 写真なし = すべて落葉樹
    assert "写真を読めない" in capsys.readouterr().out
    assert bt.read_photo(tmp_path / "missing.jpg") is None
