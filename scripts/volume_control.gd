extends HBoxContainer
## 音量調整列：「音樂 [－] 100 [＋]　音效 [－] 100 [＋]」（0 ~ 100%，每次 10），掛在主選單與暫停選單。
## 數值存在 Settings。

var _music: Label
var _sfx: Label


func _ready() -> void:
	alignment = BoxContainer.ALIGNMENT_CENTER
	add_theme_constant_override("separation", 10)
	_music = _add_group("音樂", Settings.change_music_volume)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(16, 0)
	add_child(gap)
	_sfx = _add_group("音效", Settings.change_sfx_volume)
	Settings.changed.connect(_refresh)
	_refresh()


func _add_group(title_text: String, change: Callable) -> Label:
	var title := Label.new()
	title.text = title_text
	title.add_theme_font_size_override("font_size", 36)
	add_child(title)
	add_child(_button("－", change.bind(-1)))
	var value := Label.new()
	value.custom_minimum_size = Vector2(76, 0)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value.add_theme_font_size_override("font_size", 36)
	add_child(value)
	add_child(_button("＋", change.bind(1)))
	return value


func _button(text: String, on_pressed: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(64, 56)
	b.focus_mode = Control.FOCUS_NONE  # 避免空白鍵觸發
	b.add_theme_font_size_override("font_size", 36)
	b.pressed.connect(on_pressed)
	b.pressed.connect(Sfx.play.bind("good"))  # 按下時播一聲，方便試聽音量
	return b


func _refresh() -> void:
	_music.text = "%d" % Settings.music_volume
	_sfx.text = "%d" % Settings.sfx_volume
