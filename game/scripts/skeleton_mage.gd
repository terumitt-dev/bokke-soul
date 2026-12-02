class_name SkeletonMage
extends Enemy
# 敵 (骸骨の魔法使い)。プレイヤーを見つけたら、魔法が届く所まで近づき、離れた所から、魔法の弾 (MagicBolt) を放つ。
# 近づかれすぎると、下がって、間合いを取る。体は、剣士より弱い。
# 篝火の守りは、剣士と同じ (中へ入らない、中のプレイヤーは追わない、狙わない)。弾も、守りの中へは届かない

const MAGE_MODEL_PATH := "res://assets/characters/kaykit_skeletons/Skeleton_Mage.glb"
const STAFF_PATH := "res://assets/characters/kaykit_skeletons/weapons/Skeleton_Staff.gltf"
const MAGE_MAX_HEALTH := 30.0
const MAGE_DETECT_RANGE := 18.0  # 剣士 (14 m) より遠くから見つける
const MAGE_LOSE_RANGE := 28.0
const CAST_RANGE := 12.0  # この距離に入ると、魔法を放つ
const KEEP_DISTANCE := 5.0  # これより近いと、下がる
const MAGE_SPEED := 2.6
const RETREAT_SPEED := 2.0
const CAST_RELEASE_TIME := 0.7  # 構えてから、弾が出るまで (秒)。構えを見たら、よける
const CAST_TIME := 1.2  # 1 回の魔法の長さ (秒)
const CAST_COOLDOWN := 2.0  # 放ち終わってから、次に放つまで (秒)
const CAST_HEIGHT := 1.3  # 弾が出る高さ (m)
const AIM_HEIGHT := 1.0  # 狙う高さ (プレイヤーの足元から、m)

var last_bolt: MagicBolt  # 最後に放った弾 (テスト用)
var casts := 0  # 放った回数 (テスト用)


func _init() -> void:
	model_path = MAGE_MODEL_PATH
	weapon_path = STAFF_PATH
	max_health = MAGE_MAX_HEALTH
	detect_range = MAGE_DETECT_RANGE
	lose_range = MAGE_LOSE_RANGE
	attack_range = CAST_RANGE / 0.9  # 攻撃は attack_range * 0.9 の中で始まる。CAST_RANGE ちょうどで放つ
	speed = MAGE_SPEED
	attack_hit_time = CAST_RELEASE_TIME
	attack_time = CAST_TIME
	attack_cooldown = CAST_COOLDOWN
	attack_action = "cast"


# 追っている間: 遠ければ近づく。近すぎれば下がる。間合いの中では、止まって、プレイヤーを向く (次の魔法を待つ)
func _chase(to_target: Vector3, distance: float, delta: float) -> void:
	_face(to_target, delta)
	var move := Vector3.ZERO
	if distance > CAST_RANGE:
		move = to_target.normalized() * speed
	elif distance < KEEP_DISTANCE:
		move = -to_target.normalized() * RETREAT_SPEED
	velocity.x = move.x
	velocity.z = move.z
	character.play_state("idle" if move == Vector3.ZERO else ("walk" if distance < KEEP_DISTANCE else "run"))


# 弾を放つ (構えてから CAST_RELEASE_TIME 後)。その時のプレイヤーの場所へ、まっすぐ。篝火の守りの中のプレイヤーは、狙わない
func _strike(target: Node3D) -> void:
	if target == null or not is_instance_valid(target) or _sheltered(target):
		return
	# 弾は、体の中 (胸の高さ) から放つ。弾は、そこから当たりを調べるので、体のすぐ前に壁があれば、そこで消える (壁を抜けない)
	var from := global_position + Vector3(0.0, CAST_HEIGHT, 0.0)
	var to := target.global_position + Vector3(0.0, AIM_HEIGHT, 0.0)
	last_bolt = MagicBolt.launch(get_parent(), from, to, self)
	casts += 1
