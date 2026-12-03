#!/usr/bin/env python3
"""MIDI → 譜面 JSON（只用 Python 標準函式庫）。

用法：
  python tools/midi_to_chart.py --info 檔案.mid
      列出 MIDI 的音軌、長度、音符數
  python tools/midi_to_chart.py 檔案.mid --phase 2 [--start 秒] [--end 秒] [--speed 倍率] [--offset 秒]
      產生 data/charts/phaseN.json

時間換算：譜面時間 = (MIDI 時間 - start) / speed + offset
（音檔也必須用相同的 start / speed / offset 處理，見 tools/render_audio.sh）

各關規則（規格書「遊戲元素與關卡設計」）：
  Phase 1：只有 Tap，密度低
  Phase 2：Tap、Hold、雙押/三押
  Phase 3：Tap、Hold、對拍（左 2 右 2 交替）、四押，密度最高
"""
import argparse
import json
import os
import struct
import sys

# 每關參數：
#   min_gap     基準音符最小間隔（秒）；實際間隔依段落強度在 ×calm（溫和）~ ×climax（高潮）之間
#   calm        溫和段落的間隔倍率，越小 = 溫和段落也越密
#   max_chord   最多幾押；chord_level 段落強度超過此值才放多押；chord_every 多押最短間隔（秒）
#   hold_min    音長超過即為 Hold；jack_level 段落強度超過此值才放對拍（左 2 右 2）
PHASES = {
    1: dict(min_gap=0.25, calm=1.6, climax=0.7, max_chord=1, chord_level=2.0, chord_every=999, hold_min=999, jack_level=2.0, boss=200),
    2: dict(vary=True, min_gap=0.19, calm=1.35, climax=0.7, max_chord=3, chord_level=0.40, chord_every=0.7, hold_min=0.60, jack_level=2.0, boss=400),
    3: dict(vary=True, min_gap=0.16, calm=0.95, climax=0.78, roll=True, max_chord=4, chord_level=0.20, chord_every=0.7, hold_min=0.55, jack_level=0.55, boss=700),
}
WINDOW = 2.0  # 計算段落強度的前後視窗（秒）
GROUP_EPS = 0.035  # 這個時間內的音視為同時（和弦）


# ---------- MIDI 解析 ----------
def _varlen(data, i):
    v = 0
    while True:
        b = data[i]
        i += 1
        v = (v << 7) | (b & 0x7F)
        if not b & 0x80:
            return v, i


def parse_midi(path):
    """回傳 (notes, 音軌數, tempos)；notes: [(start秒, end秒, pitch, velocity, track)]，tempos: [(秒, BPM)]"""
    data = open(path, "rb").read()
    if data[:4] != b"MThd":
        raise ValueError("不是 MIDI 檔")
    hlen = struct.unpack(">I", data[4:8])[0]
    fmt, ntrk, division = struct.unpack(">HHH", data[8:14])
    if division & 0x8000:
        raise ValueError("不支援 SMPTE 時間格式")
    pos = 8 + hlen
    raw = []      # (tick, track, kind, a, b)
    tempos = []   # (tick, us_per_beat)
    for trk in range(ntrk):
        assert data[pos:pos + 4] == b"MTrk"
        tlen = struct.unpack(">I", data[pos + 4:pos + 8])[0]
        i, end = pos + 8, pos + 8 + tlen
        tick, status = 0, 0
        while i < end:
            d, i = _varlen(data, i)
            tick += d
            b = data[i]
            if b == 0xFF:
                mtype = data[i + 1]
                ln, i = _varlen(data, i + 2)
                if mtype == 0x51:
                    tempos.append((tick, int.from_bytes(data[i:i + 3], "big")))
                i += ln
                continue
            if b in (0xF0, 0xF7):
                ln, i = _varlen(data, i + 1)
                i += ln
                continue
            if b & 0x80:
                status = b
                i += 1
            hi = status & 0xF0
            if hi in (0xC0, 0xD0):
                i += 1
                continue
            a1, a2 = data[i], data[i + 1]
            i += 2
            ch = status & 0x0F
            if hi == 0x90 and a2 > 0:
                raw.append((tick, trk, ch, "on", a1, a2))
            elif hi == 0x80 or (hi == 0x90 and a2 == 0):
                raw.append((tick, trk, ch, "off", a1, 0))
        pos = end

    tempos.sort()
    if not tempos or tempos[0][0] != 0:
        tempos.insert(0, (0, 500000))

    def tick_to_sec(t):
        sec, last_tick, us = 0.0, 0, tempos[0][1]
        for tt, u in tempos:
            if tt > t:
                break
            sec += (tt - last_tick) * us / 1e6 / division
            last_tick, us = tt, u
        return sec + (t - last_tick) * us / 1e6 / division

    raw.sort(key=lambda e: (e[0], e[3] == "on"))
    open_notes, notes = {}, []
    for tick, trk, ch, kind, pitch, vel in raw:
        key = (trk, ch, pitch)
        if kind == "on":
            open_notes.setdefault(key, []).append((tick, vel))
        elif open_notes.get(key):
            st, v = open_notes[key].pop(0)
            notes.append((tick_to_sec(st), tick_to_sec(tick), pitch, v, trk))
    notes.sort()
    tempo_sec = [(tick_to_sec(t), 60e6 / u) for t, u in tempos]
    return notes, ntrk, tempo_sec


# ---------- 選音 ----------
def group_onsets(notes):
    groups = []
    for n in notes:
        if groups and n[0] - groups[-1][0][0] <= GROUP_EPS:
            groups[-1].append(n)
        else:
            groups.append([n])
    return groups


def bpm_at(tempos, sec):
    bpm = tempos[0][1]
    for t, b in tempos:
        if t > sec:
            break
        bpm = b
    return bpm


def _rank(values):
    """轉成 0~1 的百分位"""
    order = sorted(range(len(values)), key=lambda i: values[i])
    r = [0.0] * len(values)
    for k, i in enumerate(order):
        r[i] = k / max(1, len(values) - 1)
    return r


def intensity(groups, notes):
    """段落強度 0~1：前後 WINDOW 秒內的音符密度（65%）與平均力度（35%），再平滑"""
    times = [n[0] for n in notes]
    import bisect
    dens, vel = [], []
    for g in groups:
        t = g[0][0]
        lo, hi = bisect.bisect_left(times, t - WINDOW), bisect.bisect_right(times, t + WINDOW)
        seg = notes[lo:hi]
        dens.append(len(seg))
        vel.append(sum(n[3] for n in seg) / max(1, len(seg)))
    raw = [0.65 * d + 0.35 * v for d, v in zip(_rank(dens), _rank(vel))]
    out = []
    for i in range(len(raw)):  # 簡單平滑，避免強度忽高忽低
        w = raw[max(0, i - 4):i + 5]
        out.append(sum(w) / len(w))
    return out


LEFT, RIGHT = (0, 1), (2, 3)
QUAD_EVERY = 2.5    # 四押最短間隔（秒），避免連續全押變成「亂按就過」
TRIPLE_EVERY = 1.0  # 三押最短間隔（秒）
CHORD_RUN_MAX = 4   # 連續多押最多幾次，之後至少插入一個單押
TWO_SHAPES = [[0, 2], [1, 3], [0, 3], [1, 2]]  # 雙押輪替的形狀（左右手各一）
# 單押出現「同兩軌來回」太久時，換一種軌道對應，讓手型有變化
LANE_PERMS = [[0, 1, 2, 3], [1, 0, 3, 2], [3, 2, 1, 0], [2, 3, 0, 1]]
TRILL_MAX = 6       # 只用兩軌的連續單押超過這個數就換對應
# 分解和弦（roll）：音樂只有慢速的大和弦時（例如連續重擊和弦），把和弦拆成 3 個快速連續的音，
# 避免整段只是偶爾按一下。只在設定 roll=True 的關卡、段落強度高、距下個拍點夠遠時使用。
ROLL_MIN_NEXT = 0.36   # 距下一個拍點至少這麼久（秒）才拆
ROLL_SHAPES = [[0, 1, 2], [3, 2, 1], [1, 2, 3], [2, 1, 0], [0, 2, 3], [3, 1, 0]]


def hand_of(lane):
    return 0 if lane < 2 else 1


def chord_shape(size, pitches, lo, span):
    """舒適的多押形狀：雙押左右手各一、三押相鄰三軌、四押全押"""
    top_hi = (pitches[-1] - lo) / span > 0.5
    low_hi = (pitches[0] - lo) / span > 0.35
    if size >= 4:
        return [0, 1, 2, 3]
    if size == 3:
        return [1, 2, 3] if top_hi else [0, 1, 2]
    return [1 if low_hi else 0, 3 if top_hi else 2]


def make_chart(notes, phase, start, end, speed, offset, tracks=None, tempos=None):
    cfg = PHASES[phase]
    tempos = tempos or [(0.0, 120.0)]
    sel = [n for n in notes if start <= n[0] < end and (tracks is None or n[4] in tracks)]
    groups = group_onsets(sel)
    level = intensity(groups, sel)
    next_gap = [((groups[i + 1][0][0] - g[0][0]) / speed if i + 1 < len(groups) else 9.9) for i, g in enumerate(groups)]
    roll_k = 0
    out = []
    lane_busy = [-1.0] * 4  # 各軌被 Hold 佔用到的時間
    last_t, last_chord_t = -999.0, -999.0
    last_size_t = {3: -999.0, 4: -999.0}
    last_lanes = []
    last_shape = []
    chord_run = 0       # 連續多押次數
    singles = []        # 最近的單押軌道
    perm = 0            # 目前使用的軌道對應（LANE_PERMS 索引）
    jack_side = 0
    lo, hi = 127, 0
    for gi, (g, lv) in enumerate(zip(groups, level)):
        t = (g[0][0] - start) / speed + offset
        gap = cfg["min_gap"] * (cfg["calm"] + (cfg["climax"] - cfg["calm"]) * lv)
        dt = t - last_t
        if dt < gap - 1e-6:
            continue
        pitches = sorted({n[2] for n in g})
        top = max(g, key=lambda n: n[2])
        lo = min(lo + 0.5, pitches[0]); hi = max(hi - 0.5, top[2])
        span = max(hi - lo, 6)
        free = [l for l in range(4) if lane_busy[l] < t - 0.05]
        if not free:
            continue
        held_hands = {hand_of(l) for l in range(4) if lane_busy[l] >= t - 0.05}

        # 對拍（高潮段落、連續快速的和弦）：左 2 / 右 2 交替
        if lv >= cfg["jack_level"] and len(pitches) >= 2 and dt <= gap * 2.2 and len(free) == 4 \
                and chord_run < CHORD_RUN_MAX:
            jack_side = 1 - jack_side
            lanes = list(LEFT if jack_side == 0 else RIGHT)
            if dt < 0.3 and set(lanes) & set(last_lanes):  # 避開剛按過的軌 → 換另一側
                jack_side = 1 - jack_side
                lanes = list(LEFT if jack_side == 0 else RIGHT)
            for l in lanes:
                out.append({"t": round(t, 3), "lane": l, "len": 0.0})
            last_t, last_lanes, last_shape = t, lanes, lanes
            chord_run += 1
            continue

        # 分解和弦：慢速的大和弦 → 3 個快速連續音（方向輪替，避免重複）
        roll_ok = cfg.get("roll") and len(pitches) >= 3 and lv >= 0.6 and next_gap[gi] >= ROLL_MIN_NEXT \
            and len(free) == 4 and dt >= 0.25
        if roll_ok:
            roll_k += 1
        if roll_ok and roll_k % 3 != 0:  # 每 3 個大和弦保留 1 個做真正的多押（三押／四押）
            step = min(0.15, max(0.09, next_gap[gi] / 3.5))
            shape = ROLL_SHAPES[roll_k % len(ROLL_SHAPES)]
            if shape[0] in last_lanes:
                shape = shape[::-1]
            if shape[0] in last_lanes and dt < 0.3:
                shape = [l for l in range(4) if l not in last_lanes][:1] + [l for l in shape if l not in last_lanes][:2]
            for k, l in enumerate(shape):
                out.append({"t": round(t + k * step, 3), "lane": l, "len": 0.0})
            last_t, last_lanes, last_shape = t + 2 * step, [shape[-1]], []
            chord_run = 0
            continue

        # 多押（段落強度夠、距上次多押夠久）
        size = 1
        if cfg["max_chord"] > 1 and len(pitches) >= 2 and lv >= cfg["chord_level"] \
                and t - last_chord_t >= cfg["chord_every"] * (1.5 - lv) and chord_run < CHORD_RUN_MAX:
            # 一般為雙押，段落越強越可能三押、四押
            size = 2
            if lv >= 0.72 and len(pitches) >= 3:
                size = 3
            if lv >= 0.85 and len(pitches) >= 4:
                size = 4
            size = min(size, cfg["max_chord"])
            if size == 4 and t - last_size_t[4] < QUAD_EVERY:
                size = 3
            if size == 3 and t - last_size_t[3] < TRIPLE_EVERY:
                size = 2
            shape = [l for l in chord_shape(size, pitches, lo, span) if l in free]
            if size == 2 and dt < 1.0 and (shape == last_shape or set(shape) & set(last_lanes)):
                # 連續雙押：輪替形狀，避免同一個雙押一直重複
                k = TWO_SHAPES.index(shape) if shape in TWO_SHAPES else 0
                for j in range(1, 5):
                    alt = TWO_SHAPES[(k + j) % 4]
                    if all(l in free for l in alt) and not set(alt) & set(last_lanes):
                        shape = alt
                        break
            if size == 3 and last_lanes and set(shape) & set(last_lanes):
                alt = [l for l in ([0, 1, 2] if shape == [1, 2, 3] else [1, 2, 3]) if l in free]
                if not set(alt) & set(last_lanes):
                    shape = alt  # 換另一側的三押，避開剛按過的軌
            if len(shape) >= 2 and not (dt < max(gap * 1.2, 0.25) and set(shape) & set(last_lanes)):
                for l in shape:
                    out.append({"t": round(t, 3), "lane": l, "len": 0.0})
                last_t, last_chord_t, last_lanes, last_shape = t, t, shape, shape
                if len(shape) >= 3:
                    last_size_t[len(shape)] = t
                chord_run += 1
                continue

        # 單押：依音高決定位置（低音左、高音右），再依手順修正
        want = min(3, int((top[2] - lo) / span * 4))
        recent = singles[-TRILL_MAX:]
        if cfg.get("vary") and len(recent) == TRILL_MAX and len(set(recent)) <= 2:
            perm = (perm + 1) % len(LANE_PERMS)  # 同兩軌來回太久 → 換一種對應
            singles.clear()
        want = LANE_PERMS[perm][want]
        cand = list(free)
        fast = dt < gap * 1.6
        if fast and last_lanes:
            # 快速段落：避免同軌連打；單音之後優先換手
            cand = [l for l in cand if l not in last_lanes] or cand
            if len(last_lanes) == 1:
                other = [l for l in cand if hand_of(l) != hand_of(last_lanes[0])]
                cand = other or cand
        if all(l in last_lanes for l in cand) and dt < 0.3:
            continue  # 剛按完多押，只剩同軌可放 → 略過，避免太快的同軌連打
        if held_hands:  # 有 Hold 按住時，優先用另一隻手
            other = [l for l in cand if hand_of(l) not in held_hands]
            cand = other or cand
        lane = min(cand, key=lambda l: (abs(l - want), l))

        dur = (top[1] - top[0]) / speed
        bpm = bpm_at(tempos, top[0]) * speed
        if dur >= cfg["hold_min"]:
            hlen = round(min(dur, 2.0), 3)
            out.append({"t": round(t, 3), "lane": lane, "len": hlen, "tick": round(30.0 / bpm, 4)})
            lane_busy[lane] = t + hlen
        else:
            out.append({"t": round(t, 3), "lane": lane, "len": 0.0})
        last_t, last_lanes = t, [lane]
        chord_run = 0
        singles.append(lane)
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("midi")
    ap.add_argument("--info", action="store_true", help="只列出 MIDI 資訊")
    ap.add_argument("--phase", type=int, choices=[1, 2, 3])
    ap.add_argument("--start", type=float, default=0.0, help="從 MIDI 第幾秒開始")
    ap.add_argument("--end", type=float, default=1e9, help="到 MIDI 第幾秒結束")
    ap.add_argument("--speed", type=float, default=1.0, help="播放速度倍率（<1 變慢）")
    ap.add_argument("--offset", type=float, default=2.0, help="音檔開頭的空白秒數")
    ap.add_argument("--tracks", type=str, default="", help="只用這些音軌，例如 1,2")
    ap.add_argument("--out", type=str, default="")
    a = ap.parse_args()

    notes, ntrk, tempos = parse_midi(a.midi)
    if a.info:
        length = max(n[1] for n in notes) if notes else 0
        print(f"{a.midi}: {ntrk} 軌, 長度 {length:.1f} 秒, {len(notes)} 個音")
        for t in range(ntrk):
            tn = [n for n in notes if n[4] == t]
            if tn:
                print(f"  音軌 {t}: {len(tn)} 音, {tn[0][0]:.1f}~{max(n[1] for n in tn):.1f} 秒, 音高 {min(n[2] for n in tn)}~{max(n[2] for n in tn)}")
        return
    if not a.phase:
        ap.error("請指定 --phase")
    tracks = {int(x) for x in a.tracks.split(",")} if a.tracks else None
    chart = make_chart(notes, a.phase, a.start, a.end, a.speed, a.offset, tracks, tempos)
    objs = sum(2 if n["len"] > 0 else 1 for n in chart)
    out = a.out or os.path.join(os.path.dirname(__file__), "..", "data", "charts", f"phase{a.phase}.json")
    doc = {
        "phase": a.phase,
        "bpm": round(bpm_at(tempos, a.start) * a.speed, 2),
        "audio": f"res://assets/audio/phase{a.phase}.ogg",
        "source": {"midi": os.path.basename(a.midi), "start": a.start, "end": a.end, "speed": a.speed, "offset": a.offset},
        "notes": chart,
    }
    with open(out, "w", encoding="utf-8") as f:
        f.write("{\n")
        for k in ("phase", "bpm", "audio", "source"):
            f.write(f'\t"{k}": {json.dumps(doc[k], ensure_ascii=False)},\n')
        f.write('\t"notes": [\n')
        f.write(",\n".join("\t\t" + json.dumps(n) for n in chart))
        f.write("\n\t]\n}\n")
    end_t = max((n["t"] + n["len"] for n in chart), default=0)
    chords = {}
    for n in chart:
        chords[n["t"]] = chords.get(n["t"], 0) + 1
    sizes = {}
    for c in chords.values():
        sizes[c] = sizes.get(c, 0) + 1
    boss = PHASES[a.phase]["boss"]
    print(f"Phase {a.phase}: {len(chart)} 音符, 物量 {objs}（Boss 血量 {boss}，可容許約 {(objs - boss) // 2} 個 Miss）, "
          f"Hold {sum(1 for n in chart if n['len'] > 0)}, 幾押分布 {dict(sorted(sizes.items()))}, 結束於 {end_t:.1f} 秒 → {out}")
    if objs <= boss:
        print("警告：物量不足以打倒 Boss！請放慢 min_gap 或延長段落", file=sys.stderr)


if __name__ == "__main__":
    main()
