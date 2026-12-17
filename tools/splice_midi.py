#!/usr/bin/env python3
"""把 MIDI 的幾個片段（秒）接成一個新的 MIDI（只用 Python 標準函式庫）。

用法：
  python3 tools/splice_midi.py 輸入.mid 輸出.mid 0-256 756-end

- 片段以「原 MIDI 的秒數」表示，依序接在一起；end 代表到樂曲結尾。
- 只取「開始時間落在片段內」的音；音若延伸到片段結尾之後，會在片段結尾收掉，
  避免上一段的長音蓋到下一段。最後一段的音保留原本長度。
- 速度、拍號、樂器等 tick 0 的事件照原樣保留（目前只支援「全曲固定速度」的 MIDI）。

用途：第三關《月光》第三樂章只取呈示部（0~256 秒），再直接接到樂曲最後的尾聲
（756 秒起），讓音樂停在主和弦，而不是在呈示部中間淡出。
"""
import struct
import sys


def _varlen(data, i):
    v = 0
    while True:
        b = data[i]
        i += 1
        v = (v << 7) | (b & 0x7F)
        if not b & 0x80:
            return v, i


def _write_varlen(v):
    out = [v & 0x7F]
    v >>= 7
    while v:
        out.append((v & 0x7F) | 0x80)
        v >>= 7
    return bytes(reversed(out))


def read_tracks(path):
    data = open(path, "rb").read()
    if data[:4] != b"MThd":
        raise ValueError("不是 MIDI 檔")
    hlen = struct.unpack(">I", data[4:8])[0]
    fmt, ntrk, division = struct.unpack(">HHH", data[8:14])
    pos = 8 + hlen
    tracks = []
    for _ in range(ntrk):
        assert data[pos:pos + 4] == b"MTrk"
        length = struct.unpack(">I", data[pos + 4:pos + 8])[0]
        i, end = pos + 8, pos + 8 + length
        tick, running, events = 0, 0, []  # (tick, bytes)
        while i < end:
            dt, i = _varlen(data, i)
            tick += dt
            st = data[i]
            if st == 0xFF:
                ln, j = _varlen(data, i + 2)
                events.append((tick, data[i:j + ln]))
                i = j + ln
                continue
            if st in (0xF0, 0xF7):
                ln, j = _varlen(data, i + 1)
                events.append((tick, data[i:j + ln]))
                i = j + ln
                continue
            if st & 0x80:
                running = st
                i += 1
            n = 1 if running & 0xF0 in (0xC0, 0xD0) else 2
            events.append((tick, bytes([running]) + data[i:i + n]))
            i += n
        tracks.append(events)
        pos = end
    return fmt, division, tracks


def tempo_us(tracks):
    tempos = {ev[3:6] for tr in tracks for _, ev in tr if ev[:2] == b"\xff\x51"}
    if len(tempos) > 1:
        raise ValueError("只支援固定速度的 MIDI")
    return int.from_bytes(tempos.pop(), "big") if tempos else 500000


def splice(tracks, segments):
    """segments: [(開始 tick, 結束 tick)]，回傳新的 tracks。"""
    out_tracks = []
    for tr in tracks:
        header = [(0, ev) for t, ev in tr if t == 0 and not (ev[0] & 0xF0 in (0x80, 0x90)) and ev[:2] != b"\xff\x2f"]
        # 先把 note on/off 配成音符
        notes, open_notes = [], {}
        for t, ev in tr:
            kind = ev[0] & 0xF0
            if kind == 0x90 and ev[2] > 0:
                open_notes.setdefault((ev[0] & 0x0F, ev[1]), []).append((t, ev[2]))
            elif kind == 0x80 or (kind == 0x90 and ev[2] == 0):
                key = (ev[0] & 0x0F, ev[1])
                if open_notes.get(key):
                    on, vel = open_notes[key].pop(0)
                    notes.append((on, t, key[0], key[1], vel))
        body = []
        base = 0
        for k, (s, e) in enumerate(segments):
            last = k == len(segments) - 1
            for on, off, ch, pitch, vel in notes:
                if s <= on < e:
                    if not last:
                        off = min(off, e)
                    body.append((on - s + base, bytes([0x90 | ch, pitch, vel])))
                    body.append((off - s + base, bytes([0x80 | ch, pitch, 0])))
            base += e - s
        body.sort(key=lambda x: (x[0], x[1][0] & 0xF0 != 0x80))  # 同時間先關音再開音
        events = header + body
        end_tick = max([t for t, _ in events] + [0])
        events.append((end_tick, b"\xff\x2f\x00"))
        out_tracks.append(events)
    return out_tracks


def write_midi(path, fmt, division, tracks):
    out = bytearray(b"MThd" + struct.pack(">IHHH", 6, fmt, len(tracks), division))
    for events in tracks:
        chunk, prev = bytearray(), 0
        for t, ev in events:
            chunk += _write_varlen(t - prev) + ev
            prev = t
        out += b"MTrk" + struct.pack(">I", len(chunk)) + chunk
    open(path, "wb").write(out)


def main():
    if len(sys.argv) < 4:
        print(__doc__)
        sys.exit(1)
    src, dst, specs = sys.argv[1], sys.argv[2], sys.argv[3:]
    fmt, division, tracks = read_tracks(src)
    sec_per_tick = tempo_us(tracks) / 1e6 / division
    last_tick = max(t for tr in tracks for t, _ in tr)
    segments = []
    for spec in specs:
        a, b = spec.split("-")
        s = round(float(a) / sec_per_tick)
        e = last_tick + 1 if b == "end" else round(float(b) / sec_per_tick)
        segments.append((s, e))
    write_midi(dst, fmt, division, splice(tracks, segments))
    total = sum(e - s for s, e in segments) * sec_per_tick
    print(f"{dst}: {len(segments)} 段，共 {total:.1f} 秒")


if __name__ == "__main__":
    main()
