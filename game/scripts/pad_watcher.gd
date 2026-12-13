class_name PadWatcher
extends Node
# 最後に触った入力機器を見張る。コントローラーを触ったら、その機種 (Xbox、Nintendo、PlayStation) に、ボタンの位置を合わせ、
# 画面の案内を、ボタンの名前にする。キーボードやマウスのボタンを触ったら、案内を、キーにする
# (スティックの傾きと、マウスの動きは、誤って切り替わらないよう、見ない。傾きは、遊びより大きい時だけ見る)

const STICK_THRESHOLD := 0.5


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # ポーズの間も、見張る


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton or (event is InputEventJoypadMotion and absf((event as InputEventJoypadMotion).axis_value) >= STICK_THRESHOLD):
		InputActions.use_pad(event.device)
	elif event is InputEventKey or event is InputEventMouseButton:
		InputActions.use_keyboard()
