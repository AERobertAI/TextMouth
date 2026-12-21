"""Write TextMouth's original mono PCM cues, or check committed files without playback."""

import argparse
import io
import math
from pathlib import Path
import struct
import wave

RATE = 16000
FOLDER = Path(__file__).resolve().parents[1] / "TextMouth" / "Sounds"
# Each entry gives milliseconds per note and pitches in Hz. Keep the two
# directions of a gesture identical in rhythm, register and loudness.
SCORES = {
    "twoUp": (90, (480, 720)),
    "twoDown": (90, (720, 480)),
    "threeUp": (55, (640, 800, 960)),
    "threeDown": (55, (960, 800, 640)),
    "highUp": (125, (960, 1280)),
    "highDown": (125, (1280, 960)),
    "lowTone": (180, (400,)),
    "highTone": (150, (1200,)),
    "doubleTap": (60, (560, 560)),
    "tripleTap": (65, (1040, 1040, 1040)),
    "peak": (95, (600, 1000, 600)),
    "dip": (95, (900, 450, 900)),
}


def weighting(hz):
    """Linear A-weighting at a pure tone's frequency, normalized near 1 kHz."""
    square = hz * hz
    return (10 ** 0.1 * 12194**2 * square**2 /
            ((square + 20.6**2) * (square + 12194**2) *
             math.sqrt((square + 107.7**2) * (square + 737.9**2))))


def note(milliseconds, hz):
    """A sine with a 4 ms attack and a rounded release on every note boundary."""
    count = RATE * milliseconds // 1000
    values = []
    for i in range(count):
        ramp = min(1, i / (RATE * .004), (count - 1 - i) / (count * .38))
        envelope = math.sin(math.pi * ramp / 2) ** 2
        values.append(envelope * math.sin(math.tau * hz * i / RATE))
    # Match weighted RMS (-18 dBFS) across pitches, even for the short taps.
    rms = math.sqrt(sum(x*x for x in values) / count)
    gain = 32768 * 10 ** (-18 / 20) / (rms * weighting(hz))
    return [round(x * gain) for x in values]


def render(milliseconds, pitches):
    """Make the canonical 44-byte WAVE header followed by little-endian samples."""
    samples = [x for hz in pitches for x in note(milliseconds, hz)]
    output = io.BytesIO()
    with wave.open(output, "wb") as sound:
        sound.setparams((1, 2, RATE, 0, "NONE", ""))
        sound.writeframes(struct.pack(f"<{len(samples)}h", *samples))
    return output.getvalue()


def main():
    """Regenerate the resources or compare every byte to the score."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    checking = parser.parse_args().check
    if not checking:
        FOLDER.mkdir(exist_ok=True)
    total = 0
    for name, score in SCORES.items():
        path = FOLDER / f"tm-{name}.wav"
        data = render(*score)
        if checking:
            if path.read_bytes() != data:
                raise SystemExit(f"Regenerate {path.name}")
        else:
            path.write_bytes(data)
        total += len(data)
    print(f"{len(SCORES)} sounds, {total} bytes")
    if total >= 250000:
        raise SystemExit("Sound budget exceeded")


if __name__ == "__main__":
    main()
