extends Node
## 玩家設定（Autoload: Settings），存在 user://settings.cfg
## scroll_speed：流速 3.0 ~ 20.0（顯示用數字），實際像素速度 = scroll_speed × 100 像素/秒
## audio_offset_ms：音訊延遲（毫秒，-300 ~ 300）。
##   聽到的音樂比畫面「晚」→ 調大（正數）；聽到的音樂比畫面「早」→ 調小（負數）。
## 另外負責：各關最佳紀錄（user://records.cfg，Issue #25）

signal changed

const PATH := "user://settings.cfg"
const RECORDS_PATH := "user://records.cfg"
const SPEED_MIN := 3.0
const SPEED_MAX := 20.0
const SPEED_STEP := 0.5
const OFFSET_MIN := -300
const OFFSET_MAX := 300

var scroll_speed := 9.0
var audio_offset_ms := 0


func _ready() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) == OK:
		scroll_speed = clampf(float(cfg.get_value("play", "scroll_speed", scroll_speed)), SPEED_MIN, SPEED_MAX)
		audio_offset_ms = clampi(int(cfg.get_value("play", "audio_offset_ms", audio_offset_ms)), OFFSET_MIN, OFFSET_MAX)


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


func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("play", "scroll_speed", scroll_speed)
	cfg.set_value("play", "audio_offset_ms", audio_offset_ms)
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
