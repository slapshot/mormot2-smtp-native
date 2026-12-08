"""Independent TCP fixture: loopback only, no SMTP delivery, no credentials."""
import os
import pathlib
import socket
import subprocess
import sys
import threading
import time
import unittest

BIN = pathlib.Path(sys.argv.pop(1)).resolve()
EVIDENCE = pathlib.Path(sys.argv.pop(1)).resolve()


class WireTests(unittest.TestCase):
    def exercise(self, name, greeting, reply=None, budget=1500, delay=0, disconnect_ok=False):
        errors = []
        wire = []
        listener = socket.socket()
        listener.bind(("127.0.0.1", 0))
        listener.listen(1)
        listener.settimeout(4)
        port = listener.getsockname()[1]

        def server():
            try:
                with listener.accept()[0] as conn:
                    conn.settimeout(3)
                    for chunk in greeting:
                        conn.sendall(chunk)
                        if delay:
                            time.sleep(delay)
                    if reply is not None:
                        data = b""
                        while not data.endswith(b"\r\n") and len(data) < 512:
                            chunk = conn.recv(512)
                            if not chunk:
                                break
                            data += chunk
                        wire.append(data)
                        for chunk in reply:
                            conn.sendall(chunk)
            except (BrokenPipeError, ConnectionResetError) as exc:
                if not disconnect_ok:
                    errors.append(repr(exc))
            except Exception as exc:
                errors.append(repr(exc))
            finally:
                listener.close()

        thread = threading.Thread(target=server)
        thread.start()
        heap = EVIDENCE / (name + "-heap.log")
        heap.unlink(missing_ok=True)
        start = time.monotonic()
        try:
            proc = subprocess.run(
                [str(BIN), "--probe", str(port), str(budget)],
                capture_output=True, text=True, timeout=6,
                env={**os.environ, "HEAPTRC": "log=" + str(heap)},
                cwd=EVIDENCE,
            )
            proc.elapsed = time.monotonic()-start
        finally:
            thread.join(5)
            self.assertFalse(thread.is_alive(), "fixture did not stop")
        (EVIDENCE / (name + ".log")).write_text(proc.stdout + proc.stderr)
        self.assertEqual(errors, [])
        self.assertIn("0 unfreed memory blocks", heap.read_text())
        return proc, wire

    def test_fragmented_greeting_and_multiline(self):
        proc, wire = self.exercise("fragment", [b"220 fixt", b"ure\r", b"\n"],
                                   [b"250-fixture\r\n", b"250 STARTTLS\r\n"], delay=.01)
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertEqual(wire, [b"EHLO fixture.invalid\r\n"])
        self.assertIn("PROBE_OK", proc.stdout)

    def test_bad_line(self):
        proc, _ = self.exercise("bad-line", [b"220 bad\n"])
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("PARSE_ERROR", proc.stdout)

    def test_oversize(self):
        proc, _ = self.exercise("oversize", [b"220 " + b"x"*507 + b"\r\n"])
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("PARSE_ERROR", proc.stdout)

    def test_eof_mid_reply(self):
        proc, _ = self.exercise("eof", [b"220 incom"])
        self.assertNotEqual(proc.returncode, 0)
        self.assertNotIn("REPLY 220", proc.stdout)

    def test_slow_drip_global_budget(self):
        # Every fragment arrives within the original timeout, but the
        # complete reply takes longer than the absolute budget.
        proc, _ = self.exercise("slow-drip", [b"220 "]+[b"x"]*10+[b"\r\n"],
                                budget=220, delay=.08, disconnect_ok=True)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("IO 1", proc.stdout)
        self.assertLess(proc.elapsed, .9)

    def test_timeout(self):
        proc, _ = self.exercise("timeout", [b"220 incom"], budget=100, delay=.4)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("IO 1", proc.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
