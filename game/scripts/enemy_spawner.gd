class_name EnemySpawner
extends Node
# 夜に、プレイヤーの周りへ湧く敵。置いた巣 (配置のデータ) とは別に、夜が、危険な時間になる。
#   - 夜 (太陽が地平線の下) だけ湧く。昼になる、または、プレイヤーから遠く離れると、戦っていない敵は消える
#   - プレイヤーの周り (MIN_DISTANCE〜MAX_DISTANCE m) の、地面の上へ湧く。篝火の守りの中、ほかの敵の近くには、湧かない
#   - 同時にいる数に、上限がある (MAX_ALIVE)。間隔 (INTERVAL 秒) を置いて、1 体ずつ湧く
#   - 湧いた敵は、遠くからでも、プレイヤーを探して来る (見つける距離が、広い)。篝火の守りの中へは、入れない
# 倒れている間、位置を取り直している間、場面を移っている間、配置の編集中は、湧かない

const MAX_ALIVE := 3  # 同時にいる、湧いた敵の数の上限
const INTERVAL := 10.0  # 湧く間隔 (秒)。夜の圧が、じわじわ高まる (戦わないと、数十秒で、倒れる強さ)
const MIN_DISTANCE := 20.0  # プレイヤーから、これ以上離れた所に湧く (目の前には、湧かない)
const MAX_DISTANCE := 32.0
const DESPAWN_DISTANCE := 70.0  # これより離れた、戦っていない敵は、消える
const SPACING := 5.0  # ほかの敵から、これ以上離れた所に湧く
const HUNT_DETECT_RANGE := 30.0  # 湧いた敵が、プレイヤーを見つける距離 (剣士の 14 m より、ずっと広い)
const HUNT_LOSE_RANGE := 60.0
const MAGE_RATIO := 0.3  # 湧く敵のうち、魔法使いの割合 (残りは、剣士)
const ATTEMPTS := 12  # 湧く場所を探す回数 (地面がない、守りの中、などは、やり直す)
const GROUND_RAY := 200.0  # 地面を探す光線の長さ (上へ 100 m、下へ 100 m)

var rng := RandomNumberGenerator.new()  # テストで、種を固定する
var enabled := true  # false の間は、湧かない (テストで、勝手に湧かないように。設定で切る時にも使える)
var alive: Array[Node3D] = []  # 湧いて、まだ消えていない敵

var _world: Node
var _player: CharacterBody3D
var _timer := 0.0
var _serial := 0  # 湧いた敵の通し番号 (名前が重ならないように)


func setup(world: Node, player: CharacterBody3D) -> void:
	_world = world
	_player = player
	rng.randomize()


func _process(delta: float) -> void:
	if not enabled:
		return
	_timer += delta
	if _timer >= INTERVAL:
		_timer = 0.0
		tick()


# 1 回分の確認: 片付ける。夜で、条件が合えば、1 体湧く。湧いた敵を返す (湧かなければ null)
func tick() -> Node3D:
	_prune()
	if not _may_spawn():
		return null
	if _count_alive() >= MAX_ALIVE:
		return null
	var spot: Variant = pick_spot()
	if spot == null:
		return null
	return spawn_at(spot)


# いま、湧いてよい状況か (夜で、プレイヤーが、戦える状態)
func _may_spawn() -> bool:
	if not _world.is_night() or _world.editing or _world._traveling:
		return false
	return not (_player.dead or _player.rescanning or _player.input_blocked)


# 片付ける: 消えたものを外す。昼になった、または、遠く離れた敵は、戦っていなければ、消す
func _prune() -> void:
	var night: bool = _world.is_night()
	for i in range(alive.size() - 1, -1, -1):
		var node := alive[i]
		if not is_instance_valid(node) or node.is_queued_for_deletion():
			alive.remove_at(i)
			continue
		var distance := Vector2(node.global_position.x - _player.global_position.x, node.global_position.z - _player.global_position.z).length()
		if (not night or distance > DESPAWN_DISTANCE) and _calm(node):
			node.queue_free()
			alive.remove_at(i)


# 戦っていない (待っている) か。戦っている途中、倒れている途中の敵は、消さない
func _calm(node: Node) -> bool:
	return not (node is Enemy) or (node as Enemy).state == Enemy.State.IDLE


func _count_alive() -> int:
	var count := 0
	for node in alive:
		if is_instance_valid(node) and not (node is Enemy and (node as Enemy).state == Enemy.State.DEAD):
			count += 1
	return count


# 湧く場所を探す。プレイヤーの周りの輪の上で、地面があり、篝火の守りの外で、ほかの敵から離れた所。なければ null
func pick_spot() -> Variant:
	var center := _player.global_position
	for attempt in ATTEMPTS:
		var angle := rng.randf_range(0.0, TAU)
		var distance := rng.randf_range(MIN_DISTANCE, MAX_DISTANCE)
		var spot := center + Vector3(cos(angle) * distance, 0.0, sin(angle) * distance)
		if _world.tile_at(spot).is_empty():
			continue  # 世界の外
		var ground: Variant = _ground_at(spot.x, spot.z, center.y)
		if ground == null:
			continue
		spot.y = ground
		if _world.shelters(spot) or _near_enemy(spot):
			continue
		return spot
	return null


# (x, z) の地面の高さ。上から、下へ、光線を打って探す (地形の当たり判定だけ。層 1 の、動かない物)。なければ null
func _ground_at(x: float, z: float, around_y: float) -> Variant:
	var space := (_world as Node3D).get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(Vector3(x, around_y + GROUND_RAY * 0.5, z), Vector3(x, around_y - GROUND_RAY * 0.5, z), 1)
	var hit := space.intersect_ray(query)
	if hit.is_empty() or not (hit.collider is StaticBody3D):
		return null
	return float(hit.position.y)


func _near_enemy(spot: Vector3) -> bool:
	for node: Node in get_tree().get_nodes_in_group("enemy"):
		if node is Node3D and Vector2((node as Node3D).global_position.x - spot.x, (node as Node3D).global_position.z - spot.z).length() < SPACING:
			return true
	return false


# spot に、敵を 1 体湧かせる。種類は、割合で決める。プレイヤーを探して来る
func spawn_at(spot: Vector3) -> Node3D:
	var type := "skeleton_mage" if rng.randf() < MAGE_RATIO else "skeleton"
	var spec: Dictionary = Placements.TYPES[type]
	var enemy: Enemy = spec.create.call()
	_serial += 1
	enemy.name = "Wandering_%d" % _serial
	enemy.detect_range = HUNT_DETECT_RANGE
	enemy.lose_range = HUNT_LOSE_RANGE
	_world.add_child(enemy)
	enemy.global_position = spot + Vector3(0.0, float(spec.lift), 0.0)
	enemy.spawn_position = enemy.global_position  # 見失ったら、ここへ戻る
	enemy.add_to_group("wandering")
	alive.append(enemy)
	return enemy
