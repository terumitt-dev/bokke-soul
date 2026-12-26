class_name CharacterRetarget
extends RefCounted
# ある人型 (元) のアニメーションを、別の人型の骨格 (先) へ、付け替える (30 fps で焼き込む)。
# 手元の別モデル (リポジトリに入れない GLB) を、主人公として使うための道具。元は、いまの KayKit。
#
# 方式: 骨ごとに、元の「レストからの回転の差分 (モデル空間)」を、先の「骨の向きを元に揃えたレスト」へ掛ける。
#   先のレストが A ポーズ (腕が斜め下)、元が T ポーズ (腕が真横) でも、先の骨の向きを、元に揃えてから差分を掛けるので、腕が体にめり込まない。
#   元と先で、骨の名前や軸の向きが違っても、モデル空間の回転で比べるので、そのまま移せる。
#   先の、対応しない骨 (肩、首、布など) は、レストのまま。
# 腰の移動: 縦 (y) は、脚の長さの比で拡大する (体に対して、同じ高さだけ動く)。
#   水平 (x, z) は、元がゲームで見える大きさ (horizontal_scale) の絶対の距離にする (回避などの移動は、ゲームのコードが行うので、動きのデータで進みすぎないように)。
# 剣を握る手 (grip): 先の剣は、腕に沿って向き、元の剣は、握りから前へ向く、など、刃の向きが違うと、同じ手の回転を移しても、刃の向きがずれる。
#   先の手の基準の向きを、刃の向きが元と同じになるように回す (grip_basis)。
#
# 元の動きは、Animation のトラックから、直接読む (FK で姿勢を作る)。ノードが場面の木に入っていなくても、動く。

const FPS := 30.0

# 放浪者 (手元の GLB。pilgrim_game_v2.glb) の対応。"bones": 先の骨 → 元 (KayKit) の骨
const WANDERER := {
	"name": "wanderer",
	"bones": {
		"pelvis": "hips", "chest": "chest", "head": "head",
		"upper_arm.L": "upperarm.l", "forearm.L": "lowerarm.l", "hand.L": "hand.l",
		"upper_arm.R": "upperarm.r", "forearm.R": "lowerarm.r", "hand.R": "hand.r",
		"thigh.L": "upperleg.l", "shin.L": "lowerleg.l", "foot.L": "foot.l",
		"thigh.R": "upperleg.r", "shin.R": "lowerleg.r", "foot.R": "foot.r",
	},
	"hip": "pelvis",  # 腰 (先の骨)。移動を移す
	"grip": {  # 剣を握る手。刃の向きを揃える
		"hand": "hand.R",  # 先の骨
		"weapon_mesh": "Weapon_Sword",  # 先の剣のメッシュ (骨 hand.R に固定)
		"slot": "handslot.r",  # 先の、握りの骨
		"source_slot": "handslot.r",  # 元の、握りの骨
		"source_weapon": "res://assets/characters/kaykit/weapons/sword_1handed.gltf",  # 元の剣
	},
}
static var PROFILES: Array[Dictionary] = [WANDERER]  # 対応表の一覧 (テストが、差し替える)


# 先の骨格 (skeleton) に合う対応を探す。全ての骨 (bones のキー) が、あるもの。なければ、空
static func profile_for(skeleton: Skeleton3D) -> Dictionary:
	for profile: Dictionary in PROFILES:
		var all := true
		for bone: String in profile.bones:
			if skeleton.find_bone(bone) < 0:
				all = false
				break
		if all:
			return profile
	return {}


# 元 (source_sk、source_player) の動き names を、先 (target_sk、target_player) へ付け替えて、先のプレイヤーの、既定のライブラリへ入れる。
# 同じ名前の動きは、置き換える。options:
#   "horizontal_scale": 腰の水平の移動の倍率 (既定 1)
#   "grip": 手の基準の向きの補正 (Basis。grip_basis で作る。既定は、補正なし)
# 返す: {"baked": 付け替えた名前、"missing": 元にない名前、"error": 理由 (空なら成功)}
static func bake_all(source_sk: Skeleton3D, source_player: AnimationPlayer, target_sk: Skeleton3D, target_player: AnimationPlayer, profile: Dictionary, names: Array, options: Dictionary = {}) -> Dictionary:
	var result := {"baked": [], "missing": [], "error": ""}
	var pairs := _bone_pairs(source_sk, target_sk, profile)
	if pairs.is_empty():
		result.error = "骨の対応が、作れません (骨が足りない)"
		return result
	var hip_name: String = profile.get("hip", "")
	var hip_target := target_sk.find_bone(hip_name)
	if hip_target < 0 or not pairs.has(hip_target):
		result.error = "腰の骨が、対応にありません: " + hip_name
		return result
	var prefix := _track_prefix(target_player, target_sk)
	if prefix.is_empty():
		result.error = "先のスケルトンへの経路が、作れません"
		return result
	var source_rest := rest_globals(source_sk)
	var target_rest := rest_globals(target_sk)
	var fix := _alignment(pairs, source_rest, target_rest)
	var hip_source: int = pairs[hip_target]
	var ratio: float = target_rest[hip_target].origin.y / maxf(source_rest[hip_source].origin.y, 0.0001)
	var horizontal := float(options.get("horizontal_scale", 1.0))
	var grip: Basis = options.get("grip", Basis.IDENTITY)
	var grip_bone := target_sk.find_bone(profile.get("grip", {}).get("hand", ""))
	var library: AnimationLibrary = target_player.get_animation_library("") if target_player.has_animation_library("") else null
	if library == null:
		library = AnimationLibrary.new()
		target_player.add_animation_library("", library)
	for name: String in names:
		if not source_player.has_animation(name):
			result.missing.append(name)
			continue
		var animation := _bake(source_sk, source_player.get_animation(name), target_sk, pairs, fix, source_rest, target_rest, hip_target, ratio, horizontal, grip, grip_bone, prefix)
		if library.has_animation(name):
			library.remove_animation(name)
		library.add_animation(name, animation)
		result.baked.append(name)
	return result


# 先の骨の番号 → 元の骨の番号。足りない骨があれば、空
static func _bone_pairs(source_sk: Skeleton3D, target_sk: Skeleton3D, profile: Dictionary) -> Dictionary:
	var pairs := {}
	for bone: String in profile.get("bones", {}):
		var target_index := target_sk.find_bone(bone)
		var source_index := source_sk.find_bone(profile.bones[bone])
		if target_index < 0 or source_index < 0:
			return {}
		pairs[target_index] = source_index
	return pairs


# AnimationPlayer の経路の元 (root_node) から見た、スケルトンの経路
static func _track_prefix(player: AnimationPlayer, skeleton: Skeleton3D) -> String:
	var base := player.get_node_or_null(player.root_node)
	if base == null:
		return ""
	return str(base.get_path_to(skeleton))


# 骨のレストの、モデル空間の変換 (全ての骨)。親が先でなくても、正しく作る
static func rest_globals(skeleton: Skeleton3D) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	out.resize(skeleton.get_bone_count())
	var done: Array[bool] = []
	done.resize(skeleton.get_bone_count())
	for i in skeleton.get_bone_count():
		_rest_global(skeleton, i, out, done)
	return out


static func _rest_global(skeleton: Skeleton3D, i: int, out: Array[Transform3D], done: Array[bool]) -> Transform3D:
	if done[i]:
		return out[i]
	var parent := skeleton.get_bone_parent(i)
	var parent_transform := _rest_global(skeleton, parent, out, done) if parent >= 0 else Transform3D.IDENTITY
	out[i] = parent_transform * skeleton.get_bone_rest(i)
	done[i] = true
	return out[i]


# 骨の向き (骨の y 軸。モデル空間)
static func _direction(transform: Transform3D) -> Vector3:
	return transform.basis.orthonormalized().y.normalized()


# 先の骨 → 骨の向きを、元に揃える回転 (モデル空間)
static func _alignment(pairs: Dictionary, source_rest: Array[Transform3D], target_rest: Array[Transform3D]) -> Dictionary:
	var fix := {}
	for target_index: int in pairs:
		var a := _direction(target_rest[target_index])
		var b := _direction(source_rest[pairs[target_index]])
		fix[target_index] = _rotation_between(a, b)
	return fix


# a の向きを b の向きへ回す、最短の回転。真逆の時は、a に垂直な軸で、半回転する
static func _rotation_between(a: Vector3, b: Vector3) -> Basis:
	if a.dot(b) > -0.9999:
		return Basis(Quaternion(a, b))
	var axis := a.cross(Vector3.UP)
	if axis.length() < 0.01:
		axis = a.cross(Vector3.RIGHT)
	return Basis(axis.normalized(), PI)


# 動き animation の、骨 → {"rot": トラックの番号, "pos": トラックの番号}
static func _tracks_of(animation: Animation, skeleton: Skeleton3D) -> Dictionary:
	var found := {}
	for t in animation.get_track_count():
		var path := str(animation.track_get_path(t))
		if not path.contains(":"):
			continue
		var bone := skeleton.find_bone(path.get_slice(":", 1))
		if bone < 0:
			continue
		var type := animation.track_get_type(t)
		if type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_POSITION_3D:
			continue
		if not found.has(bone):
			found[bone] = {}
		found[bone]["rot" if type == Animation.TYPE_ROTATION_3D else "pos"] = t
	return found


# 動き animation の、時刻 time の姿勢 (モデル空間の変換。全ての骨)
static func pose_at(skeleton: Skeleton3D, animation: Animation, time: float) -> Array[Transform3D]:
	return pose_globals(skeleton, animation, _tracks_of(animation, skeleton), time)


# 時刻 time の、元の骨格の姿勢 (モデル空間の変換。全ての骨)
static func pose_globals(skeleton: Skeleton3D, animation: Animation, tracks: Dictionary, time: float) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	out.resize(skeleton.get_bone_count())
	var done: Array[bool] = []
	done.resize(skeleton.get_bone_count())
	for i in skeleton.get_bone_count():
		_pose_global(skeleton, animation, tracks, time, i, out, done)
	return out


static func _pose_global(skeleton: Skeleton3D, animation: Animation, tracks: Dictionary, time: float, i: int, out: Array[Transform3D], done: Array[bool]) -> Transform3D:
	if done[i]:
		return out[i]
	var parent := skeleton.get_bone_parent(i)
	var parent_transform := _pose_global(skeleton, animation, tracks, time, parent, out, done) if parent >= 0 else Transform3D.IDENTITY
	var local := skeleton.get_bone_rest(i)
	if tracks.has(i):
		var bone_tracks: Dictionary = tracks[i]
		if bone_tracks.has("rot"):
			local.basis = Basis(animation.rotation_track_interpolate(bone_tracks.rot, time))
		if bone_tracks.has("pos"):
			local.origin = animation.position_track_interpolate(bone_tracks.pos, time)
	out[i] = parent_transform * local
	done[i] = true
	return out[i]


static func _bake(source_sk: Skeleton3D, source: Animation, target_sk: Skeleton3D, pairs: Dictionary, fix: Dictionary, source_rest: Array[Transform3D], target_rest: Array[Transform3D], hip_target: int, ratio: float, horizontal: float, grip: Basis, grip_bone: int, prefix: String) -> Animation:
	var out := Animation.new()
	out.length = source.length
	out.loop_mode = source.loop_mode
	var tracks := _tracks_of(source, source_sk)
	var rotation_tracks := {}
	for target_index: int in pairs:
		var t := out.add_track(Animation.TYPE_ROTATION_3D)
		out.track_set_path(t, NodePath(prefix + ":" + target_sk.get_bone_name(target_index)))
		rotation_tracks[target_index] = t
	var position_track := out.add_track(Animation.TYPE_POSITION_3D)
	out.track_set_path(position_track, NodePath(prefix + ":" + target_sk.get_bone_name(hip_target)))
	var hip_source: int = pairs[hip_target]
	var steps := int(ceil(source.length * FPS))
	for s in steps + 1:
		var time := minf(s / FPS, source.length)
		var source_pose := pose_globals(source_sk, source, tracks, time)
		var target_global: Array[Basis] = []  # 先の骨のモデル空間の基底 (このフレーム)
		target_global.resize(target_sk.get_bone_count())
		for i in target_sk.get_bone_count():
			var parent := target_sk.get_bone_parent(i)
			var parent_basis: Basis = target_global[parent] if parent >= 0 else Basis.IDENTITY
			var local_basis := target_sk.get_bone_rest(i).basis
			if pairs.has(i):
				var j: int = pairs[i]
				var delta: Basis = source_pose[j].basis.orthonormalized() * source_rest[j].basis.orthonormalized().inverse()
				var reference: Basis = (fix[i] as Basis) * target_rest[i].basis.orthonormalized()
				if i == grip_bone:
					reference = grip * reference
				local_basis = parent_basis.inverse() * (delta * reference)
				out.rotation_track_insert_key(rotation_tracks[i], time, local_basis.orthonormalized().get_rotation_quaternion())
			target_global[i] = parent_basis * local_basis
		var offset := source_pose[hip_source].origin - source_rest[hip_source].origin
		out.position_track_insert_key(position_track, time, target_sk.get_bone_rest(hip_target).origin + Vector3(offset.x * horizontal, offset.y * ratio, offset.z * horizontal))
	return out


# --- 剣を握る手の補正 -------------------------------------------------------

# 握りの位置 (origin) から、一番遠い頂点 (= 剣先) へ向かう向き。頂点がなければ、ゼロ
static func blade_direction(vertices: PackedVector3Array, origin: Vector3) -> Vector3:
	var far := origin
	var far_distance := 0.0
	for v in vertices:
		var d := v.distance_to(origin)
		if d > far_distance:
			far_distance = d
			far = v
	return (far - origin).normalized() if far_distance > 0.0 else Vector3.ZERO


# 先の手の基準の向きの補正。先の骨の向きを元に揃えた (fix) あとの、先の刃の向きを、元の刃の向きへ回す。向きが分からなければ、補正なし
static func grip_basis(source_blade: Vector3, target_blade: Vector3, hand_fix: Basis) -> Basis:
	if source_blade.length() < 0.5 or target_blade.length() < 0.5:
		return Basis.IDENTITY
	return _rotation_between((hand_fix * target_blade).normalized(), source_blade.normalized())


# node から root までの変換 (root 自身の変換は含めない)。場面の木に入っていなくてもよい
static func chain(node: Node3D, root: Node) -> Transform3D:
	var result := Transform3D.IDENTITY
	var current: Node = node
	while current != null and current != root:
		if current is Node3D:
			result = (current as Node3D).transform * result
		current = current.get_parent()
	return result


# root の下の、メッシュの頂点を、from_node (root の下のノード) の空間で集める。names が空でなければ、その名前のメッシュだけ
static func vertices_in(root: Node, from_node: Node3D, only: String = "") -> PackedVector3Array:
	var out := PackedVector3Array()
	var to_from := chain(from_node, root).affine_inverse()
	for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if not only.is_empty() and str(mesh.name) != only:
			continue
		if mesh.mesh == null:
			continue
		var to_node := to_from * chain(mesh, root)
		for surface in mesh.mesh.get_surface_count():
			for v: Vector3 in mesh.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
				out.append(to_node * v)
	return out


# 先の手の補正 (grip_basis) を、プロファイルから作る。source_root、target_root: それぞれのモデルのルート。
# 元の剣 (source_weapon) が読めない、先の剣のメッシュがない時は、補正なし
static func grip_for(profile: Dictionary, source_root: Node3D, source_sk: Skeleton3D, target_root: Node3D, target_sk: Skeleton3D) -> Basis:
	var grip: Dictionary = profile.get("grip", {})
	if grip.is_empty() or not ResourceLoader.exists(grip.get("source_weapon", "")):
		return Basis.IDENTITY
	var weapon_scene: PackedScene = load(grip.source_weapon)
	if weapon_scene == null:
		return Basis.IDENTITY
	var weapon := weapon_scene.instantiate() as Node3D
	if weapon == null:
		return Basis.IDENTITY
	var source_slot := source_sk.find_bone(grip.source_slot)
	var target_slot := target_sk.find_bone(grip.slot)
	var target_hand := target_sk.find_bone(grip.hand)
	if source_slot < 0 or target_slot < 0 or target_hand < 0 or target_root.find_child(grip.weapon_mesh, true, false) == null:
		weapon.free()
		return Basis.IDENTITY
	var source_rest := rest_globals(source_sk)
	var target_rest := rest_globals(target_sk)
	# 元の剣の頂点: 剣のルートから見たメッシュの変換 × 握りの骨のレストの変換 (握りの骨の上に、剣が付く)
	var source_vertices := PackedVector3Array()
	for mesh: MeshInstance3D in weapon.find_children("*", "MeshInstance3D", true, false):
		var to_slot := source_rest[source_slot] * chain(mesh, weapon)
		for surface in mesh.mesh.get_surface_count():
			for v: Vector3 in mesh.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
				source_vertices.append(to_slot * v)
	weapon.free()
	var source_blade := blade_direction(source_vertices, source_rest[source_slot].origin)
	var target_blade := blade_direction(vertices_in(target_root, target_sk, grip.weapon_mesh), target_rest[target_slot].origin)
	# 先の手を、元に揃える回転 (bake_all と同じ)
	var pairs := _bone_pairs(source_sk, target_sk, profile)
	if pairs.is_empty() or not pairs.has(target_hand):
		return Basis.IDENTITY
	var fix := _alignment(pairs, source_rest, target_rest)
	return grip_basis(source_blade, target_blade, fix[target_hand])


# モデル (root) の背の高さ (メッシュの箱の、上と下の差)。skip の名前のメッシュは、数えない。場面の木に入っていなくてもよい
static func mesh_height(root: Node3D, skip: Array = []) -> float:
	var low := INF
	var high := -INF
	for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if str(mesh.name) in skip or mesh.mesh == null:
			continue
		var box: AABB = chain(mesh, root) * mesh.get_aabb()
		low = minf(low, box.position.y)
		high = maxf(high, box.end.y)
	return high - low if high > low else 0.0
