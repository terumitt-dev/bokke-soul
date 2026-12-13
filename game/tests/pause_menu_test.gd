extends SceneTree

# 実行: godot --headless --path game --script res://tests/pause_menu_test.gd
# ポーズメニューを確かめる: 開く (ゲームが止まる)、再開、選ぶ、Esc / Start / 取り消しで再開、
# 世界での扱い (開けない時、マウスの戻し、保存してからタイトルへ・終了、保存に失敗した時の警告)

var failures: Array[String] = []
const DIR := "user://pause_menu_test"


func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures.append(label)


func _action(name: String) -> InputEventAction:
	var event := InputEventAction.new()
	event.action = name
	event.pressed = true
	return event


func _frames(count: int) -> void:
	for i in count:
		await physics_frame


func _start(save := false) -> Node:
	var scene: Node = load("res://scenes/world_local.tscn").instantiate()
	var settings := GameSettings.new()
	settings.weather_enabled = false
	settings.time_mode = "fixed"
	settings.fixed_hour = 12.0
	scene.get_node("DayNight").settings = settings
	var world := scene.get_node("World")
	world.world_path = "res://assets/sample_world.glb"
	world.save_enabled = save
	world.auto_change_scene = false
	world.auto_quit = false
	world.placements_directory = ProjectSettings.globalize_path(DIR + "/none")
	root.add_child(scene)
	return scene


func _initialize() -> void:
	InputActions.ensure()

	# 部品だけ: 開く、再開、選ぶ
	var menu := PauseMenu.new()
	root.add_child(menu)
	await process_frame
	var events := {"resumed": 0, "title": 0, "quit": 0}
	menu.resumed.connect(func() -> void: events.resumed += 1)
	menu.title_chosen.connect(func() -> void: events.title += 1)
	menu.quit_chosen.connect(func() -> void: events.quit += 1)
	check(menu.buttons.size() == 3 and menu.buttons[0].text == "再開" and menu.buttons[1].text == "タイトルへ戻る" and menu.buttons[2].text == "終了する", "「再開」「タイトルへ戻る」「終了する」が並ぶ")
	check(not menu.visible and not menu.is_open and not paused, "始めは、閉じている (ゲームは、止まっていない)")
	check(menu.process_mode == Node.PROCESS_MODE_ALWAYS, "ゲームが止まっている間も、動く")
	menu.open()
	menu.open()
	check(menu.is_open and menu.visible and paused, "開くと、メニューが出て、ゲームが止まる (2 回開いても、同じ)")
	check(menu.buttons[0].has_focus(), "先頭の「再開」を選んだ状態で開く (十字キーとボタンで、すぐ選べる)")
	menu.buttons[1].pressed.emit()
	menu.buttons[2].pressed.emit()
	check(events.title == 1 and events.quit == 1 and menu.is_open and paused, "「タイトルへ戻る」「終了する」を選んだことが伝わる。メニューは、ゲームが止まったまま (保存してから離れるのは、呼ぶ側)")
	menu.show_message("セーブに失敗しました")
	check(menu.message.visible and menu.message.text == "セーブに失敗しました", "知らせを出せる")
	menu.buttons[0].pressed.emit()
	check(not menu.is_open and not menu.visible and not paused and events.resumed == 1, "「再開」で、閉じて、ゲームが動く")
	menu.resume()
	check(events.resumed == 1, "閉じている時の再開は、何もしない")
	for name in ["pause", "ui_cancel"]:
		menu.open()
		menu._unhandled_input(_action(name))
		check(not menu.is_open and not paused, "%s (Esc / Start、取り消し) で、再開する" % name)
	menu._unhandled_input(_action("pause"))
	check(events.resumed == 3, "閉じている時の Esc は、何もしない")
	menu.queue_free()
	await process_frame

	# 世界で: プレイヤーのポーズの操作 → メニュー。開けない時は、開かない
	var scene := _start()
	await _frames(40)
	var world: Node = scene.get_node("World")
	var player: CharacterBody3D = scene.get_node("Player")
	var world_menu: PauseMenu = world.pause_menu
	check(world_menu != null and not world_menu.is_open, "世界に、ポーズメニューがある")
	player.mouse_captured = true
	player._input(_action("pause"))
	check(world_menu.is_open and paused and not player.mouse_captured, "ポーズの操作 (Esc、Start) で、メニューが開き、ゲームが止まり、マウスが外れる")
	world_menu.resume()
	check(not paused and player.mouse_captured, "再開すると、ゲームが動き、マウスが戻る (握っていた時)")
	player.mouse_captured = false
	player._input(_action("pause"))
	world_menu.resume()
	check(not player.mouse_captured, "マウスを握っていなかった時は、再開しても、握らない")

	player.dead = true
	player._input(_action("pause"))
	check(not world_menu.is_open, "倒れている間は、開かない")
	player.dead = false
	player.input_blocked = true
	player._input(_action("pause"))
	check(not world_menu.is_open, "一覧などを開いている間 (操作を止めている間) は、開かない (Esc は、一覧が受け取る)")
	player.input_blocked = false
	world._traveling = true
	world._on_pause_requested()
	check(not world_menu.is_open, "場面を移っている間は、開かない")
	world._traveling = false
	world.editing = true
	world._on_pause_requested()
	check(not world_menu.is_open, "配置を編集している間は、開かない")
	world.editing = false

	# 離れる: 保存しないモード (テスト) では、そのまま離れる。ゲームの止まりは、解く
	world._on_pause_requested()
	check(world_menu.is_open and paused, "(準備) 開いた")
	world_menu.title_chosen.emit()
	check(not paused and not world_menu.is_open and not world_menu.visible, "「タイトルへ戻る」で、メニューを閉じて、ゲームの止まりを解く (場面の切り替えは、このテストでは、しない)")
	world._on_pause_requested()
	world_menu.quit_chosen.emit()
	check(not paused, "「終了する」で、ゲームの止まりを解く (終了は、このテストでは、しない)")
	world_menu.resume()
	scene.queue_free()
	await process_frame

	# 保存してから離れる。保存に失敗したら、一度だけ警告して、離れない。もう一度選べば、離れる
	SaveGame.directory = ProjectSettings.globalize_path(DIR + "/saves")
	SaveGame.allow_headless = true
	SaveGame.delete()
	var saving := _start(true)
	await _frames(40)
	var save_world: Node = saving.get_node("World")
	var save_menu: PauseMenu = save_world.pause_menu
	save_world._on_pause_requested()
	save_menu.quit_chosen.emit()
	check(not paused and SaveGame.has_any(), "保存できる時は、保存して、離れる (セーブが書かれる)")
	SaveGame.delete()
	save_world._leave_warned = false
	save_world._on_pause_requested()
	SaveGame.fail_writes = true
	save_menu.title_chosen.emit()
	check(paused and save_menu.message.visible and save_world._leave_warned, "保存に失敗したら、離れずに、警告を出す (ゲームは、止まったまま)")
	save_menu.title_chosen.emit()
	check(not paused, "もう一度選ぶと、保存しなくても、離れる (閉じられなくなることはない)")
	SaveGame.fail_writes = false
	SaveGame.delete()
	SaveGame.allow_headless = false
	saving.queue_free()
	await process_frame

	quit(1 if failures.size() > 0 else 0)
