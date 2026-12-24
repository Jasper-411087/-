extends Control
## 遊戲畫面（規格書「遊玩流程」）：
## 1. 準備：載入譜面/音樂，重設數值，倒數 3 秒後播放音樂
## 2. 每幀：取得音樂播放時間 → 處理按鍵判定 → 逾時音符判 Miss → 更新 HUD
## 3. 勝敗：玩家血量 ≤ 0 立即失敗；音樂播完時 Boss 已被擊破（血量曾歸零，擊破後不再回血）即通關，否則失敗
## 支援 Tap、Hold、多押（同一時間多個音符，含對拍、四押）。
## Hold 長條上每半拍一個判定點：通過判定線時按著 = Perfect、沒按著 = Miss（計分、算物量）。
## 空白鍵（或 Esc）暫停；按「繼續」後倒數 3 秒才恢復（Issue #12、#13）。
## 音訊延遲（Settings.audio_offset_ms）會讓判定時間 = 音樂位置 − 延遲（Issue #14）。

signal finished  # 測試工具可連接此訊號以攔截場景切換

const ChartLoader = preload("res://scripts/chart_loader.gd")
const LANE_ACTIONS := ["lane_d", "lane_f", "lane_j", "lane_k"]
const COUNTDOWN := 3.0  # 開始前倒數（秒）
const RESUME_COUNTDOWN := 3.0  # 暫停後繼續前的倒數（秒）
const END_DELAY := 1.5  # 沒有音檔時：最後一個音符後等待（秒）
const DEFAULT_BPM := 120.0
# 各關遊戲背景（美術說明書：Phase 1 防火牆、Phase 2 超算機房、Phase 3 邏輯核心）
const BACKGROUNDS := {
	1: "res://assets/images/B1.jpeg",
	2: "res://assets/images/B2.jpeg",
	3: "res://assets/images/S4.jpeg",
}

@onready var note_field: Control = $NoteField
@onready var player_hp_bar: ProgressBar = $HUD/PlayerPanel/PlayerHP
@onready var player_hp_value: Label = $HUD/PlayerPanel/PlayerHPValue
@onready var phase_label: Label = $HUD/PlayerPanel/PhaseLabel
@onready var boss_hp_bar: ProgressBar = $HUD/BossPanel/BossHP
@onready var boss_hp_value: Label = $HUD/BossPanel/BossHPValue
@onready var boss_name_label: Label = $HUD/BossPanel/BossName
@onready var score_label: Label = $HUD/ScorePanel/Score
@onready var accuracy_label: Label = $HUD/ScorePanel/Accuracy
@onready var progress_bar: ProgressBar = $HUD/Progress
@onready var progress_label: Label = $HUD/ProgressLabel
@onready var combo_label: Label = $HUD/Combo
@onready var countdown_label: Label = $HUD/Countdown
@onready var pause_menu: Control = $PauseMenu
@onready var boss: Control = $Boss

var notes: Array = []
var song_time := -COUNTDOWN
var song_length := 0.0
var running := false
var audio_player: AudioStreamPlayer
var audio_started := false
var defeat_msg_t := 0.0  # 「BOSS 擊破！」提示剩餘顯示時間
var resume_left := 0.0  # > 0：暫停後繼續的倒數中（時間與音樂都停住）


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # 暫停時仍可接收暫停鍵
	var phase: int = GameState.current_phase
	GameState.reset(phase)
	var chart := ChartLoader.load_chart(phase)
	var objects := 0
	var half_beat := 30.0 / float(chart.get("bpm", DEFAULT_BPM))
	for n in chart["notes"]:
		var hold_len := float(n.get("len", 0.0))
		var tick := float(n.get("tick", half_beat))
		var tick_times := _tick_times(float(n["t"]), hold_len, tick)
		notes.append({
			"tick": tick,  # Hold 判定點間隔（半拍秒數）
			"ticks": tick_times,  # Hold 中間判定點的時間（未判定的）
			"t": float(n["t"]),
			"lane": int(n["lane"]),
			"len": hold_len,
			"done": false,     # 已完全結束（含 Hold 尾端）
			"holding": false,  # Hold 頭已判定（含 Miss）、長條進行中（中途放開仍為 true，可重新按住接回）
			"head_missed": false,  # Hold 的頭是否 Miss（畫面不再畫出頭）
			"pressed": false,  # 長條進行中，此刻是否按著
			"broken": false,   # 長條中途是否放開過
		})
		objects += (2 + tick_times.size()) if hold_len > 0.0 else 1  # Hold：頭、尾、每個判定點各算一個物量
	GameState.total_objects = objects
	note_field.notes = notes

	var last_end := 0.0
	for n in notes:
		last_end = maxf(last_end, n["t"] + n["len"])
	song_length = last_end + END_DELAY

	# 有音檔就播放，並以音樂長度為準（沒有也能用計時器跑）
	var audio_path: String = chart.get("audio", "")
	if audio_path != "" and ResourceLoader.exists(audio_path):
		audio_player = AudioStreamPlayer.new()
		audio_player.stream = load(audio_path)
		audio_player.bus = &"Music"
		audio_player.process_mode = Node.PROCESS_MODE_PAUSABLE
		add_child(audio_player)
		song_length = maxf(song_length, audio_player.stream.get_length())

	player_hp_bar.max_value = GameState.PLAYER_HP_MAX
	boss_hp_bar.max_value = GameState.BOSS_HP[phase]
	progress_bar.max_value = maxf(song_length, 0.01)
	phase_label.text = "Phase %d　%s" % [phase, GameState.PHASE_SCENES[phase]]
	boss_name_label.text = GameState.BOSS_NAMES[phase]
	boss.setup(phase)
	var bg_path: String = BACKGROUNDS.get(phase, "")
	if bg_path != "" and ResourceLoader.exists(bg_path):
		$BgImage.texture = load(bg_path)
	$PauseMenu/Buttons/Resume.pressed.connect(_resume)
	$PauseMenu/Buttons/Restart.pressed.connect(SceneManager.start_phase.bind(phase))
	$PauseMenu/Buttons/Quit.pressed.connect(SceneManager.go_to.bind("menu"))
	pause_menu.visible = false
	running = true
	_refresh_hud()


func _process(delta: float) -> void:
	if not running or get_tree().paused:
		return
	if resume_left > 0.0:
		_process_resume(delta)
		return
	_advance_time(delta)
	defeat_msg_t = maxf(0.0, defeat_msg_t - delta)

	for n in notes:
		if n["done"]:
			continue
		if n["holding"]:
			_update_hold(n)
		elif song_time - n["t"] > GameState.WINDOW["bad"]:
			# 超過判定範圍仍未被按下 → Miss
			_judge("miss")
			if n["len"] > 0.0:
				# Hold 只有開頭算 Miss；長條繼續進行，中間判定點與尾端各自判定（Issue #30）
				n["head_missed"] = true
				n["holding"] = true
				_update_hold(n)
			else:
				n["done"] = true

	if GameState.is_failed():
		_finish()
		return
	if song_time >= song_length:
		_finish()
		return

	note_field.song_time = song_time
	for i in 4:
		note_field.lane_pressed[i] = Input.is_action_pressed(LANE_ACTIONS[i])
	note_field.queue_redraw()
	_refresh_hud()


## 推進遊戲時間：音樂播放中以音樂播放位置為準（避免與音樂漂移），否則以幀時間累加
## 音訊延遲：音樂位置 = song_time + offset（offset 為正 → 音樂提早開始播，判定相對往後）
func _advance_time(delta: float) -> void:
	var offset := Settings.audio_offset_sec()
	if audio_player and audio_player.playing:
		var t := audio_player.get_playback_position() + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency() - offset
		song_time = maxf(song_time, t)  # 保持單調遞增
	else:
		song_time += delta
	if audio_player and not audio_started and song_time + offset >= 0.0:
		audio_started = true
		audio_player.play(song_time + offset)


## 暫停後繼續：倒數 3 秒，期間時間、音樂、判定都停住，只更新按鍵亮燈
func _process_resume(delta: float) -> void:
	resume_left -= delta
	for i in 4:
		note_field.lane_pressed[i] = Input.is_action_pressed(LANE_ACTIONS[i])
	note_field.queue_redraw()
	if resume_left <= 0.0:
		resume_left = 0.0
		if audio_player:
			audio_player.stream_paused = false
	_refresh_hud()


## 暫停鍵用 _input 先攔截，避免空白鍵被選單按鈕當成「確認」
func _input(event: InputEvent) -> void:
	if not running:
		return
	if event.is_action_pressed("pause") and not event.is_echo():
		get_viewport().set_input_as_handled()
		if get_tree().paused:
			_resume()
		else:
			_set_paused(true)


## 切換到其他視窗（失去焦點）時自動暫停，回來後由玩家按繼續（Issue #22）
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and running and not get_tree().paused:
		_set_paused(true)


func _unhandled_input(event: InputEvent) -> void:
	if not running or get_tree().paused or resume_left > 0.0:
		return
	for i in 4:
		if event.is_action_pressed(LANE_ACTIONS[i]) and not event.is_echo():
			_hit_lane(i)


func _set_paused(value: bool) -> void:
	get_tree().paused = value
	pause_menu.visible = value
	if value:
		$PauseMenu/Buttons/Resume.grab_focus()  # 可用方向鍵選、Enter 確認


## 從暫停選單繼續：已開始的話先倒數 3 秒（開場倒數中暫停則直接接著原本的倒數）
func _resume() -> void:
	_set_paused(false)
	if song_time > 0.0 or audio_started:
		resume_left = RESUME_COUNTDOWN
		if audio_player:
			audio_player.stream_paused = true
	_refresh_hud()


## 按下某軌：只判定該軌離現在最近、還沒判定的音符；附近沒有音符則不處理（空按不扣血、不加分）
func _hit_lane(lane: int) -> void:
	for h in notes:
		if h["holding"] and not h["done"] and h["lane"] == lane:
			return  # 這一軌有長條進行中 → 重新按住接回，不判定其他音符
	var best: Dictionary = {}
	var best_diff := INF
	for n in notes:
		if n["done"] or n["holding"] or n["lane"] != lane:
			continue
		var diff := absf(n["t"] - song_time)
		if diff < best_diff:
			best = n
			best_diff = diff
		if n["t"] - song_time > GameState.WINDOW["bad"]:
			break  # notes 已排序，之後更遠
	if best.is_empty():
		return
	var grade: String = GameState.grade_for(best_diff)
	if grade == "":
		return
	if best["len"] > 0.0:
		best["holding"] = true  # Hold：頭判定後持續按住
		best["pressed"] = true
	else:
		best["done"] = true
	# 按得比音符早 = FAST，晚 = LATE（Perfect 不顯示）
	var timing := ""
	if grade != "perfect":
		timing = "FAST" if best["t"] > song_time else "LATE"
	_judge(grade, timing)


## Hold 中間判定點：從頭之後每半拍一個，結尾前 0.05 秒內不放（避免和尾端重疊）
static func _tick_times(start: float, length: float, tick: float) -> Array:
	var out := []
	if length <= 0.0 or tick <= 0.0:
		return out
	var t := start + tick
	while t < start + length - 0.05:
		out.append(t)
		t += tick
	return out


## Hold（長條）：頭、中間判定點、尾端各自獨立判定，頭 Miss 不影響後面
## - 長條上每半拍一個判定點：通過判定線時按著 = Perfect、沒按著 = Miss（計分、扣血、算準確率）
## - 中途放開「不會」讓長條消失，重新按住即可接回
## - 尾端：按到最後（或在結尾前 Good 範圍內放開）→ Perfect；結尾時沒按著 → Miss
func _update_hold(n: Dictionary) -> void:
	var end_time: float = n["t"] + n["len"]
	var pressed := Input.is_action_pressed(LANE_ACTIONS[n["lane"]])
	var was_pressed: bool = n["pressed"]
	n["pressed"] = pressed
	var ticks: Array = n["ticks"]
	while not ticks.is_empty() and song_time >= ticks[0]:
		ticks.pop_front()
		if pressed:
			_judge("perfect", "", true)
		else:
			n["broken"] = true
			_judge("miss", "", true)
	# 「剛剛」在結尾前 Good 範圍內放開才算提早放開（早就放開的不算）
	var released_near_end: bool = was_pressed and not pressed and song_time >= end_time - GameState.WINDOW["good"]
	if song_time >= end_time or released_near_end:
		n["done"] = true
		n["holding"] = false
		for _t in ticks:
			_judge("perfect", "", true)  # 結尾前放開：剩下（不超過 0.11 秒內）的判定點算按到
		ticks.clear()
		if pressed or released_near_end:
			_judge("perfect")
		else:
			_judge("miss")


## is_tick：Hold 中間判定點（Perfect 不播音效，避免太吵）
func _judge(grade: String, timing: String = "", is_tick: bool = false) -> void:
	var boss_before: int = GameState.boss_hp
	var defeated_before: bool = GameState.boss_defeated
	GameState.apply_judgement(grade)
	if GameState.boss_hp < boss_before:
		boss.on_damage()
	elif GameState.boss_hp > boss_before:
		boss.on_heal()
	boss.set_broken(GameState.boss_defeated)
	if GameState.boss_defeated and not defeated_before:
		defeat_msg_t = 2.0  # 剛擊破：顯示提示（之後打錯也不會復活）
	if not (is_tick and grade == "perfect"):
		Sfx.play(grade)
	note_field.show_grade(grade, timing)
	_refresh_hud()


func _refresh_hud() -> void:
	var phase: int = GameState.current_phase
	player_hp_bar.value = GameState.player_hp
	player_hp_value.text = "%d / %d" % [GameState.player_hp, GameState.PLAYER_HP_MAX]
	boss_hp_bar.value = GameState.boss_hp
	boss_hp_value.text = "%d / %d" % [GameState.boss_hp, GameState.BOSS_HP[phase]]
	score_label.text = "%d" % GameState.score
	accuracy_label.text = "準確率 %.2f%%" % (GameState.current_accuracy() * 100.0)
	combo_label.text = "%d COMBO" % GameState.combo if GameState.combo > 1 else ""
	var t := clampf(song_time, 0.0, song_length)
	progress_bar.value = t
	progress_label.text = "%s / %s" % [_fmt_time(t), _fmt_time(song_length)]
	if resume_left > 0.0:
		countdown_label.text = "%d" % ceili(resume_left)
	elif song_time < 0.0:
		countdown_label.text = "%d" % ceili(-song_time)
	elif song_time < 0.6:
		countdown_label.text = "START!"
	elif defeat_msg_t > 0.0:
		countdown_label.text = "BOSS 擊破！"
	else:
		countdown_label.text = ""


static func _fmt_time(sec: float) -> String:
	var s := int(sec)
	return "%d:%02d" % [floori(s / 60.0), s % 60]


func _finish() -> void:
	running = false
	if audio_player:
		audio_player.stop()
	GameState.cleared = GameState.is_cleared()
	GameState.song_progress = clampf(song_time / song_length, 0.0, 1.0)
	_refresh_hud()
	finished.emit()
	if not finished.get_connections().is_empty():
		return  # 測試工具接手，不切場景
	Sfx.play("clear" if GameState.cleared else "fail", -3.0)
	countdown_label.text = "CLEAR!" if GameState.cleared else "FAILED"
	if GameState.cleared:
		boss.on_defeat()
	await get_tree().create_timer(1.6).timeout
	SceneManager.go_to("result")
