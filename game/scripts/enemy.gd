class_name Enemy
extends CharacterBody3D
# 敵 (骸骨)。プレイヤーを見つけたら、近づき、近づいたら剣を振る。倒すと、消える。
# 的と同じ、take_damage を持つ (グループ "hurtbox")。見た目は、CharacterModel (骸骨のモデルと、剣)。
# いまは、1 種類の攻撃だけ。見つける範囲は、距離だけ (壁越しでも見つける。視線の判定は、あとで足す)
# 篝火の守り (Bonfire.SAFE_RADIUS) の中へは入らない。守りの中のプレイヤーは、追わず、攻撃も当たらない。
# 追うのをやめたら、最初の場所へ歩いて戻る
# 種類ごとの違い (見た目、体力、範囲、速さ、攻撃の時間) は、下の var で持つ。既定は、骸骨の剣士 (定数)。
# ほかの種類 (SkeletonMage など) は、_init で、var を変え、_chase (追う動き) と _strike (攻撃が出る瞬間) を差し替える

signal damaged(amount: float)
signal defeated

enum State { IDLE, CHASE, ATTACK, STAGGER, DEAD }

const MODEL_PATH := "res://assets/characters/kaykit_skeletons/Skeleton_Minion.glb"
const WEAPON_PATH := "res://assets/characters/kaykit_skeletons/weapons/Skeleton_Blade.gltf"
const WEAPON_SLOT := "handslot.r"  # 骸骨の骨の名前
const MAX_HEALTH := 40.0
const DETECT_RANGE := 14.0  # この距離に入ると、プレイヤーを見つける
const LOSE_RANGE := 24.0  # これより離れると、見失う
const ATTACK_RANGE := 1.9  # この距離で、振る
const SPEED := 3.4
const TURN_SPEED := 8.0
const ATTACK_DAMAGE := 12.0
const ATTACK_HIT_TIME := 0.5  # 振り始めてから、当たるまで (秒)。この間に、回避できる
const ATTACK_TIME := 1.0  # 1 回の攻撃の長さ (秒)
const ATTACK_COOLDOWN := 1.0  # 振り終わってから、次に振るまで (秒)
const STAGGER_TIME := 0.5  # ひるむ時間 (秒)
const KNOCKBACK := 3.0  # 当てられた時に、押される速さ (m/s)
const VANISH_SECONDS := 1.2  # 倒れてから、消えるまで (秒)
const HOME_STOP := 0.5  # 戻る場所に、これより近ければ、戻り終えた (m)

# 種類ごとの設定 (既定は、骸骨の剣士)
var model_path := MODEL_PATH
var weapon_path := WEAPON_PATH
var max_health := MAX_HEALTH
var detect_range := DETECT_RANGE
var lose_range := LOSE_RANGE
var attack_range := ATTACK_RANGE  # この距離に入ると、攻撃する
var speed := SPEED
var attack_hit_time := ATTACK_HIT_TIME
var attack_time := ATTACK_TIME
var attack_cooldown := ATTACK_COOLDOWN
var attack_action := "attack_2"  # 攻撃の動き (CharacterModel.ANIMATIONS の名前)
var null_amount := 0.0  # 未観測 (NULL) の度合い (0〜1)。0 は、ふつうの見た目。0 より大きいと、局所的な欠損と点群化が出る (NullLook)

var health := MAX_HEALTH
var state := State.IDLE
var spawn_position := Vector3.ZERO  # 最初にいた場所 (追うのをやめたら、ここへ歩いて戻る。立て直しの場所)

var character: CharacterModel
var _target: Node3D
var _timer := 0.0
var _cooldown := 0.0
var _hit_done := false
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")


func _ready() -> void:
	collision_mask |= TreeColliders.LAYER_BIT  # 木の幹 (層 2) に、ぶつかる
	add_to_group("hurtbox")
	add_to_group("enemy")
	health = max_health
	spawn_position = global_position
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.7
	shape.shape = capsule
	shape.position = Vector3(0.0, 0.85, 0.0)
	add_child(shape)
	var body := Node3D.new()
	body.name = "Model"
	add_child(body)
	character = CharacterModel.new()
	character.name = "Character"
	character.model_path = model_path
	character.weapon_path = weapon_path
	character.weapon_slot = WEAPON_SLOT
	character.height = 1.7
	character.weapon_parts = []
	body.add_child(character)
	character.load_model()
	if null_amount > 0.0:
		NullLook.apply(body, null_amount, float(get_instance_id() % 97))  # 個体ごとに、穴の場所をずらす


# 見つける相手 (プレイヤー)。グループ "player" の、最初のもの
func _find_target() -> Node3D:
	if is_instance_valid(_target):
		return _target
	_target = get_tree().get_first_node_in_group("player")
	return _target


func _physics_process(delta: float) -> void:
	if state == State.DEAD:
		return
	_cooldown = maxf(_cooldown - delta, 0.0)
	if not is_on_floor():
		velocity.y -= _gravity * delta
	var target := _find_target()
	var to_target := Vector3.ZERO
	var distance := INF
	var target_alive: bool = target != null and not (target.get("combat") != null and target.combat.is_dead())
	if target != null:
		to_target = target.global_position - global_position
		to_target.y = 0.0
		distance = to_target.length()
	match state:
		State.IDLE:
			if target_alive and distance < detect_range and not _sheltered(target):
				state = State.CHASE
			else:
				_go_home(delta)
		State.CHASE:
			if not target_alive or distance > lose_range or _sheltered(target):
				state = State.IDLE
			elif distance <= attack_range * 0.9 and _cooldown <= 0.0:
				_start_attack(to_target)
			else:
				_chase(to_target, distance, delta)
		State.ATTACK:
			_stop(delta)
			_timer += delta
			if not _hit_done and _timer >= attack_hit_time:
				_hit_done = true
				_strike(target)
			if _timer >= attack_time:
				_cooldown = attack_cooldown
				state = State.CHASE
		State.STAGGER:
			velocity.x = move_toward(velocity.x, 0.0, KNOCKBACK * 4.0 * delta)
			velocity.z = move_toward(velocity.z, 0.0, KNOCKBACK * 4.0 * delta)
			_timer += delta
			if _timer >= STAGGER_TIME:
				state = State.CHASE
	_keep_out_of_bonfires(delta)
	move_and_slide()


# 追っている間の動き (攻撃の間合いの外、または、次の攻撃を待つ間)。剣士は、近づく。近すぎる時は、止まって向く
func _chase(to_target: Vector3, distance: float, delta: float) -> void:
	_face(to_target, delta)
	var move := to_target.normalized() * speed if distance > attack_range * 0.7 else Vector3.ZERO
	velocity.x = move.x
	velocity.z = move.z
	character.play_state("run" if distance > attack_range * 0.7 else "idle")


# 篝火の守りの中にいるか (守りの中のプレイヤーは、追わない、当たらない)
func _sheltered(target: Node3D) -> bool:
	return Bonfire.shelters(get_tree().get_nodes_in_group("bonfire"), target.global_position)


# 最初の場所へ、歩いて戻る。着いたら、止まって、待つ
func _go_home(delta: float) -> void:
	var home := spawn_position - global_position
	home.y = 0.0
	if home.length() <= HOME_STOP:
		_stop(delta)
		character.play_state("idle")
		return
	_face(home, delta)
	var move := home.normalized() * speed
	velocity.x = move.x
	velocity.z = move.z
	character.play_state("run")


# このフレームの動きで、篝火の守りへ入るなら、水平に止まる (守りの縁で、待つ)
func _keep_out_of_bonfires(delta: float) -> void:
	var step := Vector3(velocity.x, 0.0, velocity.z) * delta
	if step.length() < 0.0001:
		return
	if Bonfire.blocks_step(get_tree().get_nodes_in_group("bonfire"), global_position, global_position + step):
		velocity.x = 0.0
		velocity.z = 0.0


# ダメージを受ける。倒れている間は、受けない (false)。体力がなくなると、倒れて、消える。当てられたら、ひるんで、押される
func take_damage(amount: float, source: Node = null) -> bool:
	if state == State.DEAD:
		return false
	health = maxf(health - amount, 0.0)
	damaged.emit(amount)
	DamageNumber.spawn(self, amount, 2.0)
	if health <= 0.0:
		_die()
		return true
	if source is Node3D:
		var away: Vector3 = global_position - (source as Node3D).global_position
		away.y = 0.0
		if away.length() > 0.01:
			velocity.x = away.normalized().x * KNOCKBACK
			velocity.z = away.normalized().z * KNOCKBACK
		_target = source
	state = State.STAGGER
	_timer = 0.0
	character.play_action("hit")
	return true


# 最初の場所で、体力を満タンにして、立て直す (プレイヤーが休んだ、復活した時)
func reset() -> void:
	if state == State.DEAD:
		return
	health = max_health
	state = State.IDLE
	velocity = Vector3.ZERO
	global_position = spawn_position
	_cooldown = 0.0


func _start_attack(to_target: Vector3) -> void:
	state = State.ATTACK
	_timer = 0.0
	_hit_done = false
	_face(to_target, 1.0)
	var clip: String = CharacterModel.ANIMATIONS[attack_action]
	var rate := 1.0
	if character.animation_player != null and character.animation_player.has_animation(clip):
		rate = character.animation_player.get_animation(clip).length / attack_time  # 攻撃の時間 (attack_time) に合わせる
	character.play_action(attack_action, rate)


# 振る: 近く (少し余裕のある範囲) の、前にいるプレイヤーに、ダメージを与える。回避の最初の間は、受けられない
func _strike(target: Node3D) -> void:
	if target == null or not target.has_method("take_damage") or _sheltered(target):
		return  # 篝火の守りの中には、当たらない
	var offset := target.global_position - global_position
	var flat := Vector3(offset.x, 0.0, offset.z)
	var facing := facing_direction()
	if flat.length() <= ATTACK_RANGE + 0.5 and absf(offset.y) < 2.0 and (flat.length() < 0.05 or facing.angle_to(flat.normalized()) < deg_to_rad(80.0)):
		target.take_damage(ATTACK_DAMAGE, self)


func _die() -> void:
	state = State.DEAD
	velocity = Vector3.ZERO
	character.end_action()
	character.play_action("death")
	defeated.emit()
	for child in get_children():
		if child is CollisionShape3D:
			child.disabled = true  # 倒れたら、通り抜けられる (邪魔にならない)
	remove_from_group("hurtbox")
	var tween := create_tween()
	tween.tween_interval(VANISH_SECONDS)
	tween.tween_property(self, "scale", Vector3.ONE * 0.01, 0.4)
	tween.tween_callback(queue_free)


func _stop(delta: float) -> void:
	velocity.x = move_toward(velocity.x, 0.0, speed * 6.0 * delta)
	velocity.z = move_toward(velocity.z, 0.0, speed * 6.0 * delta)


# いま向いている、水平の向き (長さ 1)
func facing_direction() -> Vector3:
	return Basis(Vector3.UP, $Model.rotation.y) * Vector3(0.0, 0.0, -1.0)


# 体を、to の水平の向きへ、少しずつ向ける (正面は、-Z)
func _face(to: Vector3, delta: float) -> void:
	if to.length() < 0.05:
		return
	var yaw := atan2(-to.x, -to.z)
	$Model.rotation.y = lerp_angle($Model.rotation.y, yaw, clampf(TURN_SPEED * delta, 0.0, 1.0))
