class_name MagicBolt
extends Node3D
# 魔法の弾 (骸骨の魔法使いが放つ)。まっすぐ飛び、最初に当たったものに当たって、消える。
#   プレイヤーに当たると、ダメージ。回避の最初の間 (受けない間) なら、すり抜けて、飛び続ける
#   壁や地面に当たる、篝火の守り (Bonfire.SAFE_RADIUS) に入る、飛べる時間 (LIFETIME) が過ぎると、消える
#   ほかの敵には、当たらない (すり抜ける)
# 放った時のプレイヤーの場所へ飛ぶ (追いかけない)。横へ動けば、よけられる

signal hit_target(target: Node)

const SPEED := 9.0  # 飛ぶ速さ (m/s)
const DAMAGE := 15.0
const LIFETIME := 2.5  # 飛べる時間 (秒)。SPEED と合わせて、およそ 22 m まで届く
const SIZE := 0.18  # 見た目の大きさ (半径 m)
const COLOR := Color(0.62, 0.35, 1.0)

var direction := Vector3.FORWARD  # 飛ぶ向き (長さ 1)
var caster: Node  # 放った敵 (当たらない。ダメージの出どころ)
var damage := DAMAGE
var speed := SPEED
var _age := 0.0
var _passed: Array[RID] = []  # すり抜けるもの (放った敵、ほかの敵、回避中のプレイヤー)


# from から、to (の場所) へ向けて放つ。弾を、parent に置いて、返す
static func launch(parent: Node, from: Vector3, to: Vector3, source: Node = null) -> MagicBolt:
	var bolt := MagicBolt.new()
	bolt.name = "MagicBolt"
	bolt.caster = source
	var aim := to - from
	bolt.direction = aim.normalized() if aim.length() > 0.01 else Vector3.FORWARD
	parent.add_child(bolt)
	bolt.global_position = from
	return bolt


func _ready() -> void:
	add_to_group("enemy_projectile")
	if caster is CollisionObject3D:
		_passed.append((caster as CollisionObject3D).get_rid())
	var ball := MeshInstance3D.new()
	ball.name = "Ball"
	var sphere := SphereMesh.new()
	sphere.radius = SIZE
	sphere.height = SIZE * 2.0
	var material := StandardMaterial3D.new()
	material.albedo_color = COLOR
	material.emission_enabled = true
	material.emission = COLOR
	material.emission_energy_multiplier = 3.0
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sphere.material = material
	ball.mesh = sphere
	ball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ball)
	var light := OmniLight3D.new()
	light.name = "Glow"
	light.light_color = COLOR
	light.light_energy = 1.5
	light.omni_range = 3.0
	add_child(light)  # 夜でも、飛んでくるのが見える


func _physics_process(delta: float) -> void:
	_age += delta
	if _age >= LIFETIME:
		_vanish()
		return
	var from := global_position
	var to := from + direction * speed * delta
	if Bonfire.blocks_step(get_tree().get_nodes_in_group("bonfire"), from, to):
		_vanish()  # 篝火の守りの中へは、届かない
		return
	var space := get_world_3d().direct_space_state
	for attempt in 4:  # すり抜けるものに当たったら、もう一度、調べる
		var query := PhysicsRayQueryParameters3D.create(from, to)
		query.exclude = _passed
		var found := space.intersect_ray(query)
		if found.is_empty():
			break
		var collider: Object = found.collider
		if collider is Node and (collider as Node).is_in_group("enemy"):
			_passed.append(found.rid)
			continue
		if collider is Node and (collider as Node).is_in_group("player") and collider.has_method("take_damage"):
			if collider.take_damage(damage, caster if is_instance_valid(caster) else self):
				global_position = found.position
				hit_target.emit(collider)
				_vanish()
				return
			_passed.append(found.rid)  # 回避の最初の間は、すり抜ける
			continue
		global_position = found.position  # 当たった所まで進んで、消える
		_vanish()  # 壁、地面など
		return
	global_position = to


func _vanish() -> void:
	set_physics_process(false)
	queue_free()
