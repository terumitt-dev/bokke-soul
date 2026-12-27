class_name CharacterRetarget
extends RefCounted
# ある人型 (元) のアニメーションを、別の人型の骨格 (先) へ、付け替える (30 fps で焼き込む)。
# 手元の別モデル (リポジトリに入れない GLB) を、主人公として使うための道具。元は、いまの KayKit。
#
# 方式: 骨ごとに、元の「レストからの回転の差分 (モデル空間)」を、先の「骨の向きを元に揃えたレスト」へ掛ける。
#   先のレストが A ポーズ (腕が斜め下)、元が T ポーズ (腕が真横) でも、先の骨の向きを、元に揃えてから差分を掛けるので、腕が体にめり込まない。
#   元と先で、骨の名前や軸の向きが違っても、モデル空間の回転で比べるので、そのまま移せる。
#   先の、対応しない骨 (肩、首、布など) は、レストのまま。
# 腰の移動: 縦 (y) は、「腰から足首までの脚の長さの比」で拡大する (足を地面につけたまま、膝を曲げ伸ばしできるように。腰の高さの比では、
#   足首の高さが、体の大きさに比例しないため、足が浮く・埋まる)。
#   水平 (x, z) は、元がゲームで見える大きさ (horizontal_scale) の絶対の距離にする (回避などの移動は、ゲームのコードが行うので、動きのデータで進みすぎないように)。
# 地面に沈まない (sole): 足裏のかかと・つま先の点が、地面 (y = 0) より下に沈むコマは、腰を持ち上げて、沈みを消す (浮く側は触らない。走りの空中は、そのまま)。
#   元の動きの足の接地が、地面ぴったりでなくても、足が埋まらない。
# 骨の向きを揃えない骨 (keep_rest): 足など。足の骨の向きは、モデルごとに違う (足首からつま先へ、下向きに何度傾けるか) が、どちらも足裏は、地面に平ら。
#   向きを揃えると、足先が地面に刺さる。足は、先自身のレストの向きに、元の回転の差分を掛ける。
# 剣を握る手 (grip): 先の剣は、腕に沿って向き、元の剣は、握りから前へ向く、など、刃の向きが違うと、同じ手の回転を移しても、刃の向きがずれる。
#   先の手の基準の向きを、刃の向きと、刃の平らな面の向き (ひねり) が、元と同じになるように回す (grip_basis)。
#
# 元の動きは、Animation のトラックから、直接読む (FK で姿勢を作る)。ノードが場面の木に入っていなくても、動く。

const FPS := 30.0
const ISOTROPIC_RATIO := 1.5  # 刃に垂直な平面で、頂点の広がり (分散) の、大きい方 ÷ 小さい方が、これ未満なら、薄い方向がない (flat_normal)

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
	"stance": "foot.L",  # 足 (先の骨)。腰の縦の拡大を、腰から足首までの脚の長さの比にするため
	"keep_rest": ["foot.L", "foot.R"],  # 骨の向きを、元に揃えない骨 (足裏が、地面に平らなレストを、そのまま使う)
	"sole": {  # 足裏。レストで、足首の真下 (足首の高さだけ下) が、地面。かかとは、足首から後ろへ約 7.5 cm、つま先は、前へ約 21 cm (ブーツの頂点から測った)
		"feet": ["foot.L", "foot.R"],
		"points": [Vector3(0, 0, -0.075), Vector3(0, 0, 0.21)],
	},
	"grip": {  # 剣を握る手。刃の向きを揃える
		"hand": "hand.R",  # 先の骨
		"weapon_mesh": "Weapon_Sword",  # 先の剣のメッシュ (骨 hand.R に固定)
		"slot": "handslot.r",  # 先の、握りの骨
		"source_slot": "handslot.r",  # 元の、握りの骨
		"source_weapon": "res://assets/characters/kaykit/weapons/sword_1handed.gltf",  # 元の剣
		"pitch_deg": 35.0,  # 手首の曲げ (度)。待機で、剣先が前下へ下がる (0 は、KayKit のまま、前へ突き出す。大きいほど、下がる)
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
	var fix := _alignment(pairs, source_rest, target_rest, profile.get("keep_rest", []), target_sk)
	var hip_source: int = pairs[hip_target]
	var ratio := _leg_ratio(profile, pairs, source_rest, target_rest, target_sk, hip_target, hip_source)
	var horizontal := float(options.get("horizontal_scale", 1.0))
	var grip: Basis = options.get("grip", Basis.IDENTITY)
	var grip_bone := target_sk.find_bone(profile.get("grip", {}).get("hand", ""))
	var sole := _sole_points(profile, target_sk, target_rest)
	var library: AnimationLibrary = target_player.get_animation_library("") if target_player.has_animation_library("") else null
	if library == null:
		library = AnimationLibrary.new()
		target_player.add_animation_library("", library)
	for name: String in names:
		if not source_player.has_animation(name):
			result.missing.append(name)
			continue
		var animation := _bake(source_sk, source_player.get_animation(name), target_sk, pairs, fix, source_rest, target_rest, hip_target, ratio, horizontal, grip, grip_bone, prefix, sole)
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
	var y := transform.basis.orthonormalized().y
	return y.normalized() if y.length() > 0.5 else Vector3.UP  # 縮退した基底 (拡大がゼロなど) では、上向きとみなす


# 先の骨 → 骨の向きを、元に揃える回転 (モデル空間)
static func _alignment(pairs: Dictionary, source_rest: Array[Transform3D], target_rest: Array[Transform3D], keep_rest: Array = [], target_sk: Skeleton3D = null) -> Dictionary:
	var fix := {}
	for target_index: int in pairs:
		if target_sk != null and target_sk.get_bone_name(target_index) in keep_rest:
			fix[target_index] = Basis.IDENTITY  # 向きを揃えない (先自身のレストを使う)
			continue
		var a := _direction(target_rest[target_index])
		var b := _direction(source_rest[pairs[target_index]])
		fix[target_index] = _rotation_between(a, b)
	return fix


# 腰の縦の移動の拡大: 腰から足首までの高さ (脚の長さ) の比 (足 stance が指定されていて、足首が腰より低ければ)。なければ、腰の高さの比 (足首の高さの比が分からないため)
static func _leg_ratio(profile: Dictionary, pairs: Dictionary, source_rest: Array[Transform3D], target_rest: Array[Transform3D], target_sk: Skeleton3D, hip_target: int, hip_source: int) -> float:
	var hip_ratio: float = target_rest[hip_target].origin.y / maxf(source_rest[hip_source].origin.y, 0.0001)
	var foot_target := target_sk.find_bone(profile.get("stance", ""))
	if foot_target < 0 or not pairs.has(foot_target):
		return hip_ratio
	var foot_source: int = pairs[foot_target]
	var target_leg: float = target_rest[hip_target].origin.y - target_rest[foot_target].origin.y
	var source_leg: float = source_rest[hip_source].origin.y - source_rest[foot_source].origin.y
	if target_leg <= 0.0 or source_leg <= 0.0:
		return hip_ratio
	return target_leg / source_leg


# a の向きを b の向きへ回す、最短の回転。真逆の時は、a に垂直な軸で、半回転する
static func _rotation_between(a: Vector3, b: Vector3) -> Basis:
	if a.length() < 0.5 or b.length() < 0.5:
		return Basis.IDENTITY  # 向きが分からない (ゼロのベクトル)。回さない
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


static func _bake(source_sk: Skeleton3D, source: Animation, target_sk: Skeleton3D, pairs: Dictionary, fix: Dictionary, source_rest: Array[Transform3D], target_rest: Array[Transform3D], hip_target: int, ratio: float, horizontal: float, grip: Basis, grip_bone: int, prefix: String, sole: Array = []) -> Animation:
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
		var model_offset := Vector3(offset.x * horizontal, offset.y * ratio, offset.z * horizontal)  # モデル空間の移動
		# 腰の位置は、親から見た座標で持つ。親の骨に回転や拡大がある骨格 (Blender 由来の root 骨など) でも、モデル空間で、その移動になるように、親の基底で戻す
		var hip_parent := target_sk.get_bone_parent(hip_target)
		var to_local: Basis = (target_global[hip_parent] if hip_parent >= 0 else Basis.IDENTITY).inverse()
		var hip_position := target_sk.get_bone_rest(hip_target).origin + to_local * model_offset
		hip_position += to_local * Vector3(0.0, _ground_lift(target_sk, target_global, hip_target, hip_position, sole), 0.0)
		out.position_track_insert_key(position_track, time, hip_position)
	return out


# 足裏の点 (かかと・つま先) を、足の骨の座標で持つ。レストで、足首の真下 (足首の高さだけ下) が地面
static func _sole_points(profile: Dictionary, target_sk: Skeleton3D, target_rest: Array[Transform3D]) -> Array:
	var out := []
	var sole: Dictionary = profile.get("sole", {})
	for foot_name: String in sole.get("feet", []):
		var bone := target_sk.find_bone(foot_name)
		if bone < 0:
			continue
		for p: Vector3 in sole.get("points", []):
			var model_offset := Vector3(p.x, -target_rest[bone].origin.y, p.z)
			out.append({"bone": bone, "local": target_rest[bone].basis.orthonormalized().inverse() * model_offset})
	return out


# このコマで、足裏が地面より下に沈む深さ (腰を、その分だけ持ち上げる)。沈まなければ 0。
# target_global: このコマの、先の骨のモデル空間の基底。hip_position: このコマの、腰の位置 (親から見た座標)
static func _ground_lift(target_sk: Skeleton3D, target_global: Array[Basis], hip_target: int, hip_position: Vector3, sole: Array) -> float:
	if sole.is_empty():
		return 0.0
	var origins: Array[Vector3] = []
	origins.resize(target_sk.get_bone_count())
	for i in target_sk.get_bone_count():
		var parent := target_sk.get_bone_parent(i)
		var parent_origin: Vector3 = origins[parent] if parent >= 0 else Vector3.ZERO
		var parent_basis: Basis = target_global[parent] if parent >= 0 else Basis.IDENTITY
		var local_origin := hip_position if i == hip_target else target_sk.get_bone_rest(i).origin
		origins[i] = parent_origin + parent_basis * local_origin
	var lowest := INF
	for point: Dictionary in sole:
		var bone: int = point.bone
		lowest = minf(lowest, (origins[bone] + target_global[bone] * (point.local as Vector3)).y)
	return maxf(0.0, -lowest)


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


# 刃の平らな面の法線 (刃に垂直な平面で、頂点の広がりが一番小さい方向)。頂点が少ない、刃の向きが分からない時は、ゼロ。
# 法線の向き (表か裏か) は決まらない (刃は、表裏が同じ形)
static func flat_normal(vertices: PackedVector3Array, blade: Vector3) -> Vector3:
	if vertices.size() < 4 or blade.length() < 0.5:
		return Vector3.ZERO
	var axis_u := blade.cross(Vector3.UP)
	if axis_u.length() < 0.1:
		axis_u = blade.cross(Vector3.RIGHT)
	axis_u = axis_u.normalized()
	var axis_v := blade.cross(axis_u).normalized()
	var center := Vector3.ZERO
	for p in vertices:
		center += p
	center /= vertices.size()
	var xx := 0.0
	var xy := 0.0
	var yy := 0.0
	for p in vertices:
		var q := p - center
		var x := q.dot(axis_u)
		var y := q.dot(axis_v)
		xx += x * x
		xy += x * y
		yy += y * y
	# 広がりが、ほぼ等方 (丸い断面、頂点が少ない) だと、薄い方向が決まらない (任意の向きに、ひねりを補正してしまう)。固有値の比で判定して、ゼロを返す
	var half_sum := 0.5 * (xx + yy)
	var spread := sqrt(0.25 * (xx - yy) * (xx - yy) + xy * xy)
	var big := half_sum + spread
	var small := half_sum - spread
	if big <= 0.0 or small * ISOTROPIC_RATIO > big:
		return Vector3.ZERO
	var major := 0.5 * atan2(2.0 * xy, xx - yy)  # 広がりが最大の方向 (幅の方向)
	var minor := major + PI / 2.0
	return (axis_u * cos(minor) + axis_v * sin(minor)).normalized()


# 先の手の基準の向きの補正。先の骨の向きを元に揃えた (fix) あとの、先の刃の向きを、元の刃の向きへ回し、
# 刃の平らな面の向き (ひねり) も、元に合わせる (法線が、どちらも分かる時。表裏は、回転の小さい方)。向きが分からなければ、補正なし
static func grip_basis(source_blade: Vector3, target_blade: Vector3, hand_fix: Basis, source_normal: Vector3 = Vector3.ZERO, target_normal: Vector3 = Vector3.ZERO) -> Basis:
	if source_blade.length() < 0.5 or target_blade.length() < 0.5:
		return Basis.IDENTITY
	var s := source_blade.normalized()
	var swing := _rotation_between((hand_fix * target_blade).normalized(), s)
	if source_normal.length() < 0.5 or target_normal.length() < 0.5:
		return swing
	var after := swing * (hand_fix * target_normal)  # 刃の向きを揃えたあとの、先の法線
	var twist := atan2(s.dot(after.cross(source_normal)), after.dot(source_normal))
	if twist > PI / 2.0:
		twist -= PI  # 法線の表裏は同じ形なので、小さい方の回転を選ぶ
	elif twist <= -PI / 2.0:
		twist += PI
	return Basis(s, twist) * swing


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
		if mesh.mesh == null:
			continue
		var to_slot := source_rest[source_slot] * chain(mesh, weapon)
		for surface in mesh.mesh.get_surface_count():
			for v: Vector3 in mesh.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
				source_vertices.append(to_slot * v)
	weapon.free()
	var source_blade := blade_direction(source_vertices, source_rest[source_slot].origin)
	var target_vertices := vertices_in(target_root, target_sk, grip.weapon_mesh)
	var target_blade := blade_direction(target_vertices, target_rest[target_slot].origin)
	# 先の手を、元に揃える回転 (bake_all と同じ)
	var pairs := _bone_pairs(source_sk, target_sk, profile)
	if pairs.is_empty() or not pairs.has(target_hand):
		return Basis.IDENTITY
	var fix := _alignment(pairs, source_rest, target_rest, profile.get("keep_rest", []), target_sk)
	var aligned := grip_basis(source_blade, target_blade, fix[target_hand], flat_normal(source_vertices, source_blade), flat_normal(target_vertices, target_blade))
	var source_hand: int = pairs[target_hand]
	return grip_pitch(float(grip.get("pitch_deg", 0.0)), source_blade, _direction(source_rest[source_hand])) * aligned


# 手首の曲げ: 刃 (blade) を、前腕の延長の向き (arm: 肘から手へ) へ、degrees 度だけ近づける回転 (モデル空間。元の T ポーズの基準で考える)。
# 元 (KayKit) の握りは、刃が握りから、腕に直角に向く。頭の大きいキャラクターでは自然だが、等身の高い体では、待機で、剣を前へ突き出す構えになる。
# 曲げると、待機 (腕を下げた姿勢) で、剣先が下がる (動きの中でも、手首を曲げた角度として、同じだけ曲がる)。
# 軸は、刃と腕の両方に垂直な向き (腕の軸まわりに回すと、前腕のひねりになり、刃は、向きを変えるだけで、下がらない)。刃と腕が平行なら、補正なし。
# 刃と腕の間の角度より大きくは曲げない (通り越すと、刃が、腕の向きを過ぎて、反対側へ回ってしまう)
static func grip_pitch(degrees: float, blade: Vector3, arm: Vector3) -> Basis:
	var axis := blade.cross(arm)
	if is_zero_approx(degrees) or axis.length() < 0.01:
		return Basis.IDENTITY
	var amount := degrees
	if degrees > 0.0:
		amount = minf(degrees, rad_to_deg(blade.angle_to(arm)))  # 刃と腕の間の角度より、大きくは曲げない (腕の向きを、通り越さない)
	return Basis(axis.normalized(), deg_to_rad(amount))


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
