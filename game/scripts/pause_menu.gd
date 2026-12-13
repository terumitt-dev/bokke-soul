class_name PauseMenu
extends CanvasLayer
# ポーズメニュー。Esc か Start (+、Menu) で開く。ゲームを止めて、「再開」「タイトルへ戻る」「終了する」を出す。
# 上下 (十字キー、矢印、スティック) で選び、決定 (Enter、A) で選び、もう一度 Esc / Start か、取り消し (B) で、再開する。マウスでも選べる。
# タイトルへ戻る、終了する、の中身 (保存してから) は、呼ぶ側 (world_local) が決める

signal resumed  # 再開した (閉じた)
signal title_chosen  # 「タイトルへ戻る」を選んだ (ゲームは、止まったまま。呼ぶ側が、保存して、移る)
signal quit_chosen  # 「終了する」を選んだ (同じく、止まったまま)

var is_open := false
var buttons: Array[Button] = []  # 再開、タイトルへ戻る、終了する
var message: Label  # 知らせ (保存に失敗した時など)
var _previous_mouse_mode := Input.MOUSE_MODE_CAPTURED


func _init() -> void:
	layer = 60
	process_mode = Node.PROCESS_MODE_ALWAYS  # ゲームが止まっている間も、動く
	visible = false


func _ready() -> void:
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.6)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	center.add_child(box)
	var title := Label.new()
	title.text = "ポーズ"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	for entry in [["再開", resume], ["タイトルへ戻る", func() -> void: title_chosen.emit()], ["終了する", func() -> void: quit_chosen.emit()]]:
		var button := Button.new()
		button.text = entry[0]
		button.custom_minimum_size = Vector2(320, 0)
		button.pressed.connect(entry[1])
		box.add_child(button)
		buttons.append(button)
	message = Label.new()
	message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message.custom_minimum_size = Vector2(320, 0)
	message.visible = false
	box.add_child(message)


# 開く: ゲームを止めて、先頭 (再開) を選んだ状態にする
func open() -> void:
	if is_open:
		return
	is_open = true
	visible = true
	message.visible = false
	_previous_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().paused = true
	buttons[0].grab_focus()


# 再開: 閉じて、ゲームを動かす
func resume() -> void:
	if not is_open:
		return
	is_open = false
	visible = false
	get_tree().paused = false
	Input.mouse_mode = _previous_mouse_mode
	resumed.emit()


# 閉じる (再開の知らせは、出さない)。タイトルへ戻る・終了する時に、呼ぶ側が使う
func dismiss() -> void:
	if not is_open:
		return
	is_open = false
	visible = false
	get_tree().paused = false
	Input.mouse_mode = _previous_mouse_mode


# 知らせを出す (開いたまま)
func show_message(text: String) -> void:
	message.text = text
	message.visible = true


func _unhandled_input(event: InputEvent) -> void:
	if is_open and (event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel")) and not event.is_echo():
		resume()
		get_viewport().set_input_as_handled()
