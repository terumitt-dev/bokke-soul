extends SceneTree

# 実行: godot --headless --path game --script res://tests/controller_test.gd
# コントローラーの機種への合わせ方を確かめる: 機種の判定、右手の 4 つのボタンの位置 (Nintendo は A と B、X と Y が入れ替わる)、
# メニューの決定・取り消し、画面の案内 (キーか、ボタンの名前)、触った機器の見張り

var failures: Array[String] = []


func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures.append(label)


func _button(index: int) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.button_index = index
	return event


# 右手の 4 つのボタン (位置: 下、右、左、上) が、どの操作か
func _trigger(axis: int, value := 1.0) -> InputEventJoypadMotion:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	return event


# 右手の 4 つのボタン (位置: 下、右、左、上) が、どの操作か
func _actions_at(position: int) -> Array[String]:
	var found: Array[String] = []
	for action in ["rest", "dodge", "jump", "travel", "ui_accept", "ui_cancel"]:
		if _button(position).is_action(action):
			found.append(action)
	return found


func _initialize() -> void:
	InputActions.ensure()
	InputActions.apply_style(InputActions.PadStyle.XBOX)

	# 機種の判定
	check(InputActions.style_of("Nintendo Switch Joy-Con (L/R)") == InputActions.PadStyle.NINTENDO, "Joy-Con (Nintendo Switch) は、Nintendo の配置")
	check(InputActions.style_of("Nintendo Switch Pro Controller") == InputActions.PadStyle.NINTENDO and InputActions.style_of("Switch Pro Controller") == InputActions.PadStyle.NINTENDO, "Pro Controller も、Nintendo の配置")
	check(InputActions.style_of("PS5 Controller") == InputActions.PadStyle.PLAYSTATION and InputActions.style_of("Sony DualSense") == InputActions.PadStyle.PLAYSTATION and InputActions.style_of("PS4 Controller") == InputActions.PadStyle.PLAYSTATION, "PlayStation のコントローラーは、PlayStation の配置")
	check(InputActions.style_of("PS3 Controller") == InputActions.PadStyle.PLAYSTATION and InputActions.style_of("DualSense Wireless Controller") == InputActions.PadStyle.PLAYSTATION and InputActions.style_of("DUALSHOCK 4 Wireless Controller") == InputActions.PadStyle.PLAYSTATION, "PS3 や、DualSense、DUALSHOCK 4 の名前でも、PlayStation の配置")
	check(InputActions.style_of("Xbox Series X Controller") == InputActions.PadStyle.XBOX and InputActions.style_of("Xbox Wireless Controller") == InputActions.PadStyle.XBOX, "Xbox Series X や Xbox Wireless の名前は、Xbox の配置")
	check(InputActions.style_of("Xbox 360 Controller") == InputActions.PadStyle.XBOX and InputActions.style_of("") == InputActions.PadStyle.XBOX and InputActions.style_of("謎のコントローラー") == InputActions.PadStyle.XBOX, "Xbox や、分からない名前は、Xbox の配置 (標準)")

	# Xbox の配置: 名前 A = 下、B = 右、X = 左、Y = 上
	check(_actions_at(JOY_BUTTON_A) == ["rest", "ui_accept"], "Xbox: 下のボタン (A) は、休む・決定: %s" % [_actions_at(JOY_BUTTON_A)])
	check(_actions_at(JOY_BUTTON_B) == ["dodge", "ui_cancel"], "Xbox: 右のボタン (B) は、回避・取り消し: %s" % [_actions_at(JOY_BUTTON_B)])
	check(_actions_at(JOY_BUTTON_X) == ["jump"], "Xbox: 左のボタン (X) は、ジャンプ: %s" % [_actions_at(JOY_BUTTON_X)])
	check(_actions_at(JOY_BUTTON_Y) == ["travel"], "Xbox: 上のボタン (Y) は、篝火の移動: %s" % [_actions_at(JOY_BUTTON_Y)])

	# Nintendo に替わる: 名前は同じ (A = 休む・決定) で、位置が入れ替わる (A = 右、B = 下、X = 上、Y = 左)
	InputActions.apply_style(InputActions.PadStyle.NINTENDO)
	check(_actions_at(JOY_BUTTON_B) == ["rest", "ui_accept"], "Nintendo: 右のボタン (A) が、休む・決定: %s" % [_actions_at(JOY_BUTTON_B)])
	check(_actions_at(JOY_BUTTON_A) == ["dodge", "ui_cancel"], "Nintendo: 下のボタン (B) が、回避・取り消し: %s" % [_actions_at(JOY_BUTTON_A)])
	check(_actions_at(JOY_BUTTON_Y) == ["jump"], "Nintendo: 上のボタン (X) が、ジャンプ: %s" % [_actions_at(JOY_BUTTON_Y)])
	check(_actions_at(JOY_BUTTON_X) == ["travel"], "Nintendo: 左のボタン (Y) が、篝火の移動: %s" % [_actions_at(JOY_BUTTON_X)])

	# 位置に関係ないボタンは、機種に関係なく、同じ
	for style in [InputActions.PadStyle.XBOX, InputActions.PadStyle.NINTENDO, InputActions.PadStyle.PLAYSTATION]:
		InputActions.apply_style(style)
		check(_button(JOY_BUTTON_RIGHT_SHOULDER).is_action("attack") and _button(JOY_BUTTON_START).is_action("pause") and _trigger(JOY_AXIS_TRIGGER_LEFT).is_action("run"), "機種 %d: R = 攻撃、Start = ポーズ、ZL (LT、L2) = 走る は、変わらない" % style)
	check(not _button(JOY_BUTTON_LEFT_SHOULDER).is_action("dodge") and not _button(JOY_BUTTON_LEFT_STICK).is_action("run"), "L は、回避ではない (ガードのために、空けておく)。スティックの押し込みは、走らない")
	check(not _trigger(JOY_AXIS_TRIGGER_RIGHT).is_action("run") and not _trigger(JOY_AXIS_TRIGGER_RIGHT).is_action("attack"), "ZR (RT、R2) は、空けてある (強攻撃のために)")
	check(_trigger(JOY_AXIS_TRIGGER_LEFT, 1.0).is_action_pressed("run") and not _trigger(JOY_AXIS_TRIGGER_LEFT, 0.1).is_action_pressed("run") and InputMap.action_get_deadzone("run") > 0.0, "ZL を、深く引くと走り、ごく浅く引いただけでは、走らない (遊びがある)")

	# 付け替えても、増えない (古い位置のボタンが、残らない)
	var before := InputMap.action_get_events("rest").size() + InputMap.action_get_events("ui_accept").size()
	for i in 4:
		InputActions.apply_style(InputActions.PadStyle.XBOX)
		InputActions.apply_style(InputActions.PadStyle.NINTENDO)
		InputActions.ensure()
	var after := InputMap.action_get_events("rest").size() + InputMap.action_get_events("ui_accept").size()
	check(before == after, "機種を何度付け替えても、割り当てが増えない (%d → %d)" % [before, after])
	InputActions.apply_style(InputActions.PadStyle.NINTENDO)
	check(_actions_at(JOY_BUTTON_B) == ["rest", "ui_accept"], "ensure を呼び直しても、いまの機種の位置を保つ (Nintendo のまま)")
	var keys := InputMap.action_get_events("ui_accept").filter(func(e: InputEvent) -> bool: return e is InputEventKey)
	check(not keys.is_empty() and InputMap.action_get_events("rest").any(func(e: InputEvent) -> bool: return e is InputEventKey), "キーボードの割り当ては、そのまま残る")

	# 画面の案内: 最後に触ったのが、キーボードなら、キー。コントローラーなら、そのボタンの名前
	InputActions.use_keyboard()
	check(InputActions.hint("rest") == "E" and InputActions.hint("travel") == "F" and InputActions.hint("pause") == "Esc" and InputActions.hint("dodge") == "Q", "キーボードの案内: E、F、Esc、Q")
	InputActions.last_input_is_pad = true
	InputActions.apply_style(InputActions.PadStyle.NINTENDO)
	check(InputActions.hint("rest") == "A" and InputActions.hint("dodge") == "B" and InputActions.hint("jump") == "X" and InputActions.hint("travel") == "Y", "Nintendo の案内: A、B、X、Y")
	check(InputActions.hint("attack") == "R" and InputActions.hint("pause") == "+" and InputActions.hint("run") == "ZL", "Nintendo の案内: 攻撃 R、ポーズ +、走る ZL")
	InputActions.apply_style(InputActions.PadStyle.XBOX)
	check(InputActions.hint("rest") == "A" and InputActions.hint("attack") == "RB" and InputActions.hint("pause") == "Menu" and InputActions.hint("run") == "LT", "Xbox の案内: A、RB、Menu、LT")
	InputActions.apply_style(InputActions.PadStyle.PLAYSTATION)
	check(InputActions.hint("rest") == "×" and InputActions.hint("dodge") == "○" and InputActions.hint("jump") == "□" and InputActions.hint("travel") == "△" and InputActions.hint("attack") == "R1" and InputActions.hint("run") == "L2", "PlayStation の案内: ×、○、□、△、R1、L2")
	check(InputActions.hint("move_forward") == "W", "コントローラーのボタンがない操作は、キーを返す")

	# 見張り: 触った機器で、案内を切り替える (コントローラーの機種は、名前から。ここでは、つながっていない機器番号なので、名前は空 = Xbox)
	InputActions.install()
	InputActions.install()
	await process_frame
	await process_frame
	var watchers := root.get_children().filter(func(n: Node) -> bool: return n is PadWatcher)
	check(watchers.size() == 1, "見張りは、1 つだけ付く (何度呼んでも)")
	var watcher: PadWatcher = watchers[0]
	var key := InputEventKey.new()
	key.keycode = KEY_E
	key.pressed = true
	watcher._input(key)
	check(not InputActions.last_input_is_pad, "キーを押すと、案内が、キーになる")
	watcher._input(_button(JOY_BUTTON_A))
	check(InputActions.last_input_is_pad, "コントローラーのボタンを押すと、案内が、ボタンになる")
	watcher._input(key)
	var drift := InputEventJoypadMotion.new()
	drift.axis = JOY_AXIS_LEFT_X
	drift.axis_value = 0.1
	watcher._input(drift)
	check(not InputActions.last_input_is_pad, "スティックの小さな傾き (ドリフト) では、案内が切り替わらない")
	drift.axis_value = 0.9
	watcher._input(drift)
	check(InputActions.last_input_is_pad, "スティックを大きく倒すと、コントローラーになる")
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(30, 30)
	watcher._input(motion)
	check(InputActions.last_input_is_pad, "マウスの動きだけでは、案内が切り替わらない (ボタンを押した時だけ)")
	check(watcher.process_mode == Node.PROCESS_MODE_ALWAYS, "ポーズの間も、見張る")

	quit(1 if failures.size() > 0 else 0)
