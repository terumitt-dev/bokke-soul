extends SceneTree

# 実行: godot --headless --path game --script res://tests/mage_test.gd
# 骸骨の魔法使い (SkeletonMage) と、魔法の弾 (MagicBolt) を確かめる: モデルと杖、体力、剣士より遠くから見つける、
# 魔法が届く所まで近づいて止まる、離れた所から弾を放つ (ダメージは 1 発ずつ決まった量)、近すぎると下がる、
# 弾は、横へ動けばよけられる、回避の最初の間はすり抜ける、壁で消える (目の前の壁も抜けない)、ほかの敵はすり抜ける、
# 篝火の守り (守りの中のプレイヤーは狙わない、弾は守りの中へ届かない)

var failures: Array[String] = []


func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures.append(label)


func _frames(count: int) -> void:
	for i in count:
		await physics_frame


# condition が true になるまで待つ (seconds 秒まで)。なったら true
func _until(condition: Callable, seconds: float) -> bool:
	var limit := Time.get_ticks_msec() + seconds * 1000.0
	while Time.get_ticks_msec() < limit:
		if condition.call():
			return true
		await physics_frame
	return condition.call()


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _bolts() -> Array:
	return get_nodes_in_group("enemy_projectile").filter(func(b: Node) -> bool: return is_instance_valid(b) and not b.is_queued_for_deletion())


func _initialize() -> void:
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var player: CharacterBody3D = scene.get_node("Player")
	await _frames(60)
	var combat: PlayerCombat = player.combat
	# main の篝火は、プレイヤーのすぐ近くにある。その守りは、ここでは外す (守りは、あとで確かめる)
	for main_fire in get_nodes_in_group("bonfire"):
		main_fire.remove_from_group("bonfire")
	var home := player.global_position  # プレイヤーの立つ場所 (床の上。西に 20 m 近く、何もない)

	# モデルと杖、体力
	var mage := SkeletonMage.new()
	scene.add_child(mage)
	mage.global_position = home + Vector3(-19.0, 0.0, 0.0)  # 見つける範囲 (18 m) の外
	mage.spawn_position = mage.global_position
	await _frames(40)
	check(mage is Enemy and mage.is_in_group("hurtbox") and mage.is_in_group("enemy"), "魔法使いは、敵 (当てられる)")
	check(mage.character.model != null and mage.character.animation_player != null, "魔法使いの、骸骨のモデルと、動きを読み込める")
	check(mage.character.animation_player != null and mage.character.animation_player.has_animation(CharacterModel.ANIMATIONS["cast"]), "魔法を放つ動き (Spellcast_Shoot) がある")
	check(mage.character.weapon != null and mage.character.weapon.get_parent().name == "WeaponSlot", "魔法使いは、右手の骨に、杖を持っている")
	check(is_equal_approx(mage.health, SkeletonMage.MAGE_MAX_HEALTH) and SkeletonMage.MAGE_MAX_HEALTH < Enemy.MAX_HEALTH, "魔法使いの体力は %.0f (剣士の %.0f より弱い)" % [mage.health, Enemy.MAX_HEALTH])

	# 剣士 (14 m) より遠く (15 m) でも、見つける。魔法が届く所 (12 m) まで近づいて、止まる
	mage.global_position = home + Vector3(-15.0, 0.0, 0.0)
	mage.spawn_position = mage.global_position
	await create_timer(0.5).timeout
	check(mage.state != Enemy.State.IDLE, "15 m (剣士なら見つけない距離) で、プレイヤーを見つける")
	var cast: bool = await _until(func() -> bool: return is_instance_valid(mage.last_bolt), 4.0)
	var gap := _flat(mage.global_position, player.global_position)
	check(cast and gap > SkeletonMage.CAST_RANGE - 0.6 and gap <= 15.0, "近づきすぎず、魔法が届く所 (%.0f m) から、弾を放つ (%.1f m)" % [SkeletonMage.CAST_RANGE, gap])
	var hit: bool = await _until(func() -> bool: return combat.health < PlayerCombat.MAX_HEALTH, 3.0)
	check(hit and is_equal_approx(combat.health, PlayerCombat.MAX_HEALTH - MagicBolt.DAMAGE), "弾が当たると、プレイヤーにダメージ (体力 %.0f。1 発 %.0f)" % [combat.health, MagicBolt.DAMAGE])
	check(_flat(mage.global_position, player.global_position) > SkeletonMage.CAST_RANGE - 0.6, "放ったあとも、近づいてこない (%.1f m)" % _flat(mage.global_position, player.global_position))

	# 近すぎると、下がる (次の魔法を待つ間)
	mage._cooldown = 10.0
	mage.global_position = home + Vector3(-3.0, 0.0, 0.0)
	mage.state = Enemy.State.CHASE
	await create_timer(1.5).timeout
	check(_flat(mage.global_position, player.global_position) > 3.0 + 1.5, "近すぎる (3 m) と、下がって、間合いを取る (%.1f m)" % _flat(mage.global_position, player.global_position))
	mage.queue_free()
	for bolt in _bolts():
		bolt.queue_free()
	await _frames(2)

	# 弾: 放った時の場所へ、まっすぐ飛ぶ。横へ動けば、よけられる。壁 (東の壁、x = 8) で消える
	combat.revive()
	var aim := player.global_position + Vector3(0.0, SkeletonMage.AIM_HEIGHT, 0.0)
	var bolt := MagicBolt.launch(scene, aim + Vector3(-9.0, 0.3, 0.0), aim)
	await create_timer(0.3).timeout
	player.global_position += Vector3(0.0, 0.0, 1.5)  # 横へよける
	await create_timer(1.8).timeout  # 弾は、およそ 1.8 秒で、東の壁 (16.5 m 先) に着く
	check(is_equal_approx(combat.health, PlayerCombat.MAX_HEALTH), "弾は、追いかけてこない。横へ動けば、よけられる")
	check(not is_instance_valid(bolt), "よけた弾は、壁に当たって、消える")
	player.global_position -= Vector3(0.0, 0.0, 1.5)
	await _frames(5)

	# 回避の最初の間 (受けない間) は、すり抜ける
	combat.revive()
	aim = player.global_position + Vector3(0.0, SkeletonMage.AIM_HEIGHT, 0.0)
	bolt = MagicBolt.launch(scene, aim + Vector3(-6.0, 0.0, 0.0), aim)
	combat._invulnerable_left = 5.0  # 回避の、受けない間を、長くする (弾が通り過ぎるまで)
	await create_timer(1.0).timeout
	check(is_equal_approx(combat.health, PlayerCombat.MAX_HEALTH) and (not is_instance_valid(bolt) or bolt.global_position.x > player.global_position.x), "回避の最初の間は、弾が、すり抜ける")
	combat._invulnerable_left = 0.0
	await create_timer(1.0).timeout

	# ほかの敵は、すり抜けて、プレイヤーに当たる
	combat.revive()
	var ally := StaticBody3D.new()
	ally.add_to_group("enemy")
	var box := CollisionShape3D.new()
	box.shape = BoxShape3D.new()
	(box.shape as BoxShape3D).size = Vector3(1.0, 2.0, 1.0)
	ally.add_child(box)
	scene.add_child(ally)
	ally.global_position = player.global_position + Vector3(-3.0, 1.0, 0.0)
	await _frames(2)
	aim = player.global_position + Vector3(0.0, SkeletonMage.AIM_HEIGHT, 0.0)
	bolt = MagicBolt.launch(scene, aim + Vector3(-7.0, 0.0, 0.0), aim)
	await create_timer(1.2).timeout
	check(is_equal_approx(combat.health, PlayerCombat.MAX_HEALTH - MagicBolt.DAMAGE) and not is_instance_valid(bolt), "ほかの敵はすり抜け、プレイヤーに当たって、消える (体力 %.0f)" % combat.health)
	ally.queue_free()

	# 壁のすぐ後ろの魔法使い: 弾は、体の中から放つので、目の前の壁を抜けない (北の壁、z = -8.5〜-7.5)
	combat.revive()
	player.global_position = Vector3(0.0, 0.05, -3.0)
	var walled := SkeletonMage.new()
	scene.add_child(walled)
	walled.global_position = Vector3(0.0, 0.05, -8.95)  # 壁の北側に、くっついて立つ (プレイヤーから 6 m)
	walled.spawn_position = walled.global_position
	var walled_cast: bool = await _until(func() -> bool: return walled.casts > 0, 3.0)
	await create_timer(1.0).timeout
	check(walled_cast and is_equal_approx(combat.health, PlayerCombat.MAX_HEALTH), "壁のすぐ後ろから放った弾は、壁を抜けない (放った %d 回、体力 %.0f)" % [walled.casts, combat.health])
	walled.queue_free()
	player.global_position = home
	await _frames(5)

	# 篝火の守り: 弾は、守りの中へ届かない。守りの中のプレイヤーは、狙わない
	combat.revive()
	var shelter: Node3D = load("res://scenes/bonfire.tscn").instantiate()
	scene.add_child(shelter)
	shelter.global_position = player.global_position + Vector3(1.0, -0.05, 0.0)  # プレイヤーは、篝火から 1 m
	await _frames(2)
	aim = player.global_position + Vector3(0.0, SkeletonMage.AIM_HEIGHT, 0.0)
	bolt = MagicBolt.launch(scene, aim + Vector3(-14.0, 0.0, 0.0), aim)
	await create_timer(1.6).timeout
	check(is_equal_approx(combat.health, PlayerCombat.MAX_HEALTH) and not is_instance_valid(bolt), "弾は、篝火の守りの中へは届かず、消える")
	var mage2 := SkeletonMage.new()
	scene.add_child(mage2)
	mage2.global_position = home + Vector3(-14.0, 0.0, 0.0)  # 見つける範囲の中。守りの外 (篝火から 15 m)
	mage2.spawn_position = mage2.global_position
	await create_timer(2.5).timeout
	check(mage2.state == Enemy.State.IDLE and not is_instance_valid(mage2.last_bolt) and is_equal_approx(combat.health, PlayerCombat.MAX_HEALTH), "篝火の守りの中のプレイヤーは、狙ってこない")
	# 守りの縁のプレイヤー (守りの外) は狙うが、魔法使いは、守りの中へ入らない
	shelter.global_position = player.global_position + Vector3(-9.0, -0.05, 0.0)  # プレイヤーは、篝火から 9 m (守りの外)
	mage2._cooldown = 10.0  # 近づく動きだけを見る
	mage2.global_position = home + Vector3(-16.0, 0.0, 6.0)
	mage2.spawn_position = mage2.global_position
	mage2.state = Enemy.State.IDLE
	await create_timer(2.5).timeout
	check(_flat(mage2.global_position, shelter.global_position) >= Bonfire.SAFE_RADIUS - 0.05, "魔法使いも、篝火の守りの中へは入らない (篝火から %.1f m)" % _flat(mage2.global_position, shelter.global_position))

	# 当てられる: 体力が減り、倒れて消える。立て直すと、体力が戻る
	mage2.take_damage(10.0, player)
	check(is_equal_approx(mage2.health, SkeletonMage.MAGE_MAX_HEALTH - 10.0), "当てられると、体力が減る (体力 %.0f)" % mage2.health)
	mage2.reset()
	check(is_equal_approx(mage2.health, SkeletonMage.MAGE_MAX_HEALTH), "立て直すと、体力は、魔法使いの満タン (%.0f) に戻る" % mage2.health)
	mage2.take_damage(100.0, player)
	check(mage2.state == Enemy.State.DEAD, "体力がなくなると、倒れる")
	scene.queue_free()
	await process_frame
	quit(1 if failures.size() > 0 else 0)
