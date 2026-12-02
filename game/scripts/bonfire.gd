class_name Bonfire
extends Node3D
# 篝火 = 測量基準点。休むと、ここが復帰地点になる

const REST_OFFSET := Vector3(0.0, 0.05, 1.5)  # 復帰する時に立つ位置の、篝火からのずれ (少し手前)
const FLICKER_SPEED := 9.0
const DAY_ENERGY := 2.0  # 昼の光の強さ
const NIGHT_ENERGY := 6.0  # 夜の光の強さ
const DAY_RANGE := 8.0
const NIGHT_RANGE := 18.0
const SAFE_RADIUS := 8.0  # 篝火の守り (水平の半径 m)。敵は、この中へ入らない。この中にいるプレイヤーは、襲われない

# 篝火の名前の元になる、マップの名前 (例: 寒天林道)。空なら、名前のない篝火
var area_name := ""
# 火が灯っているか (一度でも、ここで休んだか)。休むと灯る。保存から戻す。初めて休む時の知らせを、篝火ごとに決める
var lit := false

var time := 0.0
var darkness := 0.0  # 0 が昼、1 が真っ暗

@onready var light: OmniLight3D = $Light


func _process(delta: float) -> void:
	time += delta
	var base := lerpf(DAY_ENERGY, NIGHT_ENERGY, darkness)
	light.light_energy = base + 0.4 * base / DAY_ENERGY * sin(time * FLICKER_SPEED) * sin(time * 3.7)
	light.omni_range = lerpf(DAY_RANGE, NIGHT_RANGE, darkness)


# 暗さを受け取る (DayNight が、毎フレーム「bonfire」グループへ知らせる)
func set_darkness(value: float) -> void:
	darkness = clampf(value, 0.0, 1.0)


# 画面に出す名前 (例: 寒天林道の篝火)。マップの名前がなければ空
func display_name() -> String:
	return "%sの篝火" % area_name if not area_name.is_empty() else ""


# 復帰する時に立つ位置 (篝火の少し手前)
func rest_position() -> Vector3:
	return global_position + REST_OFFSET


# position が、どれかの篝火の守り (SAFE_RADIUS) の中にあるか。fires は、篝火のノード (グループ "bonfire" など)
static func shelters(fires: Array, position: Vector3) -> bool:
	for fire: Variant in fires:
		if is_instance_valid(fire) and fire is Node3D and _flat_distance((fire as Node3D).global_position, position) < SAFE_RADIUS:
			return true
	return false


# from から to へ動くと、篝火の守りへ入る (守りの中で、篝火へ近づく) か。守りの中から、外へ向かうのは、止めない
static func blocks_step(fires: Array, from: Vector3, to: Vector3) -> bool:
	for fire: Variant in fires:
		if not (is_instance_valid(fire) and fire is Node3D):
			continue
		var center: Vector3 = (fire as Node3D).global_position
		var after := _flat_distance(center, to)
		if after < SAFE_RADIUS and after < _flat_distance(center, from):
			return true
	return false


static func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
