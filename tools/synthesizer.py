"""Play the Verilog synthesizer using a pygame keyboard and PCM output."""

import argparse
from dataclasses import dataclass
from pathlib import Path
from queue import Empty, Queue
import re
import struct
import subprocess
import sys
from threading import Thread
from time import monotonic


ROOT = Path(__file__).resolve().parents[1]
SAMPLE_RATE = 25_000
SAMPLES = 500
PCM_AMPLITUDE = 6200
NOTES = ("C4", "D4", "E4", "F4", "G4", "A4", "B4", "C5")
DIVIDERS = (96, 85, 76, 72, 64, 57, 51, 48)
KEY_LABELS = "ASDFGHJK"
MODES = ("Live", "Recording", "Playback", "Memory full")
FRAME = re.compile(r"FRAME ([0-9a-f]{4}) ([0-9a-f]{4}) ([0-9a-f]{250})", re.IGNORECASE)


@dataclass(frozen=True)
class AudioFrame:
    mode: int
    divider: int
    pcm: bytes


def decode_frame(line):
    match = FRAME.fullmatch(line)
    if not match:
        raise RuntimeError(f"Unexpected simulator reply: {line[:100]}")
    mode, divider = (int(value, 16) for value in match.groups()[:2])
    if mode >= len(MODES):
        raise RuntimeError(f"Unknown instrument mode {mode}")

    levels = (0, -PCM_AMPLITUDE, PCM_AMPLITUDE)
    codes = [byte >> shift & 3 for byte in bytes.fromhex(match[3]) for shift in (6, 4, 2, 0)]
    if 3 in codes:
        raise RuntimeError("Invalid PWM sample code")
    # pygame expects native-endian, signed 16-bit samples.
    pcm = struct.pack(f"={SAMPLES}h", *(levels[code] for code in codes))
    return AudioFrame(mode, divider, pcm)


class Simulator:
    def __init__(self, binary, wave=False, cwd=ROOT, timeout=5):
        self.command = ["vvp", "-n", str(binary)]
        if wave:
            self.command.append("+wave")
        self.cwd = cwd
        self.timeout = timeout
        self.responses = Queue()

    def _read_output(self):
        for line in self.process.stdout:
            self.responses.put(line.strip())
        self.responses.put(None)

    def _reply(self):
        while True:
            try:
                line = self.responses.get(timeout=self.timeout)
            except Empty as exc:
                raise RuntimeError("Simulator reply timed out") from exc
            if line is None:
                raise RuntimeError("Simulator closed its output")
            if not line.startswith("VCD info:"):
                return line

    def __enter__(self):
        self.process = subprocess.Popen(
            self.command, cwd=self.cwd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace", bufsize=1,
        )
        self.reader = Thread(target=self._read_output, daemon=True)
        self.reader.start()
        try:
            hello = self._reply()
            if hello != f"SYNTH 1 {SAMPLES}":
                raise RuntimeError(f"Simulator could not start: {hello}")
        except BaseException:
            self.close()
            raise
        return self

    def step(self, key_mask):
        if not 0 <= key_mask <= 0xFFFF:
            raise ValueError("key mask must fit in 16 bits")
        self.process.stdin.write(f"STEP {key_mask:04x}\n")
        self.process.stdin.flush()
        return decode_frame(self._reply())

    def close(self):
        try:
            if self.process.poll() is None:
                try:
                    self.process.stdin.write("QUIT\n")
                    self.process.stdin.flush()
                except OSError:
                    pass
                try:
                    self.process.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    self.process.kill()
                    self.process.wait()
        finally:
            try:
                self.process.stdin.close()
            except OSError:
                pass
            self.reader.join(timeout=2)
            self.process.stdout.close()

    def __exit__(self, exc_type, exc_value, traceback):
        self.close()


class Keyboard:
    """Keep rapid taps until the next sample and clear keys if focus is lost."""

    def __init__(self, mapping):
        self.mapping = mapping
        self.held = set()
        self.tapped = set()

    def press(self, key):
        if key in self.mapping and key not in self.held:
            self.held.add(key)
            self.tapped.add(key)

    def release(self, key):
        self.held.discard(key)

    def clear(self):
        self.held.clear()
        self.tapped.clear()

    def sample(self):
        mask = sum(self.mapping[key] for key in self.held | self.tapped)
        self.tapped.clear()
        return mask


def keyboard_for(pygame):
    keys = [getattr(pygame, f"K_{label.lower()}") for label in KEY_LABELS]
    return Keyboard({key: 1 << bit for bit, key in enumerate(keys + [pygame.K_r, pygame.K_SPACE])})


def draw(pygame, screen, fonts, mode, divider):
    title, normal, small = fonts
    screen.fill("#111827")

    def label(value, font, color, pos):
        screen.blit(font.render(value, True, color), pos)

    label("Digital synthesizer", title, "#F9FAFB", (32, 27))
    colors = ("#9DD7C6", "#FBA8A2", "#A9CBFF", "#FCD48F")
    label(MODES[mode], normal, colors[mode], (34, 86))
    sounding = NOTES[DIVIDERS.index(divider)] if divider in DIVIDERS else None
    description = f"{sounding}     {SAMPLE_RATE / divider:.1f} Hz     DIV {divider}" if sounding else "Silence"
    label(description, normal, "#E4EAF4", (244, 86))

    for index, (key, note) in enumerate(zip(KEY_LABELS, NOTES)):
        x = 32 + index * 90
        fill = "#95D8C8" if divider == DIVIDERS[index] else "#F1F4F9"
        pygame.draw.rect(screen, fill, (x, 133, 82, 155), border_radius=8)
        label(note, normal, "#17263A", (x + 21, 182))
        label(key, small, "#304864", (x + 34, 242))

    label("R   Record / stop        SPACE   Play / stop        ESC   Exit", normal, "#E4EAF4", (34, 324))
    pygame.display.flip()


def run_window(pygame, simulator):
    pygame.display.init()
    pygame.font.init()
    pygame.mixer.init(SAMPLE_RATE, -16, 1, 256, allowedchanges=0)
    if pygame.mixer.get_init() != (SAMPLE_RATE, -16, 1):
        raise RuntimeError("Audio mixer did not open the requested PCM format")
    screen = pygame.display.set_mode((776, 376))
    pygame.display.set_caption("Digital synthesizer")
    fonts = tuple(pygame.font.SysFont("Segoe UI", pts) for pts in (38, 22, 18))
    channel = pygame.mixer.Channel(0)
    keyboard = keyboard_for(pygame)
    state = (0, 0)
    draw(pygame, screen, fonts, *state)
    running = True
    last_frame = monotonic()
    while running:
        for event in pygame.event.get():
            if event.type == pygame.QUIT or (event.type == pygame.KEYDOWN and event.key == pygame.K_ESCAPE):
                running = False
            elif event.type == pygame.KEYDOWN:
                keyboard.press(event.key)
            elif event.type == pygame.KEYUP:
                keyboard.release(event.key)
            elif event.type == pygame.WINDOWFOCUSLOST:
                keyboard.clear()
        if not running:
            break
        busy = channel.get_busy()
        if not busy or channel.get_queue() is None:
            frame = simulator.step(keyboard.sample())
            sound = pygame.mixer.Sound(buffer=frame.pcm)
            if busy:
                channel.queue(sound)
            else:
                channel.play(sound)
            last_frame = monotonic()
            new_state = (frame.mode, frame.divider)
            if new_state != state:
                state = new_state
                draw(pygame, screen, fonts, *state)
        else:
            if monotonic() - last_frame > 1:
                raise RuntimeError("Audio playback stopped consuming samples")
            pygame.time.wait(1)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=ROOT / "sim/synthesizer_bridge.vvp")
    parser.add_argument("--wave", action="store_true")
    args = parser.parse_args(argv)
    try:
        import pygame
    except ImportError:
        print("Install pygame with: python -m pip install pygame==2.6.1", file=sys.stderr)
        return 1

    try:
        with Simulator(args.binary.resolve(), args.wave) as simulator:
            run_window(pygame, simulator)
    except (OSError, RuntimeError, pygame.error) as exc:
        print(f"Synthesizer: {exc}", file=sys.stderr)
        return 1
    finally:
        pygame.quit()
    return 0


if __name__ == "__main__":
    sys.exit(main())
