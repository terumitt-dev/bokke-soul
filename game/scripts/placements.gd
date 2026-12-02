class_name Placements
extends RefCounted
# 世界に置くもの (敵、的など) の、配置のデータ。game/placements/<世界の名前 (world_id)>.json に、1 つの世界ごとに持つ。
#   {"version": 1, "world_id": "...", "items": [{"id": "skeleton-1", "type": "skeleton", "east": 42525.7, "north": -129068.3}, ...]}
# 場所は、測量座標 (東、北) で持つ。高さは、地面から、ゲームの中で求める (世界を作り直して、原点や格子が変わっても、同じ場所を指す)。
# 種類 (type) は TYPES に登録したものだけ。種類を足す時は、ここに足す
# 出る条件 (どれも省略できる。省略すると、いつもいる):
#   "trigger_radius": 12.0  … プレイヤーが、置く場所からこの距離 (m、水平) の中に来たら現れる。離れると (+ DESPAWN_MARGIN)、戦っていない時に消える
#   "night_only": true      … 夜 (太陽が地平線の下、18 時〜6 時) だけ現れる。朝になると、戦っていない時に消える
# 敵 (hostile) は、篝火の守り (Bonfire.SAFE_RADIUS) の中には置かない (置く場所が守りの中なら、警告を出して、飛ばす)

const VERSION := 1
const DEFAULT_DIRECTORY := "res://placements"
# id に使える文字 (ノードの名前になる。同じ世界の中で、重ならない)
static var ID_PATTERN := RegEx.create_from_string("^[A-Za-z0-9_-]{1,48}\\z")

const DESPAWN_MARGIN := 10.0  # trigger_radius より、これだけ遠くへ離れたら、消える (出る・消えるを、境目で繰り返さない)

# 種類 → {"create": ノードを作る関数, "lift": 地面からの持ち上げ (m), "respawn": 倒したあと、休むと現れ直すか (省略は、いいえ),
#        "hostile": 敵か (篝火の守りの中には置かない。省略は、いいえ)}
static var TYPES := {
	"skeleton": {"create": func() -> Node3D: return Enemy.new(), "lift": 0.05, "respawn": true, "hostile": true},  # 倒しても、休むと、また現れる
	"skeleton_mage": {"create": func() -> Node3D: return SkeletonMage.new(), "lift": 0.05, "respawn": true, "hostile": true},  # 魔法使い。離れた所から、魔法を放つ
	"dummy": {"create": func() -> Node3D: return TrainingDummy.new(), "lift": 0.0},
}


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
	return {"id": id, "type": type, "east": float(east), "north": float(north), "trigger_radius": float(radius), "night_only": night_only}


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
	return node
