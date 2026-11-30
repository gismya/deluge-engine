"""Sends MIDI to a CoreMIDI destination from a process that stays alive: `test_midi_in --send-stdin NAME` (E24).

CoreMIDI gives a sender no delivery receipt, and a sender that disposes its port and exits right after the send can lose
the message in the MIDI server (CI's `play --midi-in` test got the note-off but not the note-on). So a test keeps one
sender open, sends lines of hex bytes through it, waits for the receiver to say the bytes arrived (with a deadline),
and only then closes it.

    with MidiSender(build_dir, name) as sender:   # raises unittest.SkipTest where CoreMIDI can't be reached
        sender.send("90 3C 64")
"""

import subprocess
import threading
import unittest

TIMEOUT_S = 30


class MidiSender:
    def __init__(self, build_dir, name, timeout=TIMEOUT_S):
        self.proc = subprocess.Popen([str(build_dir / "test_midi_in"), "--send-stdin", name], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, bufsize=1)
        self.timeout = timeout
        line = self._readline()
        if line.startswith("SKIP"):
            self.close()
            raise unittest.SkipTest(line.strip())
        if line.strip() != "ready":
            err = self.close()
            raise AssertionError(f"MIDI sender for '{name}' didn't start: {line!r} {err}")

    def _readline(self):
        """One stdout line, or AssertionError if none comes within the timeout (a stuck sender is killed)."""
        out = []
        reader = threading.Thread(target=lambda: out.append(self.proc.stdout.readline()), daemon=True)
        reader.start()
        reader.join(self.timeout)
        if reader.is_alive():
            self.proc.kill()
            raise AssertionError(f"MIDI sender said nothing in {self.timeout} s")
        return out[0]

    def send(self, hex_bytes):
        """Sends one line of hex bytes (e.g. "90 3C 64"); returns once the sender has handed them to CoreMIDI."""
        self.proc.stdin.write(hex_bytes + "\n")
        self.proc.stdin.flush()
        line = self._readline()
        if not line.startswith("sent "):
            raise AssertionError(f"MIDI sender failed on {hex_bytes!r}: {line!r} {self.close()}")

    def close(self):
        """Closes stdin (the sender disposes its port and exits); returns its stderr. Kills it past the timeout."""
        if self.proc.stderr.closed:
            return ""
        try:
            self.proc.stdin.close()
        except BrokenPipeError:
            pass
        if self.proc.poll() is None:
            try:
                self.proc.wait(timeout=self.timeout)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait()
        err = self.proc.stderr.read()
        self.proc.stdout.close()
        self.proc.stderr.close()
        return err

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()
