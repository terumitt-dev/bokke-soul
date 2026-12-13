class_name Forest
extends RefCounted
# 森: 地形の隣の <タイル>.trees.json (tools/extract_trees.py が、点群から作る) から、木を立てる。
# 木は、MultiMesh で、種類ごとに 1 つにまとめて描く (1 タイルに 2,000 本ほどでも軽い)。
#   落葉樹: 葉の落ちた冬の木 (幹と、斜めに伸びる枝)    針葉樹: 幹と、重なった円錐
# 木の位置は、地形の .json の origin (東、北、標高) からの距離で持つ。ゲームの座標 (x = 東、z = 南。北は -z) に直して、立てる

const VERSION := 1
const MAX_TREES := 20000  # 1 タイルの上限 (壊れたファイル、想定外の大きさで、メモリを使い切らない)
const KIND_DECIDUOUS := 0
const KIND_CONIFER := 1
const SINK := 0.2  # 根元を、地面の下へ沈める (m)。斜面で、浮いて見えないように
const DECIDUOUS_COLOR := Color(0.21, 0.18, 0.16)
const CONIFER_COLOR := Color(0.09, 0.15, 0.11)


# 木の一覧を読む。[[東, 北, 標高, 高さ, 半径, 種類], ...] (地形の origin からの距離)。ない、壊れている、版が違う時は、空
static func load_trees(path: String) -> Array:
	var file := path.get_basename() + ".trees.json"
	if not FileAccess.file_exists(file):
		return []
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(file)) != OK or not (json.data is Dictionary):
		push_warning("木の一覧を読めません: " + file)
		return []
	var data: Dictionary = json.data
	if not (data.get("version") is float or data.get("version") is int) or int(data.version) != VERSION or not (data.get("trees") is Array):
		push_warning("木の一覧の版や形が違います: " + file)
		return []
	var rows: Array = []
	for row: Variant in data.trees:
		if rows.size() >= MAX_TREES:
			push_warning("木が多すぎるので、%d 本までにします: %s" % [MAX_TREES, file])
			break
		if _valid_row(row):
			rows.append(row)
	return rows


static func _valid_row(row: Variant) -> bool:
	if not (row is Array) or (row as Array).size() != 6:
		return false
	for value: Variant in row:
		if not (value is float or value is int) or not is_finite(float(value)):
			return false
	var kind := int(row[5])
	return (kind == KIND_DECIDUOUS or kind == KIND_CONIFER) and float(row[3]) > 0.0 and float(row[4]) > 0.0


# 世界 (読み込んだ地形のノード) に付いた森 (WorldLoader.FOREST_META) を、立てる。付いていなければ、何もしない (空を返す)。
# materials は、種類ごとの素材 (点の表現がある時は、確かめた所ほど明るい素材。ない時は、plain_materials)
static func attach(world: Node3D, materials: Dictionary) -> Dictionary:
	if not world.has_meta(WorldLoader.FOREST_META):
		return {}
	var forest: Variant = world.get_meta(WorldLoader.FOREST_META)
	if not (forest is Dictionary):
		return {}
	return populate(world, forest.trees, forest.origin_z, materials)


# 点の表現を使わない時 (point_mode = off) の、木の素材。確かめた所に関係なく、いつも見える
static func plain_materials() -> Dictionary:
	var materials := {}
	for kind: int in [KIND_DECIDUOUS, KIND_CONIFER]:
		var material := StandardMaterial3D.new()
		material.albedo_color = DECIDUOUS_COLOR if kind == KIND_DECIDUOUS else CONIFER_COLOR
		material.roughness = 1.0
		materials[kind] = material
	return materials


# 木を、parent の子として立てる。rows は load_trees の結果、origin_z は地形の origin の標高 (地形の高さ 0 の標高)。
# 返すのは、種類ごとの MultiMeshInstance3D (種類 → ノード)。materials に、種類ごとの素材を渡す
static func populate(parent: Node3D, rows: Array, origin_z: float, materials: Dictionary) -> Dictionary:
	var groups := {KIND_DECIDUOUS: [], KIND_CONIFER: []}
	for row: Array in rows:
		groups[int(row[5])].append(row)
	var instances := {}
	for kind: int in groups:
		var list: Array = groups[kind]
		if list.is_empty():
			continue
		var multi := MultiMesh.new()
		multi.transform_format = MultiMesh.TRANSFORM_3D
		multi.mesh = deciduous_mesh() if kind == KIND_DECIDUOUS else conifer_mesh()
		multi.instance_count = list.size()
		for i in list.size():
			var row: Array = list[i]
			multi.set_instance_transform(i, tree_transform(row, origin_z, i))
		var instance := MultiMeshInstance3D.new()
		instance.name = "Trees_" + ("deciduous" if kind == KIND_DECIDUOUS else "conifer")
		instance.multimesh = multi
		instance.material_override = materials.get(kind)
		parent.add_child(instance)
		instances[kind] = instance
	return instances


# 木 1 本の位置と大きさ。row = [東, 北, 標高, 高さ, 半径, 種類]。index は、向きのばらつきに使う
static func tree_transform(row: Array, origin_z: float, index: int) -> Transform3D:
	var yaw := fposmod(float(index) * 2.399963, TAU)  # 黄金角: 隣り合う木で、向きが重ならない
	var basis := Basis(Vector3.UP, yaw).scaled(Vector3(float(row[4]), float(row[3]), float(row[4])))
	return Transform3D(basis, Vector3(float(row[0]), float(row[2]) - origin_z - SINK, -float(row[1])))


# 落葉樹 (葉の落ちた木): 高さ 1、枝の広がりが、半径 1 の大きさの形。幹と、斜めに伸びる 6 本の枝
static func deciduous_mesh() -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cylinder(tool, 0.02, 0.05, 1.0, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, 0.0)), 5)
	for i in 6:
		var yaw := float(i) * TAU / 6.0 + float(i % 2) * 0.4
		var tilt := deg_to_rad(48.0 + float(i % 3) * 8.0)
		var length := 0.5 + float(i % 3) * 0.08
		var base := Vector3(0.0, 0.28 + 0.07 * float(i), 0.0)
		var basis := Basis(Vector3.UP, yaw) * Basis(Vector3.FORWARD, tilt)  # 幹から、外へ傾ける
		var direction := basis * Vector3.UP
		_add_cylinder(tool, 0.004, 0.022, length, Transform3D(basis, base + direction * length * 0.5), 4)
	tool.generate_normals()
	return tool.commit()


# 針葉樹: 幹と、3 段の円錐。高さ 1、いちばん広い所が、半径 0.55
static func conifer_mesh() -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cylinder(tool, 0.03, 0.05, 0.25, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.125, 0.0)), 5)
	var tiers := [[0.18, 0.58, 0.55], [0.40, 0.80, 0.42], [0.62, 1.0, 0.28]]  # [下の高さ, 上の高さ, 下の半径]
	for tier: Array in tiers:
		var height: float = tier[1] - tier[0]
		_add_cylinder(tool, 0.0, tier[2], height, Transform3D(Basis.IDENTITY, Vector3(0.0, tier[0] + height * 0.5, 0.0)), 7)
	tool.generate_normals()
	return tool.commit()


static func _add_cylinder(tool: SurfaceTool, top_radius: float, bottom_radius: float, height: float, transform: Transform3D, sides: int) -> void:
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = top_radius
	cylinder.bottom_radius = bottom_radius
	cylinder.height = height
	cylinder.radial_segments = sides
	cylinder.rings = 1
	cylinder.cap_top = false
	cylinder.cap_bottom = false
	tool.append_from(cylinder, 0, transform)
