import io
import json
import zipfile

import numpy as np
import pytest
from PIL import Image

import fetch_ortho as fo

# 写真: 左上の画素の中心が (東 1000.1、北 2999.9)。0.2 m/ピクセル。列は東へ、行は南へ進む
WORLD = (0.2, 0.0, 0.0, -0.2, 1000.1, 2999.9)


def synthetic(width=100, height=80):
    """画素の色から、場所が分かる写真 (赤 = 列、緑 = 行、青 = 0)。"""
    rows, cols = np.mgrid[0:height, 0:width]
    return np.stack([cols * 2, rows * 3, np.zeros_like(cols)], axis=-1).astype(np.uint8)


def make_zip(pixels, world=WORLD, tif_name="T.tif", tfw_name="T.tfw") -> bytes:
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as zf:
        tif = io.BytesIO()
        Image.fromarray(pixels).save(tif, "TIFF")
        zf.writestr(tif_name, tif.getvalue())
        zf.writestr(tfw_name, "\r\n".join(f"{v:.6f}" for v in world) + "\r\n")
    return buffer.getvalue()


def test_tile_code_from_world_id():
    assert fo.tile_code("08OF3006-3ca2682b") == "08OF3006"
    assert fo.tile_code("08OF3006") == "08OF3006"
    assert fo.tile_code("amagi-08OF3006") is None
    assert fo.tile_code("") is None


def test_ortho_url():
    assert fo.ortho_url("08OF3006").endswith("/2019/LP/Ortho/08/OF/30/08OF3006.zip")
    with pytest.raises(ValueError):
        fo.ortho_url("../../etc")


def test_read_ortho_returns_pixels_and_world():
    pixels, world = fo.read_ortho(make_zip(synthetic()))
    assert pixels.shape == (80, 100, 3) and world == WORLD
    assert np.array_equal(pixels, synthetic())


@pytest.mark.parametrize("broken", ["no_tfw", "two_tif", "bad_world"])
def test_read_ortho_rejects_unusable_archives(broken):
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as zf:
        tif = io.BytesIO()
        Image.fromarray(synthetic()).save(tif, "TIFF")
        zf.writestr("a.tif", tif.getvalue())
        if broken == "two_tif":
            zf.writestr("b.tif", tif.getvalue())
        if broken != "no_tfw":
            zf.writestr("a.tfw", "1 2 3" if broken == "bad_world" else "0.2\n0\n0\n-0.2\n1000.1\n2999.9\n")
    with pytest.raises(ValueError):
        fo.read_ortho(buffer.getvalue())


def test_render_places_each_pixel_at_the_right_coordinate():
    pixels = synthetic()
    # 写真の範囲: 東 1000.0〜1020.0、北 2983.9〜3000.0。左下の角を origin にして、写真の左上の 10 x 5 m を切り出す
    image = fo.render((1000.0, 2995.0), (10.0, 5.0), pixels, WORLD)
    assert image.size == (50, 25)
    out = np.asarray(image).astype(int)
    # 出力の左上の画素の中心は、(東 1000.1、北 2999.9) = 写真の (行 0、列 0)
    assert tuple(out[0, 0]) == tuple(pixels[0, 0].astype(int))
    # 出力の (行 10、列 20) の中心は、(東 1004.1、北 2997.9) = 写真の (行 10、列 20)
    assert tuple(out[10, 20]) == tuple(pixels[10, 20].astype(int))
    # 上が北: 行が増えると、緑 (行) が増える。列が増えると、赤 (列) が増える
    assert out[20, 5, 1] > out[5, 5, 1] and out[5, 40, 0] > out[5, 5, 0]


def test_render_interpolates_between_pixels_when_resampling():
    rows, cols = np.mgrid[0:40, 0:30]
    pixels = np.stack([cols * 8, rows * 4, np.zeros_like(cols)], axis=-1).astype(np.uint8)  # 傾きが急で、補間の有無が、はっきり出る
    # 0.5 m/ピクセルで切り出す (写真は 0.2 m): 出力の画素の中心は、写真の画素の間に来る
    image = fo.render((1000.0, 2997.0), (5.0, 3.0), pixels, WORLD, meters_per_pixel=0.5)
    assert image.size == (10, 6)
    out = np.asarray(image).astype(int)
    # 出力の (行 0、列 1) の中心は、(東 1000.75、北 2999.75) → 写真の (行 0.75、列 3.25)。補間すると、赤は 3.25 * 8 = 26、緑は 0.75 * 4 = 3
    assert abs(out[0, 1, 0] - 26) <= 1 and abs(out[0, 1, 1] - 3) <= 1


def test_render_fills_outside_with_edge_colors():
    pixels = synthetic()
    image = fo.render((999.0, 2999.0), (1.0, 2.0), pixels, WORLD)  # 西と北へ、写真の外にはみ出す
    out = np.asarray(image).astype(int)
    assert tuple(out[0, 0]) == tuple(pixels[0, 0].astype(int))  # 北西の外は、いちばん端の色


@pytest.mark.parametrize("world", [(0.2, 0.1, 0.0, -0.2, 0.0, 0.0), (-0.2, 0.0, 0.0, -0.2, 0.0, 0.0), (0.2, 0.0, 0.0, 0.2, 0.0, 0.0)])
def test_render_rejects_rotated_or_flipped_photos(world):
    with pytest.raises(ValueError):
        fo.render((0.0, 0.0), (1.0, 1.0), synthetic(), world)


def test_render_rejects_huge_range():
    with pytest.raises(ValueError):
        fo.render((0.0, 0.0), (5000.0, 100.0), synthetic(), WORLD)


def test_sidecar_extent_reads_tile_and_glb_axis_order():
    sidecar = {"origin": [1.0, 2.0, 3.0], "size": [400.0, 65.0, 300.0], "world_id": "08OF3006-3ca2682b"}
    assert fo.sidecar_extent(sidecar) == ("08OF3006", (1.0, 2.0), (400.0, 300.0))


@pytest.mark.parametrize("sidecar", [{}, {"origin": [1, 2, 3], "size": [4, 5, 6]}, {"origin": [1, 2, 3], "size": [4, 5, 6], "world_id": "amagi-x"}])
def test_sidecar_extent_rejects_incomplete(sidecar):
    with pytest.raises(ValueError):
        fo.sidecar_extent(sidecar)


def test_build_writes_jpg_and_keeps_existing_unless_forced(tmp_path):
    (tmp_path / "a.json").write_text(json.dumps({"origin": [1000.0, 2995.0, 0], "size": [10.0, 1.0, 5.0], "world_id": "08OF3006-abcd1234"}))
    (tmp_path / "b.json").write_text(json.dumps({"origin": [1000.0, 2995.0, 0], "size": [10.0, 1.0, 5.0], "world_id": "amagi-x"}))
    fetched = []

    def fake(tile):
        fetched.append(tile)
        return make_zip(synthetic())

    assert [p.name for p in fo.build(tmp_path, fake)] == ["a.jpg"]
    assert fetched == ["08OF3006"] and Image.open(tmp_path / "a.jpg").size == (50, 25)
    assert not (tmp_path / "b.jpg").exists()
    assert fo.build(tmp_path, fake) == []  # 2 回目は、作り直さない
    assert [p.name for p in fo.build(tmp_path, fake, force=True)] == ["a.jpg"]


def test_download_caches_valid_zip_and_rejects_broken(tmp_path, monkeypatch):
    class Response:
        def __init__(self, data):
            self.data = data

        def read(self):
            return self.data

        def __enter__(self):
            return self

        def __exit__(self, *exc):
            return False

    calls = []
    monkeypatch.setattr(fo.urllib.request, "urlopen", lambda request, timeout: calls.append(request) or Response(make_zip(synthetic())))
    fo.download("08OF3006", cache=tmp_path)
    fo.download("08OF3006", cache=tmp_path)
    assert len(calls) == 1 and (tmp_path / "08OF3006.zip").exists() and not list(tmp_path.glob("*.part"))

    monkeypatch.setattr(fo.urllib.request, "urlopen", lambda request, timeout: Response(b"not a zip"))
    with pytest.raises(Exception):
        fo.download("08OF3007", cache=tmp_path)
    assert not (tmp_path / "08OF3007.zip").exists()
