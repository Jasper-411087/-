# 3026：放學前的解碼戰

Godot 4.3（GL Compatibility）開發的直立式 4K 節奏遊戲。按鍵：D / F / J / K。
規格書：`docs/遊戲設計規格書.pdf`　規格書第二、三部分程式相關草稿：`docs/規格書草稿_第二三部分.md`

## 目錄結構
- `scenes/` 場景　`scripts/` 腳本（`autoload/` 為全域單例）
- `assets/` 音訊、圖片、字型　`data/` 譜面、劇情等資料　`docs/` 文件

## 執行
用 Godot 4.3+ 開啟 `project.godot`，按 F5。

## 遊戲流程（規格書圖 2-1，單線劇情、不設選關）
主選單 → 開場故事 → 第一關 → 過場一 → 第二關 → 過場二 → 第三關 → 故事結尾
每關結束進結算畫面：通關 → 下一段劇情；失敗 → 重新挑戰該關。

## 架構
- `GameState`（autoload）：血量、分數、判定範圍（±70/110/135ms）、各判定數值、準確率
- `SceneManager`（autoload）：場景切換與劇情流程（`new_game()`、`start_phase(n)`、`play_story(key)`）
- `Sfx`（autoload）：音效（`assets/audio/sfx/<名稱>.ogg`，換檔即可替換；找不到時用程式合成）
- `Settings`（autoload）：玩家設定（流速、延遲、音量）`user://settings.cfg`、最佳紀錄 `user://records.cfg`、遊戲進度 `user://progress.cfg`
- `assets/ui/theme.tres`：全域 UI 主題；字型 `assets/fonts/main_font.tres`＝Chakra Petch（英數）＋俐方體 11 號（中文）
  - 俐方體是像素字，含中文的文字字級請用 12 的倍數（24、36、48…）
- `default_bus_layout.tres`：音訊匯流排 Music／SFX
- `scripts/game.gd`：遊玩流程（倒數 3 秒、音樂時間同步、判定、勝敗檢查、HUD）
- `scripts/note_field.gd`：繪製 4 軌與音符　`scripts/boss.gd`：Boss 占位圖與動畫
- `scripts/story.gd`：劇情過場，文字在 `data/story.json`（可直接改；每頁可加 `"image"` 背景圖）
- `data/charts/phaseN.json`：譜面 `{"t": 秒, "lane": 0~3, "len": Hold 長度秒}`，由 MIDI 自動產生（可再手動修改）
- `assets/audio/phaseN.ogg`：背景音樂，由 `assets/music_src/*.mid` 合成；以音樂長度作為關卡長度

## 音樂與譜面（MIDI）
- MIDI 來源：The Mutopia Project，授權與來源截圖見 `docs/素材來源/`（《夏》《月光》為 CC BY-SA，需標示出處）
- `tools/build_music.sh [1|2|3]`：由 MIDI 同時產生音檔與譜面（需 python3、fluidsynth、ffmpeg）
- `tools/midi_to_chart.py --info 檔案.mid` 查看 MIDI；各關密度、多押、Hold 規則在該檔 `PHASES`
- 採音規則：依段落強度（音符密度＋力度）調整密度，溫和段落較疏、高潮較密；
  雙押左右手各一、三押相鄰三軌；快速段落避免同軌連打並優先換手；Hold 時優先用另一隻手
- 想換段落或速度：改 `build_music.sh` 最後三行的 start / end / speed 再重跑
- 剪接多個段落：`tools/splice_midi.py 輸入.mid 輸出.mid 0-256 756-end`（第三關用它把呈示部接到尾聲）

## 操作
- D F J K：四軌　空白鍵（或 Esc）：暫停（流速／音訊延遲／繼續／重新挑戰／回主選單）
- 暫停後按「繼續」會先倒數 3 秒再恢復
- 切換到其他視窗時會自動暫停
- 流速：主選單或暫停選單的「－ ＋」調整（3.0 ~ 20.0）
- 音訊延遲：主選單或暫停選單調整（-300 ~ +300 ms）。覺得音樂比音符晚 → 往 ＋ 調；音樂比音符早 → 往 － 調
- 音量：主選單或暫停選單分別調整音樂、音效（0 ~ 100）
- 暫停選單可用方向鍵選擇、Enter 確認
- 繼續遊戲：通關後自動存檔，主選單會出現「繼續遊戲」；看完結局後清除
- 判定顯示：Good / Bad 會在下方顯示 FAST（按太早）或 LATE（按太晚）
- Hold：開頭、中間判定點、尾端各自獨立判定，開頭 Miss 不影響後面（之後按住仍可接上）；長條上每半拍（八分音符）一個菱形判定點，通過判定線時按著 → Perfect、沒按著 → Miss（計分、扣血、算準確率）；中途放開長條不會消失（變灰、按鍵框閃「按住！」），重新按住可接回；尾端按到最後 → Perfect，結尾沒按著 → Miss
- 劇情：Enter／空白鍵／滑鼠左鍵 下一頁，Esc 跳過
- 開發捷徑：主選單按 F1 / F2 / F3 直接進入該關

## 待辦
- 實際試玩三關，手動微調自動產生的譜面

## 工具
- `tools/gen_charts.sh`：產生隨機測試譜面（**會覆蓋**正式譜面，僅供測試）（Phase 1 Tap；Phase 2 加 Hold、雙/三押；Phase 3 加對拍、四押）
- 自動驗證（無畫面；完美擊打三關都要通關、不按三關都要失敗，結束碼 0 = 通過）：
  `Godot_console.exe --headless --path . res://tools/autoplay_test.tscn`
