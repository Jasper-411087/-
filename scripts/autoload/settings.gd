extends Node
## 玩家設定（Autoload: Settings），存在 user://settings.cfg
## scroll_speed：流速 3.0 ~ 20.0（顯示用數字），實際像素速度 = scroll_speed × 100 像素/秒
## audio_offset_ms：音訊延遲（毫秒，-300 ~ 300）。
##   聽到的音樂比畫面「晚」→ 調大（正數）；聽到的音樂比畫面「早」→ 調小（負數）。
## music_volume / sfx_volume：音量 0 ~ 100（%），套用到 default_bus_layout.tres 的 Music / SFX 匯流排
## 另外負責：各關最佳紀錄（user://records.cfg，Issue #25）、遊戲進度（user://progress.cfg）

signal changed

const PATH := "user://settings.cfg"
const RECORDS_PATH := "user://records.cfg"
const PROGRESS_PATH := "user://progress.cfg"
const SPEED_MIN := 3.0
const SPEED_MAX := 20.0
const SPEED_STEP := 0.5
const OFFSET_MIN := -300
const OFFSET_MAX := 300
const VOLUME_STEP := 10

var scroll_speed := 9.0
var audio_offset_ms := 0
var music_volume := 100
var sfx_volume := 100


func _ready() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) == OK:
		scroll_speed = clampf(float(cfg.get_value("play", "scroll_speed", scroll_speed)), SPEED_MIN, SPEED_MAX)
		audio_offset_ms = clampi(int(cfg.get_value("play", "audio_offset_ms", audio_offset_ms)), OFFSET_MIN, OFFSET_MAX)
		music_volume = clampi(int(cfg.get_value("play", "music_volume", music_volume)), 0, 100)
		sfx_volume = clampi(int(cfg.get_value("play", "sfx_volume", sfx_volume)), 0, 100)
	_apply_volume()


func pixels_per_sec() -> float:
	return scroll_speed * 100.0


func audio_offset_sec() -> float:
	return audio_offset_ms / 1000.0


func change_speed(steps: int) -> void:
	scroll_speed = clampf(scroll_speed + steps * SPEED_STEP, SPEED_MIN, SPEED_MAX)
	_save()


func change_offset(ms: int) -> void:
	audio_offset_ms = clampi(audio_offset_ms + ms, OFFSET_MIN, OFFSET_MAX)
	_save()


func change_music_volume(steps: int) -> void:
	music_volume = clampi(music_volume + steps * VOLUME_STEP, 0, 100)
	_apply_volume()
	_save()


func change_sfx_volume(steps: int) -> void:
	sfx_volume = clampi(sfx_volume + steps * VOLUME_STEP, 0, 100)
	_apply_volume()
	_save()


func _apply_volume() -> void:
	_set_bus(&"Music", music_volume)
	_set_bus(&"SFX", sfx_volume)


func _set_bus(bus: StringName, percent: int) -> void:
	var i := AudioServer.get_bus_index(bus)
	if i < 0:
		push_error("Audio bus missing: %s" % bus)
		return
	AudioServer.set_bus_mute(i, percent <= 0)
	AudioServer.set_bus_volume_db(i, linear_to_db(maxf(percent / 100.0, 0.01)))


func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("play", "scroll_speed", scroll_speed)
	cfg.set_value("play", "audio_offset_ms", audio_offset_ms)
	cfg.set_value("play", "music_volume", music_volume)
	cfg.set_value("play", "sfx_volume", sfx_volume)
	cfg.save(PATH)
	changed.emit()


## 讀取某關最佳紀錄：{"score": int, "accuracy": float}；沒有紀錄回傳空字典
func get_record(phase: int) -> Dictionary:
	var cfg := ConfigFile.new()
	if cfg.load(RECORDS_PATH) != OK or not cfg.has_section_key("phase%d" % phase, "score"):
		return {}
	var sec := "phase%d" % phase
	return {"score": int(cfg.get_value(sec, "score", 0)), "accuracy": float(cfg.get_value(sec, "accuracy", 0.0))}


## 提交成績；分數超過舊紀錄才寫入，回傳是否刷新紀錄
func submit_record(phase: int, score: int, accuracy: float) -> bool:
	var old := get_record(phase)
	if not old.is_empty() and score <= int(old["score"]):
		return false
	var cfg := ConfigFile.new()
	cfg.load(RECORDS_PATH)  # 檔案不存在也沒關係，會建立新的
	cfg.set_value("phase%d" % phase, "score", score)
	cfg.set_value("phase%d" % phase, "accuracy", accuracy)
	cfg.save(RECORDS_PATH)
	return true


## 目前進度：「繼續遊戲」要從哪段劇情開始（story.json 的鍵）；沒有進度回傳 ""
func get_progress() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(PROGRESS_PATH) != OK:
		return ""
	var key := str(cfg.get_value("progress", "story", ""))
	return key if GameState.STORY_ORDER.has(key) else ""


## 通關後存檔。只會往後推進：重玩前面的關卡不會讓進度倒退
func save_progress(key: String) -> void:
	if GameState.STORY_ORDER.find(key) <= GameState.STORY_ORDER.find(get_progress()):
		return
	var cfg := ConfigFile.new()
	cfg.set_value("progress", "story", key)
	cfg.save(PROGRESS_PATH)


## 看完結局：清除進度，下次從頭開始
func clear_progress() -> void:
	if FileAccess.file_exists(PROGRESS_PATH):
		DirAccess.remove_absolute(PROGRESS_PATH)
