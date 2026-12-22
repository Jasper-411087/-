extends Control
## 結算畫面：顯示分數、準確率、各判定次數與最高連擊。
## 通關 → 「繼續」進入下一段劇情；失敗 → 「重新挑戰」該關。
## 失敗時顯示 Boss 剩餘血量與歌曲進度；通關時存檔（主選單「繼續遊戲」用）。
## 只有通關的成績會列入最佳紀錄（Issue #25）。


func _ready() -> void:
	var phase: int = GameState.current_phase
	var verdict := "通關！" if GameState.cleared else "挑戰失敗"
	$Title.text = "Phase %d　%s" % [phase, verdict]
	$Title.modulate = Color("7cf0a8") if GameState.cleared else Color("ff6b6b")
	var c: Dictionary = GameState.counts
	$Stats.text = "分數　%d\n準確率　%.2f%%\n\nPerfect %d　Good %d　Bad %d　Miss %d\n最高連擊　%d" % [
		GameState.score, GameState.accuracy() * 100.0,
		c["perfect"], c["good"], c["bad"], c["miss"], GameState.max_combo]
	if not GameState.cleared:
		$Stats.text += "\nBoss 剩餘血量　%d / %d　　歌曲進度　%d%%" % [
			GameState.boss_hp, GameState.BOSS_HP[phase], floori(GameState.song_progress * 100.0)]
	var new_record := false
	if GameState.cleared:
		Settings.save_progress(GameState.next_story())
		new_record = Settings.submit_record(phase, GameState.score, GameState.accuracy())
	var best := Settings.get_record(phase)
	if new_record:
		$Stats.text += "\n\nNEW RECORD!"
	elif not best.is_empty():
		$Stats.text += "\n\n最佳紀錄　%d（%.2f%%）" % [best["score"], float(best["accuracy"]) * 100.0]
	else:
		$Stats.text += "\n\n最佳紀錄　尚無（通關後記錄）"
	var next: Button = $Buttons/Next
	if GameState.cleared:
		next.text = "繼續劇情" if phase < GameState.LAST_PHASE else "觀看結局"
		next.pressed.connect(SceneManager.continue_after_clear)
		$Buttons/Retry.pressed.connect(SceneManager.start_phase.bind(phase))
	else:
		next.text = "重新挑戰"
		next.pressed.connect(SceneManager.start_phase.bind(phase))
		$Buttons/Retry.visible = false
	$Buttons/Menu.pressed.connect(SceneManager.go_to.bind("menu"))
	next.grab_focus()
