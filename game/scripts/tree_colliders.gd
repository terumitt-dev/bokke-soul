class_name TreeColliders
extends Node3D
# 木の幹の当たり判定。木は 5 タイルで 9,000 本ほどあり、全部に当たり判定を付けると重いので、プレイヤーの近くの木にだけ、
# 細い円柱の当たり判定を、使い回しで (数を決めて) 置く。プレイヤーが動くと、近くの木へ、当たり判定を付け替える。
#
# 当たり判定は、層 2 に置く。プレイヤーと敵は、層 2 とぶつかる (幹を通り抜けない)。カメラのアームは、層 1 だけを見るので、
# 幹の後ろでも、カメラが、急に手前へ寄らない (すり抜ける)。魔法の弾の光線は、全ての層を見るので、幹に当たって消える (木が、遮る)

const LAYER_BIT := 2  # 層 2 (ビットの値)
const ACTIVE_RADIUS := 12.0  # この距離 (m、水平) の中の木に、当たり判定を置く。歩く速さ (秒速 8 m 以下) で、1 回の更新の間に、届かない所にある
const POOL_SIZE := 64  # 一度に置く、当たり判定の数の上限 (近い順)
const UPDATE_INTERVAL := 0.1  # 付け替える間隔 (秒)
const CELL := 10.0  # 木を探す格子の大きさ (m)。近くの木だけを、速く見つけるため
const TRUNK_BASE := 0.2  # 幹の当たり判定の半径 = これ + 樹冠の半径 x 次の値 (見た目の幹より、少し太い。引っかかりすぎない太さ)
const TRUNK_PER_CROWN := 0.03

var _target: Node3D
var _cells := {}  # 格子 (Vector2i) → 木の配列 [x, 根元の y, z, 半径, 高さ] (ワールド座標)
var _pool: Array[StaticBody3D] = []
var _timer := 0.0
var tree_count := 0  # 登録した木の数 (テスト用)


func setup(target: Node3D) -> void:
	_target = target
	for i in POOL_SIZE:
		var body := StaticBody3D.new()
		body.collision_layer = LAYER_BIT
		body.collision_mask = 0
		var shape := CollisionShape3D.new()
		shape.shape = CylinderShape3D.new()
		shape.disabled = true
		body.add_child(shape)
		add_child(body)
		_pool.append(body)


# 読み込んだ地形 (森の付いたノード) の木を、登録する。木の位置は、そのノードの位置 (タイルの位置) を足して、ワールド座標にする
func add_tile(world: Node3D) -> void:
	if not world.has_meta(WorldLoader.FOREST_META):
		return
	var forest: Variant = world.get_meta(WorldLoader.FOREST_META)
	if not (forest is Dictionary):
		return
	var offset := world.global_position if world.is_inside_tree() else world.position
	for row: Array in forest.trees:
		var x := offset.x + float(row[0])
		var z := offset.z - float(row[1])
		var key := _cell_of(x, z)
		if not _cells.has(key):
			_cells[key] = []
		_cells[key].append([x, offset.y + float(row[2]) - float(forest.origin_z), z, float(row[4]), float(row[3])])
		tree_count += 1


func _cell_of(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / CELL), floori(z / CELL))


func _process(delta: float) -> void:
	_timer += delta
	if _timer >= UPDATE_INTERVAL:
		_timer = 0.0
		refresh()


# プレイヤーの近くの木 (ACTIVE_RADIUS 以内。近い順に POOL_SIZE 本まで) に、当たり判定を付け替える
func refresh() -> void:
	if not is_instance_valid(_target) or _pool.is_empty():
		return
	var center := _target.global_position
	var near: Array = []
	var reach := ceili(ACTIVE_RADIUS / CELL)
	var home := _cell_of(center.x, center.z)
	for dx in range(-reach, reach + 1):
		for dz in range(-reach, reach + 1):
			for tree: Array in _cells.get(Vector2i(home.x + dx, home.y + dz), []):
				var ox: float = float(tree[0]) - center.x
				var oz: float = float(tree[2]) - center.z
				var distance_squared: float = ox * ox + oz * oz
				if distance_squared <= ACTIVE_RADIUS * ACTIVE_RADIUS:
					near.append([distance_squared, tree])
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for i in _pool.size():
		var body := _pool[i]
		var shape_node := body.get_child(0) as CollisionShape3D
		if i >= near.size():
			shape_node.disabled = true
			continue
		var tree: Array = near[i][1]
		var cylinder := shape_node.shape as CylinderShape3D
		cylinder.radius = TRUNK_BASE + float(tree[3]) * TRUNK_PER_CROWN
		cylinder.height = float(tree[4])
		body.global_position = Vector3(tree[0], tree[1] + cylinder.height * 0.5, tree[2])  # 根元から、木の高さまで
		shape_node.disabled = false


# いま、当たり判定がある木の数 (テスト用)
func active_count() -> int:
	var count := 0
	for body in _pool:
		if not (body.get_child(0) as CollisionShape3D).disabled:
			count += 1
	return count
