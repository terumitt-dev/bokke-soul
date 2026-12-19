class_name InputActions
extends RefCounted
# 操作の名前と、キーボード・コントローラーの割り当て。
# ゲームの処理は、キーではなく操作の名前 (move_forward など) を見る。
# 割り当ては、ここに足せば、どの処理も変えずに増やせる (コントローラーも同じ)
#
# コントローラーは、つないだ機種に合わせる。ボタンの「名前」(A、B、X、Y) は、どの機種でも同じ操作にして、
# 位置だけを機種に合わせる (Xbox と PlayStation は、A が下。Nintendo は、A が右)。
#   A = 決定・休む    B = 回避・取り消し    X = ジャンプ    Y = 篝火の移動    R (RB、R1) = 攻撃
#   ZL (LT、L2) を押している間 = 走る    Start (+、Menu) = ポーズ    L (LB、L1)、ZR (RT、R2) は、ガードと強攻撃のために空けてある

# スティックの遊び。この値より小さい傾きは、入力としない (キーボードのキーには関係しない)
const DEADZONE := 0.2

# コントローラーの機種。名前 (Input.get_joy_name) から決める
enum PadStyle { XBOX, NINTENDO, PLAYSTATION }

# 右手の 4 つのボタンの、名前 → Godot のボタン番号 (Godot の A は、下のボタン)。Nintendo は、A と B、X と Y が、位置で入れ替わる
const FACE_BUTTONS := {
	PadStyle.XBOX: {"A": JOY_BUTTON_A, "B": JOY_BUTTON_B, "X": JOY_BUTTON_X, "Y": JOY_BUTTON_Y},
	PadStyle.PLAYSTATION: {"A": JOY_BUTTON_A, "B": JOY_BUTTON_B, "X": JOY_BUTTON_X, "Y": JOY_BUTTON_Y},
	PadStyle.NINTENDO: {"A": JOY_BUTTON_B, "B": JOY_BUTTON_A, "X": JOY_BUTTON_Y, "Y": JOY_BUTTON_X},
}
# 画面に出す、ボタンの表示。PlayStation だけ、記号 (A = ×、B = ○、X = □、Y = △)
const PLAYSTATION_FACE_TEXT := {"A": "×", "B": "○", "X": "□", "Y": "△"}

# 操作ごとに、キーボードのキー (物理キー)、コントローラーの軸 [軸, 向き]、ボタン (機種に関係ない位置のもの)、
# 右手の 4 つのボタンの名前 (face。機種で位置が変わる) を並べる。
# 視点 (look_*) のキーボード側は、マウスの動きで扱うので、キーはない
const ACTIONS := {
	"move_forward": {"keys": [KEY_W], "axes": [[JOY_AXIS_LEFT_Y, -1.0]], "buttons": [], "face": []},
	"move_back": {"keys": [KEY_S], "axes": [[JOY_AXIS_LEFT_Y, 1.0]], "buttons": [], "face": []},
	"move_left": {"keys": [KEY_A], "axes": [[JOY_AXIS_LEFT_X, -1.0]], "buttons": [], "face": []},
	"move_right": {"keys": [KEY_D], "axes": [[JOY_AXIS_LEFT_X, 1.0]], "buttons": [], "face": []},
	"look_up": {"keys": [], "axes": [[JOY_AXIS_RIGHT_Y, -1.0]], "buttons": [], "face": []},
	"look_down": {"keys": [], "axes": [[JOY_AXIS_RIGHT_Y, 1.0]], "buttons": [], "face": []},
	"look_left": {"keys": [], "axes": [[JOY_AXIS_RIGHT_X, -1.0]], "buttons": [], "face": []},
	"look_right": {"keys": [], "axes": [[JOY_AXIS_RIGHT_X, 1.0]], "buttons": [], "face": []},
	"run": {"keys": [KEY_SHIFT], "axes": [[JOY_AXIS_TRIGGER_LEFT, 1.0]], "buttons": [], "face": []},  # ZL (LT、L2) を押している間
	"jump": {"keys": [KEY_SPACE], "axes": [], "buttons": [], "face": ["X"]},
	"rest": {"keys": [KEY_E], "axes": [], "buttons": [], "face": ["A"]},
	"travel": {"keys": [KEY_F], "axes": [], "buttons": [], "face": ["Y"]},  # 火を灯した篝火の近くで、別の篝火へ移る
	# 戦闘。攻撃は、マウスの左ボタンか J (トラックパッドでも打ちやすい)。回避は、Q か Option (Ctrl は、Mac では、右クリックになるので使わない)
	"attack": {"keys": [KEY_J], "mouse": [MOUSE_BUTTON_LEFT], "axes": [], "buttons": [JOY_BUTTON_RIGHT_SHOULDER], "face": []},
	"dodge": {"keys": [KEY_Q, KEY_ALT], "axes": [], "buttons": [], "face": ["B"]},
	"pause": {"keys": [KEY_ESCAPE], "axes": [], "buttons": [JOY_BUTTON_START], "face": []},  # ポーズメニュー (再開、タイトルへ、終了)
}

# メニュー (ui_*) のコントローラーのボタン。Godot の標準では、決定 (ui_accept) と取り消し (ui_cancel) に、コントローラーのボタンがない
# (キーボードの Enter と Esc だけ。十字キーとスティックでの選択だけが動き、決定を押せない)
const MENU_FACE := {"ui_accept": ["A"], "ui_cancel": ["B"]}

# いま使っているコントローラーの機種と、最後に触ったのが、コントローラーか (画面の案内を、キーかボタンで出すため)
static var pad_style: PadStyle = PadStyle.XBOX
static var last_input_is_pad := false
static var _watcher: Node


# 機種の名前 (Input.get_joy_name の値) から、型を決める。分からなければ Xbox (標準的な配置)
static func style_of(joy_name: String) -> PadStyle:
	var lowered := joy_name.to_lower()
	for word in ["nintendo", "switch", "joy-con", "joycon"]:
		if word in lowered:
			return PadStyle.NINTENDO
	for word in ["playstation", "dualsense", "dualshock", "sony", "ps3", "ps4", "ps5"]:
		if word in lowered:
			return PadStyle.PLAYSTATION
	return PadStyle.XBOX


# 機種に合わせて、右手の 4 つのボタンの割り当てを、付け替える。同じ型なら、何もしない
static func apply_style(style: PadStyle) -> void:
	if style == pad_style:
		return
	pad_style = style
	_bind_face_buttons()


# コントローラーを触った。その機種に合わせる (つなぎ替えても、すぐ合う)
static func use_pad(device: int) -> void:
	last_input_is_pad = true
	apply_style(style_of(Input.get_joy_name(device)))


# キーボードかマウスを触った
static func use_keyboard() -> void:
	last_input_is_pad = false


# 右手の 4 つのボタンの割り当てを、いまの機種で、付け直す (すでにある同じボタンの割り当ては、消してから)
static func _bind_face_buttons() -> void:
	var faces: Dictionary = FACE_BUTTONS[pad_style]
	var wanted := {}
	for action: String in ACTIONS:
		if not (ACTIONS[action].face as Array).is_empty():
			wanted[action] = ACTIONS[action].face
	wanted.merge(MENU_FACE)
	for action: String in wanted:
		if not InputMap.has_action(action):
			continue
		for event: InputEvent in InputMap.action_get_events(action):
			if event is InputEventJoypadButton and (event as InputEventJoypadButton).button_index in [JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y]:
				InputMap.action_erase_event(action, event)
		for label: String in wanted[action]:
			var button := InputEventJoypadButton.new()
			button.button_index = faces[label]
			InputMap.action_add_event(action, button)


# メニューのコントローラーのボタンを足す。何度呼んでも、増えない。
# タイトル画面 (プレイヤーが、まだいない) でも使うので、ensure とは別にしてある
static func ensure_menu() -> void:
	_bind_face_buttons()
	install()


# 触った機器を見張る部品を、1 つだけ、木に付ける (コントローラーの機種に合わせる。画面の案内の、キーとボタンの切り替え)
static func install() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or is_instance_valid(_watcher):
		return
	_watcher = PadWatcher.new()
	_watcher.name = "PadWatcher"
	tree.root.add_child.call_deferred(_watcher)


# 操作を登録する。何度呼んでも、すでにある操作は触らない
static func ensure() -> void:
	for action: String in ACTIONS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action, DEADZONE)
		var spec: Dictionary = ACTIONS[action]
		for key: int in spec.keys:
			var event := InputEventKey.new()
			event.physical_keycode = key
			InputMap.action_add_event(action, event)
		for axis: Array in spec.axes:
			var event := InputEventJoypadMotion.new()
			event.axis = axis[0]
			event.axis_value = axis[1]
			InputMap.action_add_event(action, event)
		for button: int in spec.get("mouse", []):
			var event := InputEventMouseButton.new()
			event.button_index = button
			InputMap.action_add_event(action, event)
		for button: int in spec.buttons:
			var event := InputEventJoypadButton.new()
			event.button_index = button
			InputMap.action_add_event(action, event)
	ensure_menu()  # 右手の 4 つのボタン (いまの機種の位置) と、メニューの決定・取り消し


# 画面に出す、操作のボタンの名前 (「E」「A」「×」など)。最後に触ったのが、コントローラーなら、そのボタン。キーボードなら、キー。
# その操作に、コントローラーのボタンがなければ、キーを返す
static func hint(action: String) -> String:
	if last_input_is_pad:
		var text := _pad_text(action)
		if not text.is_empty():
			return text
	return _key_text(action)


static func _pad_text(action: String) -> String:
	var spec: Dictionary = ACTIONS.get(action, {})
	var faces: Array = spec.get("face", MENU_FACE.get(action, []))
	if not faces.is_empty():
		var label: String = faces[0]
		return PLAYSTATION_FACE_TEXT[label] if pad_style == PadStyle.PLAYSTATION else label
	for button: int in spec.get("buttons", []):
		return _shoulder_text(button)
	for axis: Array in spec.get("axes", []):
		if axis[0] == JOY_AXIS_TRIGGER_LEFT:
			return {PadStyle.XBOX: "LT", PadStyle.NINTENDO: "ZL", PadStyle.PLAYSTATION: "L2"}[pad_style]
		if axis[0] == JOY_AXIS_TRIGGER_RIGHT:
			return {PadStyle.XBOX: "RT", PadStyle.NINTENDO: "ZR", PadStyle.PLAYSTATION: "R2"}[pad_style]
	return ""


# 顔のボタン以外 (肩、Start) の表示
static func _shoulder_text(button: int) -> String:
	match button:
		JOY_BUTTON_RIGHT_SHOULDER:
			return {PadStyle.XBOX: "RB", PadStyle.NINTENDO: "R", PadStyle.PLAYSTATION: "R1"}[pad_style]
		JOY_BUTTON_LEFT_SHOULDER:
			return {PadStyle.XBOX: "LB", PadStyle.NINTENDO: "L", PadStyle.PLAYSTATION: "L1"}[pad_style]
		JOY_BUTTON_START:
			return {PadStyle.XBOX: "Menu", PadStyle.NINTENDO: "+", PadStyle.PLAYSTATION: "Options"}[pad_style]
	return ""


static func _key_text(action: String) -> String:
	var spec: Dictionary = ACTIONS.get(action, {})
	for key: int in spec.get("keys", []):
		return "Esc" if key == KEY_ESCAPE else OS.get_keycode_string(key)
	for mouse: int in spec.get("mouse", []):
		return "左クリック" if mouse == MOUSE_BUTTON_LEFT else ""
	return ""
