class_name Placements
extends RefCounted
# 世界に置くもの (敵、的など) の、配置のデータ。game/placements/<世界の名前 (world_id)>.json に、1 つの世界ごとに持つ。
#   {"version": 1, "world_id": "...", "items": [{"id": "skeleton-1", "type": "skeleton", "east": 42525.7, "north": -129068.3}, ...]}
# 場所は、測量座標 (東、北) で持つ。高さは、地面から、ゲームの中で求める (世界を作り直して、原点や格子が変わっても、同じ場所を指す)。
# 種類 (type) は TYPES に登録したものだけ。種類を足す時は、ここに足す
# 向き (省略できる。省略は 0):
#   "yaw_deg": 90.0         … 置いた時に、向いている方角 (度)。北が 0、東が 90、南が 180、西が 270 (真上から見て、時計回り)
# 出る条件 (どれも省略できる。省略すると、いつもいる):
#   "trigger_radius": 12.0  … プレイヤーが、置く場所からこの距離 (m、水平) の中に来たら現れる。離れると (+ DESPAWN_MARGIN)、戦っていない時に消える
#   "night_only": true      … 夜 (太陽が地平線の下、18 時〜6 時) だけ現れる。朝になると、戦っていない時に消える
# 湧き直し (省略できる。省略は 0 = 休むか、復活した時だけ):
#   "respawn_seconds": 120  … 倒したあと、この秒数が経つと、休まなくても、巣に、また現れる (プレイヤーが、巣から NEST_SAFE_DISTANCE の外にいる時)
# 敵 (hostile) は、篝火の守り (Bonfire.SAFE_RADIUS) の中には置かない (置く場所が守りの中なら、警告を出して、飛ばす)

const VERSION := 1
const DEFAULT_DIRECTORY := "res://placements"
# id に使える文字 (ノードの名前になる。同じ世界の中で、重ならない)
static var ID_PATTERN := RegEx.create_from_string("^[A-Za-z0-9_-]{1,48}\\z")

# テスト用: true の間は、保存が、途中までしか書けない (容量不足などの再現)
static var fail_writes := false

const NEST_SAFE_DISTANCE := 30.0  # 巣の湧き直しは、プレイヤーが、巣からこれより離れている時だけ (目の前に、突然現れない)
const MAX_RESPAWN_SECONDS := 3600.0
const DESPAWN_MARGIN := 10.0  # trigger_radius より、これだけ遠くへ離れたら、消える (出る・消えるを、境目で繰り返さない)

# 種類 → {"create": ノードを作る関数, "lift": 地面からの持ち上げ (m), "respawn": 倒したあと、休むと現れ直すか (省略は、いいえ),
#        "hostile": 敵か (篝火の守りの中には置かない。省略は、いいえ)}
static var TYPES := {
	"skeleton": {"create": func() -> Node3D: return Enemy.new(), "lift": 0.05, "respawn": true, "hostile": true},  # 倒しても、休むと、また現れる
	"skeleton_mage": {"create": func() -> Node3D: return SkeletonMage.new(), "lift": 0.05, "respawn": true, "hostile": true},  # 魔法使い。離れた所から、魔法を放つ
	"skeleton_null": {"create": func() -> Node3D: return _null_skeleton(), "lift": 0.05, "respawn": true, "hostile": true},  # 未観測 (NULL) の骸骨剣士。体の一部が、欠損・点群化する
	"dummy": {"create": func() -> Node3D: return TrainingDummy.new(), "lift": 0.0},
}


# 未観測 (NULL) の骸骨剣士。ふつうの剣士と同じ強さで、見た目だけ、体の一部が欠損・点群化する
const NULL_SKELETON_AMOUNT := 0.85


static func _null_skeleton() -> Enemy:
	var enemy := Enemy.new()
	enemy.null_amount = NULL_SKELETON_AMOUNT
	return enemy


# 世界の配置を読む。使えない項目 (種類が不明、id が不正・重複、場所が数でない) は、警告を出して、飛ばす。
# ファイルがない、壊れている、新しいバージョンの時は、空 (世界は、何も置かずに動く)
static func load_for(world_id: String, directory: String = DEFAULT_DIRECTORY) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var path := "%s/%s.json" % [directory, world_id]
	if world_id.is_empty() or not FileAccess.file_exists(path):
		return items
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not (json.data is Dictionary):
		push_warning("配置のファイルを読めません。何も置きません: " + path)
		return items
	var data: Dictionary = json.data
	if not (data.get("version") is float or data.get("version") is int) or int(data.version) != VERSION:
		push_warning("配置のファイルの版が違います。何も置きません: " + path)
		return items
	if data.get("world_id") != world_id or not (data.get("items") is Array):
		push_warning("配置のファイルの中身が、この世界のものではありません。何も置きません: " + path)
		return items
	var seen := {}
	for raw: Variant in data.items:
		var item := _validated(raw, seen)
		if item.is_empty():
			push_warning("使えない配置を飛ばしました (%s): %s" % [path, str(raw)])
			continue
		seen[item.id] = true
		items.append(item)
	return items


static func _validated(raw: Variant, seen: Dictionary) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var id: Variant = raw.get("id")
	var type: Variant = raw.get("type")
	var east: Variant = raw.get("east")
	var north: Variant = raw.get("north")
	if not (id is String) or ID_PATTERN.search(id) == null or seen.has(id):
		return {}
	if not (type is String) or not TYPES.has(type):
		return {}
	for value: Variant in [east, north]:
		if not (value is float or value is int) or is_nan(float(value)) or is_inf(float(value)):
			return {}
	var radius: Variant = raw.get("trigger_radius", 0.0)  # 0 は、いつもいる
	if not (radius is float or radius is int) or not is_finite(float(radius)) or float(radius) < 0.0:
		return {}
	var night_only: Variant = raw.get("night_only", false)
	if not (night_only is bool):
		return {}
	var yaw: Variant = raw.get("yaw_deg", 0.0)
	if not (yaw is float or yaw is int) or not is_finite(float(yaw)):
		return {}
	var respawn: Variant = raw.get("respawn_seconds", 0.0)  # 0 は、休むか、復活した時だけ
	if not (respawn is float or respawn is int) or not is_finite(float(respawn)) or float(respawn) < 0.0 or float(respawn) > MAX_RESPAWN_SECONDS:
		return {}
	return {
		"id": id, "type": type, "east": float(east), "north": float(north), "trigger_radius": float(radius), "night_only": night_only,
		"yaw_deg": fposmod(float(yaw), 360.0), "respawn_seconds": float(respawn),
	}


# 倒した巣が、湧き直してよいか。倒してから respawn_seconds が経ち (defeated_msec は、倒した時刻 (ミリ秒))、プレイヤーが、巣から遠い時
static func nest_ready(item: Dictionary, defeated_msec: int, now_msec: int, at: Vector3, player_position: Vector3) -> bool:
	var seconds: float = item.get("respawn_seconds", 0.0)
	if seconds <= 0.0:
		return false
	return float(now_msec - defeated_msec) / 1000.0 >= seconds and _flat_distance(at, player_position) >= NEST_SAFE_DISTANCE


# 置く場所 (世界の中の、水平の位置。高さは 0)。origin はタイルの測量座標での原点、offset はタイルの位置
static func position_of(item: Dictionary, origin: Vector3, offset: Vector3) -> Vector3:
	var local := local_xz(item, origin)
	return Vector3(local.x + offset.x, 0.0, local.y + offset.z)


# いま、現れてよいか。trigger_radius があれば、プレイヤーがその中にいる時。night_only なら、夜の時。at は置く場所 (position_of)
static func wants(item: Dictionary, at: Vector3, player_position: Vector3, night: bool) -> bool:
	if item.get("night_only", false) and not night:
		return false
	var radius: float = item.get("trigger_radius", 0.0)
	return radius <= 0.0 or _flat_distance(at, player_position) <= radius


# 消えてよいか (現れる条件から、はっきり外れた)。近さは、DESPAWN_MARGIN だけ余裕を持たせる (境目で、出たり消えたりしない)
static func should_leave(item: Dictionary, at: Vector3, player_position: Vector3, night: bool) -> bool:
	if item.get("night_only", false) and not night:
		return true
	var radius: float = item.get("trigger_radius", 0.0)
	return radius > 0.0 and _flat_distance(at, player_position) > radius + DESPAWN_MARGIN


static func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# 測量座標 (東、北) → そのタイルの座標 (x = 東、z = 南。北は -z)。origin はタイルの測量座標での原点 (東、北、標高)
static func local_xz(item: Dictionary, origin: Vector3) -> Vector2:
	return Vector2(item.east - origin.x, -(item.north - origin.y))


# 配置を、世界に置く。置いたノードを、id → ノード の辞書で返す。地面のない場所 (メッシュの外、穴) の項目は、警告を出して、飛ばす。
# meshes は、タイルのメッシュ。offset は、タイルの位置 (世界の中)。置くノードは、parent の子にする (parent は、木に入っていること)
static func place(items: Array[Dictionary], origin: Vector3, offset: Vector3, meshes: Array, parent: Node) -> Dictionary:
	var placed := {}
	for item in items:
		var node := spawn(item, origin, offset, meshes, parent)
		if node != null:
			placed[item.id] = node
	return placed


# 1 つの項目を置く。置けなければ null
static func spawn(item: Dictionary, origin: Vector3, offset: Vector3, meshes: Array, parent: Node) -> Node3D:
	var at := position_of(item, origin, offset)
	var x := at.x
	var z := at.z
	var heights := WorldLoader.surface_heights(meshes, x, z)
	if heights.is_empty():
		push_warning("地面のない場所の配置を飛ばしました: " + item.id)
		return null
	heights.sort()
	var spec: Dictionary = TYPES[item.type]
	var node: Node3D = spec.create.call()
	node.name = item.id
	parent.add_child(node)
	node.global_position = Vector3(x, heights[heights.size() - 1] + float(spec.lift), z)  # 地面が重なる所は、いちばん上
	# add_child の時点 (_ready) では、まだ原点にいる。戻る場所 (敵の spawn_position) は、置いた場所にし直す
	if "spawn_position" in node:
		node.set("spawn_position", node.global_position)
	node.set_meta("placement_id", item.id)
	apply_yaw(node, item.get("yaw_deg", 0.0))
	return node


# 置いたノードを、方角 (度。北が 0、東が 90、真上から見て時計回り) へ向ける。敵は、体 (Model) だけを回す (本体は、動く向きと関係ない)
static func apply_yaw(node: Node3D, yaw_deg: float) -> void:
	var angle := -deg_to_rad(yaw_deg)  # Godot の回転は、真上から見て反時計回りが正。北 (-z) を 0 とする
	var model := node.get_node_or_null("Model")
	if model is Node3D:
		(model as Node3D).rotation.y = angle
	else:
		node.rotation.y = angle


# そのタイルの座標 (x = 東、z = 南) → 測量座標 (東、北)。local_xz の逆
static func survey_of(local: Vector2, origin: Vector3) -> Vector2:
	return Vector2(local.x + origin.x, origin.y - local.y)


# 配置の項目を、ファイルに書く (空の値は書かない)。一時ファイルに書いてから置き換えるので、途中で止まっても、前のファイルは壊れない。
# 書けたら OK。directory は、res://placements など (開発用。書き出したゲームの中では、書けない)
static func save(world_id: String, items: Array[Dictionary], directory: String = DEFAULT_DIRECTORY) -> Error:
	if WorldLoader.WORLD_ID_PATTERN.search(world_id) == null:
		return ERR_INVALID_PARAMETER  # ファイル名になるので、使える文字だけ (/ や .. の入ったパスにしない)
	var list: Array = []
	for item in items:
		var entry := {"id": item.id, "type": item.type, "east": snappedf(item.east, 0.01), "north": snappedf(item.north, 0.01)}
		if not is_zero_approx(item.get("yaw_deg", 0.0)):
			entry["yaw_deg"] = snappedf(item.yaw_deg, 0.1)
		if item.get("trigger_radius", 0.0) > 0.0:
			entry["trigger_radius"] = item.trigger_radius
		if item.get("night_only", false):
			entry["night_only"] = true
		if item.get("respawn_seconds", 0.0) > 0.0:
			entry["respawn_seconds"] = item.respawn_seconds
		list.append(entry)
	var text := JSON.stringify({"version": VERSION, "world_id": world_id, "items": list}, "  ", false) + "\n"
	DirAccess.make_dir_recursive_absolute(directory)
	var path := "%s/%s.json" % [directory, world_id]
	var temporary := path + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	var written := false
	if fail_writes:
		file.store_string(text.substr(0, text.length() / 2))  # 途中までしか書けなかった、を再現する
	else:
		written = file.store_string(text)
	file.flush()
	var error := file.get_error()
	file.close()
	if not written or error != OK:
		DirAccess.remove_absolute(temporary)  # 書き切れていない一時ファイルは、捨てる。前のファイルは、そのまま残す
		return error if error != OK else ERR_FILE_CANT_WRITE
	var renamed := DirAccess.rename_absolute(temporary, path)
	if renamed != OK:
		DirAccess.remove_absolute(temporary)
	return renamed


# まだ使われていない id ("<種類>-<番号>")
static func next_id(type: String, items: Array[Dictionary]) -> String:
	var used := {}
	for item in items:
		used[item.id] = true
	var number := 1
	while used.has("%s-%d" % [type, number]):
		number += 1
	return "%s-%d" % [type, number]
