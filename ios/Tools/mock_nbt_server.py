#!/usr/bin/env python3
"""NBT WebSocketモックサーバー。依存: pip install websockets
使い方: python3 mock_nbt_server.py [port]
iPhoneアプリのURLを ws://<このPCのIP>:8765 に設定する。
"""
import asyncio
import json
import math
import sys
import time

try:
    import websockets
except ImportError:
    print("websockets が必要です: pip install websockets")
    raise SystemExit(1)


async def handler(websocket):
    start = time.time()
    while True:
        t = time.time() - start
        sample = {
            "timestamp_ms": int(time.time() * 1000),
            "rpm": 4000 + 2500 * math.sin(t),
            "speed_kmh": 80 + 40 * math.sin(t / 2),
            "accelerator_percent": max(0.0, 60 * math.sin(t)),
            "brake_pressure_bar": max(0.0, -40 * math.sin(t)),
            "brake_percent": max(0.0, -60 * math.sin(t)),
            "steering_angle_deg": 30 * math.sin(t / 3),
            "lateral_g": 0.8 * math.sin(t / 3),
            "longitudinal_g": 0.5 * math.cos(t),
            "torque_nm": 300 + 100 * math.sin(t),
            "coolant_c": 95,
            "oil_c": 118,
            "boost_bar": 0.9,
        }
        await websocket.send(json.dumps(sample))
        await asyncio.sleep(0.1)  # 10Hz


async def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    async with websockets.serve(handler, "0.0.0.0", port):
        print(f"mock NBT server on ws://0.0.0.0:{port}")
        await asyncio.Future()


if __name__ == "__main__":
    asyncio.run(main())
