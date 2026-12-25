import math
import struct
import sys
import wave

RATE = 16000
TONES = (1000, 5000)


def level(samples: tuple[int, ...], frequency: int) -> float:
    step = 2 * math.pi * frequency / RATE
    real = sum(v * math.cos(step * i) for i, v in enumerate(samples))
    imaginary = sum(v * math.sin(step * i) for i, v in enumerate(samples))
    return 2 * math.hypot(real, imaginary) / len(samples)


def make(path: str) -> None:
    samples = [0] * RATE + [
        int(sum(6000 * math.sin(2 * math.pi * f * i / RATE) for f in TONES))
        for i in range(RATE * 3)
    ]
    with wave.open(path, "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(struct.pack(f"<{len(samples)}h", *samples))


def check(path: str) -> None:
    if path.endswith(".raw"):
        with open(path, "rb") as raw:
            data = raw.read()
    else:
        with wave.open(path) as recording:
            assert recording.getframerate() == RATE, recording.getframerate()
            data = recording.readframes(recording.getnframes())
    samples = struct.unpack(f"<{len(data) // 2}h", data[: len(data) // 2 * 2])
    onset = next((i for i, v in enumerate(samples) if abs(v) > 1500), None)
    assert onset is not None, f"{path} is silent"
    middle = samples[onset + RATE // 2 : onset + RATE * 3 // 2]
    levels = {f: round(level(middle, f)) for f in TONES}
    print(path, f"onset={onset * 1000 // RATE}ms", levels)
    assert min(levels.values()) > 1000, levels


{"make": make, "check": check}[sys.argv[1]](sys.argv[2])
