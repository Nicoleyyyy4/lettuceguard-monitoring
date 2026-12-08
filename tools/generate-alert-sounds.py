"""Generate LettuceGuard's original tones, without recordings or sample libraries."""
from pathlib import Path
import math
import struct
import wave

output = Path(__file__).resolve().parents[1] / "android/app/src/main/res/raw"
output.mkdir(parents=True, exist_ok=True)
rate = 22050
for name, duration in (("warning", 2.5), ("critical", 2.7), ("emergency", 2.7)):
    frames = bytearray()
    period = {"warning": 0.65, "critical": 0.38, "emergency": 0.21}[name]
    for index in range(int(duration * rate)):
        time = index / rate
        phase = time % period
        frequency = (
            660 if name == "warning" else
            (880 if int(time / period) % 2 == 0 else 1175) if name == "critical" else
            1000 + 450 * math.sin(2 * math.pi * 4 * time)
        )
        envelope = (min(1, phase / 0.012, max(0, (period * 0.72 - phase) / 0.018))
                    if phase < period * 0.72 else 0)
        frames.extend(struct.pack("<h", int(0.36 * 32767 * envelope *
                                            math.sin(2 * math.pi * frequency * time))))
    with wave.open(str(output / f"lg_{name}.wav"), "wb") as sound:
        sound.setnchannels(1)
        sound.setsampwidth(2)
        sound.setframerate(rate)
        sound.writeframes(frames)
