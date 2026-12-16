class_name PlacementEditor
extends Node
# 配置エディタ (開発用)。ゲームの中を歩いて、見ている所へ、敵や的を置き、game/placements/ の配置のデータに保存する。
# デバッグビルド (godot --path game で動かした時など) だけ。書き出したゲームでは、作られない (world_local の editor_enabled)。
#
# 操作 (キーボードとマウスだけ。Ctrl は、Mac で右クリックになるので使わない):
#   F2 … 編集の始め・終わり。編集中は、敵は止まり (出る条件に関係なく、全部出る)、主人公は、戦わず、歩いて見回すだけ
#   左クリック … 見ている所へ、いまの種類を置く     右クリック … 見ているものを消す
#   Tab … 種類を替える     Z / C … 向きを回す (見ているものが、あれば、それ。なければ、次に置くものの向き)
#   N … 見ているものを、夜だけにする / 戻す     [ / ] … 見ているものの、出る距離 (trigger_radius) を減らす / 増やす (0 は、いつもいる)
#   - / = … 見ているものの、湧き直しの秒数 (respawn_seconds) を、30 秒ずつ減らす / 増やす (0 は、休むか、復活した時だけ)
#   F3 … 保存 (変えたタイルの、配置のデータを書く)

const TOGGLE_KEY := KEY_F2
const SAVE_KEY := KEY_F3
const TYPE_KEY := KEY_TAB
const RAY_LENGTH := 80.0  # 見ている先を探す距離 (m)
const PICK_RADIUS := 1.5  # 見ている所から、この距離 (m、水平) の中のものを「見ているもの」とする
const MIN_SPACING := 1.0  # 置くものどうしの、最も近い間隔 (m)
const YAW_STEP := 15.0
const RADIUS_STEP := 5.0
const MAX_RADIUS := 100.0
const RESPAWN_STEP := 30.0
const MAX_RESPAWN := 600.0

var active := false
var type_index := 0
var pending_yaw := 0.0  # 次に置くものの向き (度)
var status := ""  # 最後の操作の結果 (画面に出す)
var dirty := {}  # 変えたが、保存していないタイルの world_id

var _world: Node
var _player: CharacterBody3D
var _layer: CanvasLayer
var _label: Label
var _ghost: MeshInstance3D  # 置く場所の目印 (置けない所は、赤)
var _mark: MeshInstance3D  # 見ているものの目印
var _aimed := {}  # 見ているもの: {"tile": タイル, "item": 項目}。なければ、空
var _hit: Variant = null  # 見ている先の、地面の位置 (Vector3)。なければ null


func setup(world: Node, player: CharacterBody3D) -> void:
	_world = world
	_player = player
	_layer = CanvasLayer.new()
	_layer.layer = 60
	add_child(_layer)
	_label = Label.new()
	_label.position = Vector2(16.0, 96.0)
	_label.add_theme_font_size_override("font_size", 15)
	_label.add_theme_color_override("font_color", Color(0.9, 1.0, 0.8))
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 6)
	_layer.add_child(_label)
	_ghost = _make_marker(Color(0.3, 1.0, 0.4, 0.45), 0.35, 1.8)
	_mark = _make_marker(Color(1.0, 0.9, 0.2, 0.9), 0.18, 0.18, true)
	add_child(_ghost)
	add_child(_mark)
	_show(false)


func _make_marker(color: Color, radius: float, height: float, sphere := false) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	if sphere:
		var mesh := SphereMesh.new()
		mesh.radius = radius
		mesh.height = radius * 2.0
		instance.mesh = mesh
	else:
		var mesh := CylinderMesh.new()
		mesh.top_radius = radius
		mesh.bottom_radius = radius
		mesh.height = height
		instance.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.no_depth_test = true
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return instance


func _show(visible_now: bool) -> void:
	_layer.visible = visible_now
	_ghost.visible = false
	_mark.visible = false


# ── 状態 ──

# 編集の始め・終わり
func set_active(on: bool) -> void:
	if on == active:
		return
	if on and _world.is_travel_menu_open():
		_world.notify("移動の一覧を閉じてから、編集を始めてください")  # 開いたまま編集すると、行き先を決めた時に、編集が失われる
		return
	active = on
	_player.edit_mode = on
	if on:
		_player.combat.cancel_action()  # 始めていた攻撃と、続けて攻撃する予約は、やめる (止まった敵に、当たらないように)
	_show(on)
	if on:
		_world.edit_begin()
		status = "編集を始めました"
	else:
		_world.edit_end()
		_aimed = {}
		if not dirty.is_empty():
			_world.notify("配置の変更が、保存されていません (編集を始め直して、F3 で保存)")


# 置ける種類 (名前の順)
func types() -> Array:
	var names := Placements.TYPES.keys()
	names.sort()
	return names


func selected_type() -> String:
	return types()[type_index]


func cycle_type(step: int = 1) -> void:
	var count := types().size()
	type_index = posmod(type_index + step, count)
	status = "種類: " + selected_type()


# ── 見ている先 ──

# from から direction の向きへ、地面 (当たり判定) を探す。当たった位置。なければ null。プレイヤー自身には当たらない
func raycast(from: Vector3, direction: Vector3) -> Variant:
	var query := PhysicsRayQueryParameters3D.create(from, from + direction.normalized() * RAY_LENGTH)
	query.exclude = [_player.get_rid()]
	var hit := (_world as Node3D).get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	return hit.position


# 画面の中央 (十字の所) が指す、地面の位置
func aim_point() -> Variant:
	var camera: Camera3D = _player.camera
	var from: Vector3 = camera.global_position
	return raycast(from, -camera.global_transform.basis.z)


# position の近く (PICK_RADIUS 以内) の、いちばん近い項目。{"tile": タイル, "item": 項目}。なければ、空
func pick_item(position: Vector3) -> Dictionary:
	var best := {}
	var best_distance := PICK_RADIUS
	for tile in _world._tiles:
		for item: Dictionary in tile.get("items", []):
			var at := _item_position(tile, item)
			var distance := Vector2(at.x - position.x, at.z - position.z).length()
			if distance <= best_distance:
				best_distance = distance
				best = {"tile": tile, "item": item}
	return best


func _item_position(tile: Dictionary, item: Dictionary) -> Vector3:
	var node: Variant = tile.placed.get(item.id)
	if is_instance_valid(node):
		return (node as Node3D).global_position
	return Placements.position_of(item, tile.entry.origin, tile.offset)


# ── 編集 ──

# position に、いまの種類を置く。成功したら項目を返す (失敗は、空で、status に理由)
func place_at(position: Vector3) -> Dictionary:
	var tile: Dictionary = _world.tile_at(position)
	if tile.is_empty() or tile.entry.is_empty() or not tile.has("items"):
		status = "ここには、置けません (配置を保存できない世界です)"
		return {}
	if _crowded(position):
		status = "ほかのものに、近すぎます"
		return {}
	var type := selected_type()
	if Placements.TYPES[type].get("hostile", false) and _world.shelters(position):
		status = "篝火の守りの中には、敵を置けません"
		return {}
	var entry: Dictionary = tile.entry
	var survey := Placements.survey_of(Vector2(position.x - tile.offset.x, position.z - tile.offset.z), entry.origin)
	var item := {
		"id": Placements.next_id(type, tile.items), "type": type, "east": survey.x, "north": survey.y,
		"trigger_radius": 0.0, "night_only": false, "yaw_deg": pending_yaw,
	}
	tile.items.append(item)
	if not _world.edit_refresh(tile, item):
		tile.items.erase(item)
		status = "地面のない所には、置けません"
		return {}
	dirty[entry.world_id] = true
	status = "置きました: " + item.id
	return item


# position が、ほかの項目の、保存する座標に近すぎるか (MIN_SPACING)。見えている位置ではなく、保存する座標で調べる
# (敵が、追って動いたあとでも、初期位置に重ねて置けないように。再読み込みや、休んだあとに、重なって出てしまう)
func _crowded(position: Vector3) -> bool:
	for tile in _world._tiles:
		for item: Dictionary in tile.get("items", []):
			var at := Placements.position_of(item, tile.entry.origin, tile.offset)
			if Vector2(at.x - position.x, at.z - position.z).length() <= MIN_SPACING:
				return true
	return false


func delete_item(found: Dictionary) -> void:
	if found.is_empty():
		status = "見ているものが、ありません"
		return
	var tile: Dictionary = found.tile
	var item: Dictionary = found.item
	_world.edit_remove(tile, item.id)
	tile.items.erase(item)
	dirty[tile.entry.world_id] = true
	_aimed = {}
	status = "消しました: " + item.id


# 向きを回す。見ているものがあれば、それ。なければ、次に置くものの向き
func rotate_by(found: Dictionary, degrees: float) -> void:
	if found.is_empty():
		pending_yaw = fposmod(pending_yaw + degrees, 360.0)
		status = "次に置くものの向き: %d°" % int(pending_yaw)
		return
	var item: Dictionary = found.item
	item["yaw_deg"] = fposmod(item.get("yaw_deg", 0.0) + degrees, 360.0)
	_world.edit_refresh(found.tile, item)
	dirty[found.tile.entry.world_id] = true
	status = "%s の向き: %d°" % [item.id, int(item.yaw_deg)]


func toggle_night(found: Dictionary) -> void:
	if found.is_empty():
		status = "見ているものが、ありません"
		return
	var item: Dictionary = found.item
	item["night_only"] = not item.get("night_only", false)
	dirty[found.tile.entry.world_id] = true
	status = "%s: %s" % [item.id, "夜だけ" if item.night_only else "いつも"]


func change_radius(found: Dictionary, delta: float) -> void:
	if found.is_empty():
		status = "見ているものが、ありません"
		return
	var item: Dictionary = found.item
	item["trigger_radius"] = clampf(item.get("trigger_radius", 0.0) + delta, 0.0, MAX_RADIUS)
	dirty[found.tile.entry.world_id] = true
	status = "%s の出る距離: %s" % [item.id, "いつも" if item.trigger_radius <= 0.0 else "%d m" % int(item.trigger_radius)]


# 湧き直しの秒数を変える (0 以上。0 は、休むか、復活した時だけ)
func change_respawn(found: Dictionary, delta: float) -> void:
	if found.is_empty():
		status = "見ているものが、ありません"
		return
	var item: Dictionary = found.item
	item["respawn_seconds"] = clampf(item.get("respawn_seconds", 0.0) + delta, 0.0, MAX_RESPAWN)
	dirty[found.tile.entry.world_id] = true
	status = "%s の湧き直し: %s" % [item.id, "休むか、復活した時だけ" if item.respawn_seconds <= 0.0 else "%d 秒後" % int(item.respawn_seconds)]


# 変えたが、保存していない配置があるか
func has_unsaved() -> bool:
	return not dirty.is_empty()


# 変えたタイルの、配置のデータを書く。全部書けたら OK
func save() -> Error:
	var result := OK
	for tile in _world._tiles:
		if not tile.has("items") or tile.entry.is_empty() or not dirty.has(tile.entry.world_id):
			continue
		var error := Placements.save(tile.entry.world_id, tile.items, _world.placements_directory)
		if error != OK:
			status = "保存できませんでした (%s): %s" % [tile.entry.get("name", tile.entry.world_id), error_string(error)]
			result = error
			continue
		dirty.erase(tile.entry.world_id)
	if result == OK:
		status = "保存しました"
	return result


# ── 入力と表示 ──

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == TOGGLE_KEY:
		set_active(not active)
		get_viewport().set_input_as_handled()
		return
	if not active:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var handled := true
		match event.keycode:
			TYPE_KEY:
				cycle_type(-1 if event.shift_pressed else 1)
			KEY_Z:
				rotate_by(_aimed, -YAW_STEP)
			KEY_C:
				rotate_by(_aimed, YAW_STEP)
			KEY_N:
				toggle_night(_aimed)
			KEY_BRACKETLEFT:
				change_radius(_aimed, -RADIUS_STEP)
			KEY_BRACKETRIGHT:
				change_radius(_aimed, RADIUS_STEP)
			KEY_MINUS:
				change_respawn(_aimed, -RESPAWN_STEP)
			KEY_EQUAL:
				change_respawn(_aimed, RESPAWN_STEP)
			SAVE_KEY:
				save()
			_:
				handled = false
		if handled:
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and _player.mouse_captured:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if _hit != null:
				place_at(_hit)
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			delete_item(_aimed)
			get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if not active:
		return
	_hit = aim_point()
	_aimed = pick_item(_hit) if _hit != null else {}
	_ghost.visible = _hit != null and _aimed.is_empty()
	if _ghost.visible:
		_ghost.global_position = (_hit as Vector3) + Vector3(0.0, 0.9, 0.0)
	_mark.visible = not _aimed.is_empty()
	if _mark.visible:
		_mark.global_position = _item_position(_aimed.tile, _aimed.item) + Vector3(0.0, 2.3, 0.0)
	_label.text = _describe()


func _describe() -> String:
	var lines: Array[String] = ["[配置エディタ]  F2: 終わる    F3: 保存"]
	lines.append("置く種類: %s (Tab)    次の向き: %d° (Z/C)" % [selected_type(), int(pending_yaw)])
	lines.append("左クリック: 置く    右クリック: 消す    N: 夜だけ    [ ]: 出る距離    - =: 湧き直し")
	if _aimed.is_empty():
		lines.append("見ているもの: なし")
	else:
		var item: Dictionary = _aimed.item
		lines.append("見ているもの: %s  向き %d°  %s  出る距離 %s  湧き直し %s" % [
			item.id, int(item.get("yaw_deg", 0.0)), "夜だけ" if item.get("night_only", false) else "いつも",
			"いつも" if item.get("trigger_radius", 0.0) <= 0.0 else "%d m" % int(item.trigger_radius),
			"休む時だけ" if item.get("respawn_seconds", 0.0) <= 0.0 else "%d 秒" % int(item.respawn_seconds)])
	if not dirty.is_empty():
		lines.append("未保存の変更があります (F3 で保存)")
	if status != "":
		lines.append(status)
	return "\n".join(lines)
