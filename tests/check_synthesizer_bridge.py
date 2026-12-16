"""Verify the assembled firmware, simulator protocol, and actual PCM tone samples."""

import argparse
from pathlib import Path
import struct

from tools.synthesizer import SAMPLE_RATE, Simulator


def samples_of(frames):
    pcm = b"".join(frame.pcm for frame in frames)
    return [sample for (sample,) in struct.iter_unpack("=h", pcm)]


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def verify_bridge(binary):
    with Simulator(binary) as sim:
        require(not any(samples_of([sim.step(0)])), "silence must decode to zero")
        for bit, expected_pitch in enumerate((261.63, 293.66, 329.63, 349.23, 392, 440, 493.88, 523.25)):
            frames = [sim.step(1 << bit) for _ in range(7)]
            samples = samples_of(frames[1:])
            rises = [i for i in range(1, len(samples)) if samples[i - 1] < 0 < samples[i]]
            require(len(rises) > 10, "PCM block is missing PWM transitions")
            measured = SAMPLE_RATE * (len(rises) - 1) / (rises[-1] - rises[0])
            require(abs(measured / expected_pitch - 1) < 0.012, f"Note {bit}: {measured} Hz")
        require(not any(samples_of([sim.step(0), sim.step(0)][1:])), "release must silence the output")

        recording = [sim.step(0x101)] + [sim.step(1) for _ in range(5)]
        require(all(f.mode == 1 and f.divider == 96 for f in recording), "record C4")
        rest = [sim.step(0) for _ in range(4)]
        require(all(f.mode == 1 and f.divider == 0 for f in rest), "record rest")
        note = [sim.step(32) for _ in range(7)]
        require(all(f.mode == 1 and f.divider == 57 for f in note), "record A4")
        require(sim.step(0x120).mode == 0, "stop recording")
        sim.step(0)
        playback = [sim.step(0x200)] + [sim.step(0) for _ in range(22)]
        segments = []
        for frame in playback:
            if frame.mode == 2:
                if not segments or segments[-1][0] != frame.divider:
                    segments.append([frame.divider, 0])
                segments[-1][1] += 1
        require([value for value, _ in segments] == [96, 0, 57], f"Playback order: {segments}")
        require(all(abs(length - expected) <= 1 for (_, length), expected in zip(segments, (6, 4, 7))),
                f"Playback timing: {segments}")
        require(playback[-1].mode == 0 and not any(samples_of(playback[-2:])), "playback must stop")
    print("[PASS] Synthesizer bridge (8 PCM frequencies, silence, recording, and timed playback)")


def verify_pygame(binary):
    import pygame
    from tools.synthesizer import run_window

    # Post the same KEYDOWN/KEYUP events that the live window handles.
    schedule = {
        0: (pygame.KEYDOWN, pygame.K_a),
        2: (pygame.KEYDOWN, pygame.K_r),
        3: (pygame.KEYUP, pygame.K_r),
        6: (pygame.KEYUP, pygame.K_a),
        8: (pygame.KEYDOWN, pygame.K_h),
        12: (pygame.KEYDOWN, pygame.K_r),
        13: (pygame.KEYUP, pygame.K_r),
        14: (pygame.KEYUP, pygame.K_h),
        16: (pygame.KEYDOWN, pygame.K_SPACE),
        17: (pygame.KEYUP, pygame.K_SPACE),
        34: (pygame.KEYDOWN, pygame.K_ESCAPE),
    }

    class EventDriver:
        def __init__(self, simulator):
            self.simulator = simulator
            self.frames = []

        def step(self, mask):
            frame = self.simulator.step(mask)
            self.frames.append(frame)
            event = schedule.get(len(self.frames) - 1)
            if event:
                pygame.event.post(pygame.event.Event(event[0], key=event[1]))
            return frame

    try:
        with Simulator(binary) as simulator:
            driver = EventDriver(simulator)
            run_window(pygame, driver)
        require(len(driver.frames) == 35, "Escape did not stop the keyboard loop")
        require(any(f.mode == 1 for f in driver.frames), "R did not start recording")
        playing = {f.divider for f in driver.frames if f.mode == 2}
        require(playing == {0, 96, 57}, f"Space playback: {playing}")
        require(driver.frames[-1].mode == 0, "Pygame playback did not finish")
        require(pygame.mixer.get_busy(), "pygame mixer did not queue frame audio")
    finally:
        pygame.quit()
    print("[PASS] Pygame window loop, key events and PCM audio queue")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--pygame", action="store_true")
    args = parser.parse_args()
    verify_bridge(args.binary.resolve())
    if args.pygame:
        verify_pygame(args.binary.resolve())
