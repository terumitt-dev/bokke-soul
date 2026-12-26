class_name CharacterModel
extends Node3D
# プレイヤーの見た目 (人型のモデルと、その動き)。モデルは、1 つのファイル (GLB) を差し替えれば、変えられる。
# 読み込めなければ、親の、仮のカプセルを、そのまま見せる (Body、Facing)。
#
# 動きの名前は、モデルに入っている動き (AnimationPlayer) の名前。KayKit の動きの名前が、いまの既定。
# モデルを変えたら、ANIMATIONS の対応を、そのモデルの名前に直す
#
# 手元の別モデル (リポジトリに入れない GLB) を、主人公として使う: 起動の引数 --player-model=/絶対パス/model.glb (external_model_path)。
#   その骨格に合う対応 (CharacterRetarget.PROFILES) があれば、KayKit の動きを、その骨格へ付け替えて (CharacterRetarget)、使う。
#   読めない、骨格が合わない時は、警告を出して、既定の KayKit のモデルを使う (ゲームは、止まらない)。

const MODEL_PATH := "res://assets/characters/kaykit/Rogue_Hooded.glb"
const WEAPON_PATH := "res://assets/characters/kaykit/weapons/sword_1handed.gltf"  # 右手に持つ武器
const HAND_SLOT := "handslot_r"  # モデルの、右手の武器の付け根
const PLAYER_MODEL_ARG := "--player-model="  # 起動の引数。手元の GLB の場所
const HEIGHT := 1.8  # 立った時の背の高さ (m)。モデルを、この高さに合わせる (既定)
const BLEND := 0.15  # 動きの切り替えで、混ぜる時間 (秒)

# 状態 → 動きの名前
const ANIMATIONS := {
	"idle": "Idle",
	"walk": "Walking_A",
	"run": "Running_A",
	"air": "Jump_Idle",
	"rest": "Interact",
	# 戦闘の動き (1 回だけ)
	"attack_1": "1H_Melee_Attack_Slice_Diagonal",
	"attack_2": "1H_Melee_Attack_Chop",
	"attack_3": "1H_Melee_Attack_Slice_Horizontal",
	"dodge_forward": "Dodge_Forward",
	"dodge_backward": "Dodge_Backward",
	"dodge_left": "Dodge_Left",
	"dodge_right": "Dodge_Right",
	"roll": "Sit_Floor_Idle",  # 転がる時の、体を丸めた姿 (モデルに、転がる動きはない。体全体を、前へ 1 回転させて、転がって見せる)
	"cast": "Spellcast_Shoot",  # 魔法を放つ (骸骨の魔法使い)
	"hit": "Hit_A",
	"death": "Death_A",
}
# 手に持つ武器 (手のスロットに付いている)。いまは持たせないので、隠す。戦闘の土台で、持たせる
const WEAPON_PARTS: Array[String] = ["Knife_Offhand", "1H_Crossbow", "2H_Crossbow", "Knife", "Throwable"]
const LOOPING := ["idle", "walk", "run", "air"]  # くり返す動き。ほかは、1 回だけ

# このノードごとの設定 (既定は、プレイヤー)。敵は、別のモデルと武器を設定する
@export var model_path := MODEL_PATH
@export var weapon_path := WEAPON_PATH
@export var weapon_slot := HAND_SLOT  # 武器の付け根。モデルのノードの名前、または、骨の名前
@export var height := HEIGHT
@export var weapon_parts: Array[String] = WEAPON_PARTS  # 最初から付いている武器の部品 (隠す)
@export var external_model_path := ""  # 手元の GLB の場所 (ディスク上の絶対パス)。あれば、これを読む (上の説明)。空なら、既定のモデル

var model: Node3D  # 読み込んだモデル。なければ null
var animation_player: AnimationPlayer
var state := ""  # いま流している状態

var weapon: Node3D  # 右手に持っている武器。なければ null
var last_horizontal_scale := 1.0  # 手元のモデルへ付け替えた時の、腰の水平の移動の倍率 (テスト用)
var _action_until := 0.0  # 戦闘の動き (攻撃、回避など) を流している間は、状態の切り替えを待つ。この時刻 (ミリ秒) まで
var _once_until := 0.0  # 1 回だけの動き (休むなど) を、流している間は、状態の切り替えを待つ。この時刻 (ミリ秒) まで


# 起動の引数 --player-model= の値 (手元の GLB の場所)。なければ、空
static func external_path_from_args() -> String:
	return path_from_args(OS.get_cmdline_user_args())


# 引数の一覧 (args) から、--player-model= の値 (最初のもの)。なければ、空。値に = が含まれていてもよい
static func path_from_args(args: PackedStringArray) -> String:
	for arg in args:
		if arg.begins_with(PLAYER_MODEL_ARG):
			return arg.trim_prefix(PLAYER_MODEL_ARG)
	return ""


# path のモデルを読み込んで、背の高さを合わせ、正面を -Z (このゲームの前) に向ける。成功したら true。
# path が空で、external_model_path があれば、そちらを先に試す (読めなければ、既定のモデルに戻る)
func load_model(path: String = "") -> bool:
	if path.is_empty() and not external_model_path.is_empty():
		if _load_external(external_model_path):
			return true
		push_warning("手元のモデルを使えなかったので、既定のモデルを使います: " + external_model_path)
	if path.is_empty():
		path = model_path
	if not ResourceLoader.exists(path):
		return false
	var scene: PackedScene = load(path)
	if scene == null:
		return false
	model = scene.instantiate()
	_adopt(true)
	return true


# 読み込んだモデル (model) を、この Node の子にして、向き・背の高さ・動き (繰り返し) を整える。own_weapon: 既定の武器の部品を隠して、武器を持たせるか
func _adopt(own_weapon: bool) -> void:
	add_child(model)
	# glTF のモデルは、正面が +Z。このゲームの前は -Z なので、半回転させる
	model.rotation.y = PI
	_fit_height()
	var players := model.find_children("*", "AnimationPlayer", true, false)
	if not players.is_empty():
		animation_player = players[0]
		for key: String in ANIMATIONS:
			var animation := animation_player.get_animation(ANIMATIONS[key]) if animation_player.has_animation(ANIMATIONS[key]) else null
			if animation != null:
				animation.loop_mode = Animation.LOOP_LINEAR if key in LOOPING else Animation.LOOP_NONE
	if own_weapon:
		for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
			if mesh.name in weapon_parts:
				mesh.visible = false
		attach_weapon()
	for fallback in get_parent().find_children("Body", "MeshInstance3D", false, false) + get_parent().find_children("Facing", "MeshInstance3D", false, false):
		fallback.visible = false  # 仮のカプセルは、隠す


# 手元の GLB (path) を読んで、KayKit の動きを、その骨格へ付け替えて、使う。成功したら true (model、animation_player が入る)。
# 失敗した時 (読めない、骨格がない、対応表に合わない、元のモデルが使えない) は、作ったノードを全て解放して、false (model は、触らない)。
# 武器 (剣、盾) は、その GLB の中にあるものを、そのまま使う (持たせ直さない)
func _load_external(path: String) -> bool:
	if not FileAccess.file_exists(path):
		push_warning("手元のモデルが、見つかりません: " + path)
		return false
	var state := GLTFState.new()
	var document := GLTFDocument.new()
	if document.append_from_file(path, state) != OK:
		push_warning("手元のモデルを、読み込めませんでした: " + path)
		return false
	var generated := document.generate_scene(state)
	var scene := generated as Node3D
	if scene == null:
		push_warning("手元のモデルから、場面を作れませんでした: " + path)
		if generated != null:
			generated.free()  # Node3D でないルート。解放する
		return false
	var skeletons := scene.find_children("*", "Skeleton3D", true, false)
	if skeletons.is_empty():
		push_warning("手元のモデルに、骨格がありません: " + path)
		scene.free()
		return false
	var target_sk: Skeleton3D = skeletons[0]
	var profile := CharacterRetarget.profile_for(target_sk)
	if profile.is_empty():
		push_warning("手元のモデルの骨格が、対応表 (CharacterRetarget.PROFILES) に合いません: " + path)
		scene.free()
		return false
	var players := scene.find_children("*", "AnimationPlayer", true, false)
	var target_player: AnimationPlayer
	if players.is_empty():
		target_player = AnimationPlayer.new()
		scene.add_child(target_player)
	else:
		target_player = players[0]
	var source_scene := load(MODEL_PATH) as PackedScene  # 動きの元 (KayKit)
	if source_scene == null:
		push_warning("動きの元のモデルを、読み込めません: " + MODEL_PATH)
		scene.free()
		return false
	var source := source_scene.instantiate() as Node3D
	var source_skeletons := source.find_children("*", "Skeleton3D", true, false) if source != null else []
	var source_players := source.find_children("*", "AnimationPlayer", true, false) if source != null else []
	if source_skeletons.is_empty() or source_players.is_empty():
		push_warning("動きの元のモデルに、骨格か動きがありません: " + MODEL_PATH)
		if source != null:
			source.free()
		scene.free()
		return false
	var source_sk := source_skeletons[0] as Skeleton3D
	var source_player := source_players[0] as AnimationPlayer
	var names := []
	for key: String in ANIMATIONS:
		if not (ANIMATIONS[key] in names):
			names.append(ANIMATIONS[key])
	last_horizontal_scale = horizontal_scale_for(mesh_scale_of(source), mesh_scale_of(scene))
	var options := {"horizontal_scale": last_horizontal_scale, "grip": CharacterRetarget.grip_for(profile, source, source_sk, scene, target_sk)}
	var result := CharacterRetarget.bake_all(source_sk, source_player, target_sk, target_player, profile, names, options)
	source.free()
	if result.error != "":
		push_warning("動きを付け替えられませんでした: " + result.error)
		scene.free()
		return false
	if not result.missing.is_empty():
		push_warning("元のモデルにない動きがあります: " + str(result.missing))
	model = scene
	_adopt(false)
	return true


# モデルを、背の高さ (height) に合わせた時の倍率 (_fit_height と同じ測り方)。高さが測れなければ 1
func mesh_scale_of(node: Node3D) -> float:
	var h := CharacterRetarget.mesh_height(node, weapon_parts)
	return height / h if h > 0.0 else 1.0


# 腰の水平の移動の倍率: 元 (KayKit) がゲームで見える大きさ (source_scale) の「絶対の距離」にする。
# 先のモデルも、同じ背の高さへ拡大縮小される (target_scale) ので、その分を打ち消す (先の骨格の単位が m でなくても、元と同じ距離になる)
static func horizontal_scale_for(source_scale: float, target_scale: float) -> float:
	return source_scale / target_scale if target_scale > 0.0 else source_scale


# 右手の付け根 (HAND_SLOT) に、武器を持たせる。読み込めない、付け根がなければ、false
func attach_weapon(path: String = "") -> bool:
	if path.is_empty():
		path = weapon_path
	if model == null or path.is_empty() or not ResourceLoader.exists(path):
		return false
	var slot := _slot()
	var scene: PackedScene = load(path)
	if slot == null or scene == null:
		return false
	if weapon != null:
		weapon.queue_free()
	weapon = scene.instantiate()
	weapon.name = "Weapon"
	slot.add_child(weapon)
	return true


# 武器の付け根。モデルの中に、その名前のノードがあればそれ。なければ、その名前の骨に、付け根のノードを作る。なければ null
func _slot() -> Node3D:
	var node := model.find_child(weapon_slot, true, false)
	if node is Node3D:
		return node
	for skeleton: Skeleton3D in model.find_children("*", "Skeleton3D", true, false):
		if skeleton.find_bone(weapon_slot) >= 0:
			var attachment := BoneAttachment3D.new()
			attachment.name = "WeaponSlot"
			attachment.bone_name = weapon_slot
			skeleton.add_child(attachment)
			return attachment
	return null


# 戦闘の動き (攻撃、回避など。ANIMATIONS の名前) を、speed 倍の速さで、1 回流す。動きの長さ (秒) を返す。
# 流している間は、待つ・歩く・走るに切り替わらない。モデルがない、その動きがない時も、長さ (0.5 秒) は返す (戦闘の流れは、動かせる)
func play_action(new_state: String, speed := 1.0) -> float:
	var name: String = ANIMATIONS.get(new_state, "")
	if animation_player == null or name.is_empty() or not animation_player.has_animation(name):
		return 0.5 / maxf(speed, 0.01)
	var length := animation_player.get_animation(name).length / maxf(speed, 0.01)
	_action_until = Time.get_ticks_msec() + length * 1000.0
	state = new_state
	animation_player.play(name, BLEND, speed)
	return length


# 転がる: 体全体を、重心 (高さの半分) の周りに、前へ progress (0〜1) 回転させる。体は、このノードの正面 (-Z) の向きへ転がる
func set_roll(progress: float) -> void:
	var basis := Basis(Vector3.RIGHT, -TAU * clampf(progress, 0.0, 1.0))
	var center := Vector3(0.0, height / 2.0, 0.0)
	transform = Transform3D(basis, center - basis * center)


# 転がるのをやめて、体を元の向きに戻す
func end_roll() -> void:
	transform = Transform3D.IDENTITY


# 戦闘の動きを流しているか
func is_acting() -> bool:
	return Time.get_ticks_msec() < _action_until


# 戦闘の動きを、中断する (次の動きへ、すぐ移る時)
func end_action() -> void:
	_action_until = 0.0


# 状態 (idle、walk、run、air) の動きを流す。同じ状態なら、何もしない。rest などの 1 回だけの動きの間は、待つ
func play_state(new_state: String) -> void:
	if animation_player == null or new_state == state:
		return
	if is_acting():
		return  # 戦闘の動きの途中
	if Time.get_ticks_msec() < _once_until and new_state in ["idle", "walk", "run"]:
		return  # 休む動きの途中。動き出したら、すぐ戻る (下で)
	_play(new_state)


# 1 回だけの動き (休むなど) を流す。動き出す (walk、run、air) か、終わるまで、そのまま
func play_once(new_state: String) -> void:
	if animation_player == null or not ANIMATIONS.has(new_state) or not animation_player.has_animation(ANIMATIONS[new_state]):
		return
	_once_until = Time.get_ticks_msec() + animation_player.get_animation(ANIMATIONS[new_state]).length * 1000.0
	_play(new_state)


# 動きの切り替えで、1 回だけの動きを、中断してよいか (動き出した時)
func interrupt_once() -> void:
	_once_until = 0.0


func _play(new_state: String) -> void:
	var name: String = ANIMATIONS.get(new_state, "")
	if name.is_empty() or not animation_player.has_animation(name):
		return
	state = new_state
	animation_player.play(name, BLEND)


# モデルの高さ (頭のてっぺんと足の差) を HEIGHT に合わせ、足を地面 (y = 0) に置く。
# 高さは、このノードから見た座標で測る (プレイヤーが、場面のどこにいても、同じ結果になる)
func _fit_height() -> void:
	var low := INF
	var high := -INF
	var to_self := global_transform.affine_inverse()
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mesh.name in weapon_parts:
			continue  # 武器は、背の高さに入れない
		var box: AABB = (to_self * mesh.global_transform) * mesh.get_aabb()
		low = minf(low, box.position.y)
		high = maxf(high, box.end.y)
	if high <= low:
		return
	var scale_factor := height / (high - low)
	model.scale = Vector3.ONE * scale_factor
	model.position.y = -low * scale_factor
