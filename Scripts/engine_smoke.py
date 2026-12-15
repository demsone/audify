"""CI smoke test for the Audify voice engine.

Starts audify_engine.py the way Audify.app does (serve mode over stdin/stdout),
clones the voice in a reference recording, generates speech, and checks the result.
Usage: python engine_smoke.py <engine script> <reference wav> <output wav> [expected device]
"""
import json
import subprocess
import sys
import time


def main():
    script, reference, output = sys.argv[1:4]
    expected_device = sys.argv[4] if len(sys.argv) > 4 else None
    engine = subprocess.Popen([sys.executable, "-u", script, "serve"], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=None, text=True, bufsize=1)

    def send(message):
        engine.stdin.write(json.dumps(message) + "\n")
        engine.stdin.flush()

    def wait_for(request_id):
        while True:
            line = engine.stdout.readline()
            if not line:
                raise SystemExit("engine exited early")
            message = json.loads(line)
            print("engine:", message, flush=True)
            if message.get("id") == request_id and "event" not in message:
                return message

    ready = json.loads(engine.stdout.readline())
    assert ready.get("event") == "ready", ready
    status = wait_for(send({"id": "s", "cmd": "status"}) or "s")
    assert status["ok"], status

    started = time.time()
    send({"id": "g", "cmd": "generate", "reference": reference, "out": output, "seed": 1234,
          "text": "Hello from Audify. This voice was cloned from a short reference recording.\n\nIt runs entirely on this Mac.",
          "exaggeration": 0.6, "cfgWeight": 0.5, "temperature": 0.8, "pause": 0.3})
    result = wait_for("g")
    assert result["ok"], result
    elapsed = time.time() - started

    import numpy as np
    import soundfile as sf

    samples, rate = sf.read(output, dtype="float32")
    seconds = len(samples) / rate
    rms = float(np.sqrt(np.mean(np.square(samples))))
    print("generated %.1fs of audio in %.1fs on %s (rms %.3f)" % (seconds, elapsed, result["result"]["device"], rms))
    assert seconds > 2, "generated audio is too short"
    assert rms > 0.01, "generated audio is silent"
    if expected_device:
        assert result["result"]["device"] == expected_device, result

    send({"id": "m", "cmd": "encode_mp3", "source": output, "out": output.replace(".wav", ".mp3"), "bitrate": 192})
    mp3 = wait_for("m")
    assert mp3["ok"], mp3

    send({"id": "v", "cmd": "convert", "source": output, "reference": reference, "out": output.replace(".wav", "-converted.wav")})
    converted = wait_for("v")
    assert converted["ok"], converted

    send({"id": "x", "cmd": "shutdown"})
    wait_for("x")
    engine.wait(timeout=60)
    print("engine smoke test passed")


if __name__ == "__main__":
    main()
