extends HBoxContainer
## 音訊延遲調整列：「音訊延遲  [－10] [－1]  +0 ms  [＋1] [＋10]」，掛在主選單與暫停選單。
## 聽到的音樂比音符「晚」→ 往 ＋ 調；聽到的音樂比音符「早」→ 往 － 調。數值存在 Settings。

var _value: Label


func _ready() -> void:
	alignment = BoxContainer.ALIGNMENT_CENTER
	add_theme_constant_override("separation", 10)
	var title := Label.new()
	title.text = "音訊延遲"
	title.add_theme_font_size_override("font_size", 32)
	add_child(title)
	add_child(_button("－10", -10))
	add_child(_button("－1", -1))
	_value = Label.new()
	_value.custom_minimum_size = Vector2(130, 0)
	_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_value.add_theme_font_size_override("font_size", 30)
	add_child(_value)
	add_child(_button("＋1", 1))
	add_child(_button("＋10", 10))
	Settings.changed.connect(_refresh)
	_refresh()


func _button(text: String, ms: int) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(64, 56)
	b.focus_mode = Control.FOCUS_NONE  # 避免空白鍵觸發
	b.add_theme_font_size_override("font_size", 24)
	b.pressed.connect(Settings.change_offset.bind(ms))
	return b


func _refresh() -> void:
	_value.text = "%+d ms" % Settings.audio_offset_ms
