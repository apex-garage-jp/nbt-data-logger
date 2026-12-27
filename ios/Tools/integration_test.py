#!/usr/bin/env python3
"""WebSocket受信JSON -> ラップ判定 -> CSV の結合シミュレーション。
Swift側 LoggerViewModel と同じ交差判定・CSV項目をPythonで再現し検証する。
"""
import csv
import io
import json

HEADER = ("timestamp_ms,lap_number,lap_time_ms,sector_number,rpm,speed_kmh,"
          "accelerator_percent,brake_pressure_bar,brake_percent,"
          "steering_angle_deg,lateral_g,longitudinal_g,torque_nm,"
          "coolant_c,oil_c,boost_bar,latitude,longitude,gps_speed_kmh,gps_accuracy_m")


def orientation(p, q, r):
    return (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0])


def crossed(p1, p2, p3, p4):
    d1, d2 = orientation(p3, p4, p1), orientation(p3, p4, p2)
    d3, d4 = orientation(p1, p2, p3), orientation(p1, p2, p4)
    return ((d1 > 0 > d2) or (d1 < 0 < d2)) and ((d3 > 0 > d4) or (d3 < 0 < d4))


def main():
    # TC1000中心付近の仮ライン（Circuits.swiftと同じ仮置き）
    lat, lon, d = 36.1517, 139.9217, 0.00045
    line_a, line_b = (lon, lat - d), (lon, lat + d)

    # WebSocketで届く想定のJSONサンプル列 + GPS軌跡（ラインを2回横切る）
    track = [
        (lon - 0.001, lat), (lon + 0.001, lat),   # 1回目 crossing
        (lon + 0.002, lat + 0.001), (lon - 0.001, lat + 0.001),
        (lon - 0.001, lat), (lon + 0.001, lat),   # 2回目 crossing
    ]
    rows, laps, lap_start = [], [], None
    for i, (x, y) in enumerate(track):
        payload = json.dumps({
            "timestamp_ms": 1_700_000_000_000 + i * 10000,
            "rpm": 6000, "speed_kmh": 110, "accelerator_percent": 80,
            "brake_pressure_bar": 0, "oil_c": 120,
        })
        sample = json.loads(payload)
        if i > 0 and crossed(track[i - 1], track[i], line_a, line_b):
            now = sample["timestamp_ms"]
            if lap_start is not None:
                laps.append(now - lap_start)
            lap_start = now
        rows.append([sample["timestamp_ms"], len(laps) + 1, 0, 1,
                     sample["rpm"], sample["speed_kmh"],
                     sample["accelerator_percent"], sample["brake_pressure_bar"],
                     "", "", "", "", "", "", sample["oil_c"], "",
                     y, x, sample["speed_kmh"], 5])

    out = io.StringIO()
    writer = csv.writer(out)
    writer.writerow(HEADER.split(","))
    writer.writerows(rows)
    lines = out.getvalue().strip().splitlines()

    assert len(laps) == 1, f"lap count {laps}"
    assert laps[0] == 40000, f"lap time {laps[0]}"
    assert lines[0] == HEADER
    assert len(lines) == len(track) + 1
    assert ",,," in lines[1]  # 欠損項目は空欄
    print(f"PASS laps={laps} csv_lines={len(lines)}")
    print(lines[0])
    print(lines[1])


if __name__ == "__main__":
    main()
