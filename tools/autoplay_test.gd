extends Node
## 自動演奏驗證（無畫面）：godot --headless --path . res://tools/autoplay_test.tscn
## 以固定步長驅動遊戲：
##   1. 完美擊打所有音符 → Phase 1~3 都必須通關、準確率 100%
##   2. 漏按所有 Hold 的開頭、之後才按住 → 只有開頭 Miss，其餘全部 Perfect（Issue #30）
##   3. 完全不按 → Phase 1~3 都必須失敗（玩家血量歸零）
## 全部符合時結束碼為 0，否則為 1。
## 只跑其中一項（可多個同時執行以節省時間）：指令最後加上 -- 模式 關卡，例如 -- skip-hold-head 3

const STEP := 1.0 / 240.0

var game: Control
var phase := 1
const MODES := ["perfect", "skip-hold-head", "no-input"]
var mode := 0
var single := false     # 只跑指定的一項
var finished_flag := false
var failures := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2:
		mode = MODES.find(args[0])
		phase = int(args[1])
		if mode < 0 or phase < 1 or phase > 3:
			push_error("參數錯誤：模式 %s，關卡 1~3" % [MODES])
			get_tree().quit(2)
			return
		single = true
	_start()


func _start() -> void:
	GameState.current_phase = phase
	finished_flag = false
	game = load("res://scenes/game.tscn").instantiate()
	add_child(game)
	game.finished.connect(func(): finished_flag = true)
	game.set_process(false)  # 由本腳本以固定步長驅動
	game.audio_player = null  # 不播音樂，時間才會照固定步長前進（否則會變成即時播放，很慢）


func _process(_d: float) -> void:
	if game == null:
		return
	for i in 400:
		if finished_flag:
			break
		_step()
	if not finished_flag:
		return
	var ok: bool = GameState.cleared == (MODES[mode] != "no-input")
	if MODES[mode] != "no-input":
		var expect_miss := 0
		if MODES[mode] == "skip-hold-head":
			expect_miss = game.notes.filter(func(n): return n["len"] > 0.0).size()
		ok = ok and GameState.counts["miss"] == expect_miss
		ok = ok and GameState.counts["perfect"] == GameState.total_objects - expect_miss
	if not ok:
		failures += 1
	print("[%s] %s Phase %d  cleared=%s score=%d acc=%.2f%% counts=%s maxcombo=%d boss=%d hp=%d t=%.1f" % [
		"OK" if ok else "NG", MODES[mode], phase, GameState.cleared,
		GameState.score, GameState.accuracy() * 100.0, GameState.counts, GameState.max_combo,
		GameState.boss_hp, GameState.player_hp, game.song_time])
	for a in game.LANE_ACTIONS:
		Input.action_release(a)
	game.queue_free()
	game = null
	if single:
		get_tree().quit(0 if failures == 0 else 1)
		return
	phase += 1
	if phase > 3:
		mode += 1
		if mode >= MODES.size():
			print("ALL PASSED" if failures == 0 else "%d FAILED" % failures)
			get_tree().quit(0 if failures == 0 else 1)
			return
		phase = 1
	_start.call_deferred()


func _step() -> void:
	if MODES[mode] != "no-input":
		for n in game.notes:
			var action: String = game.LANE_ACTIONS[n["lane"]]
			if MODES[mode] == "skip-hold-head" and n["len"] > 0.0 and not n["done"] and not n["holding"]:
				continue
			if not n["done"] and not n["holding"] and absf(n["t"] - game.song_time) < STEP:
				Input.action_press(action)
				game._hit_lane(n["lane"])
			elif n["holding"]:
				Input.action_press(action)
			elif n["done"] and Input.is_action_pressed(action):
				Input.action_release(action)
	game._process(STEP)
