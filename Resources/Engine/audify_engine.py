#!/usr/bin/env python3
"""Audify voice engine.

Audify.app installs this script with its own private Python runtime and starts it
invisibly. It speaks newline-delimited JSON: one request per line on stdin, one
response or event per line on stdout. Everything else (library chatter, logs)
goes to stderr, which Audify keeps in the engine log.

Requests carry an "id" and a "cmd". Commands:
  status     -> device, versions, whether the model is loaded
  load       -> load the voice model now (otherwise it loads on first use)
  generate   -> text + reference voice -> WAV file
  convert    -> source audio + reference voice -> WAV file (voice conversion)
  cancel     -> stop the running generate/convert between sentences
  shutdown   -> exit

Command-line modes: serve (default), download, check, selftest.
"""

import json
import os
import queue
import random
import re
import sys
import threading
import time
import traceback

PROTOCOL = 1
MODEL_REPO = "ResembleAI/chatterbox"
MODEL_FILES = ["ve.safetensors", "t3_cfg.safetensors", "s3gen.safetensors", "tokenizer.json", "conds.pt"]

_protocol_out = sys.stdout
sys.stdout = sys.stderr  # keep the protocol channel clean of library prints
_out_lock = threading.Lock()


def send(message):
    line = json.dumps(message, ensure_ascii=False)
    with _out_lock:
        _protocol_out.write(line + "\n")
        _protocol_out.flush()


def log(*parts):
    print("[audify-engine]", *parts, file=sys.stderr, flush=True)


# ---------------------------------------------------------------------------
# Text handling (no heavy imports so it can be tested anywhere)
# ---------------------------------------------------------------------------

_SENTENCE_END = re.compile(r"(?<=[.!?…])\s+|(?<=[.!?…][\"'”’)\]])\s+")
_SOFT_BREAK = re.compile(r"(?<=[,;:—])\s+")


def _split_long(sentence, max_chars):
    if len(sentence) <= max_chars:
        return [sentence]
    pieces, current = [], ""
    for part in _SOFT_BREAK.split(sentence):
        if len(part) > max_chars:
            words, part_chunk = part.split(" "), ""
            for word in words:
                candidate = (part_chunk + " " + word).strip()
                if len(candidate) > max_chars and part_chunk:
                    pieces.append(part_chunk)
                    part_chunk = word
                else:
                    part_chunk = candidate
            part = part_chunk
        candidate = (current + " " + part).strip()
        if len(candidate) > max_chars and current:
            pieces.append(current)
            current = part
        else:
            current = candidate
    if current:
        pieces.append(current)
    return pieces


def split_text(text, max_chars=280):
    """Split a script into speakable chunks.

    Returns a list of (chunk, pause_weight). pause_weight is 1.0 after a
    sentence group and 2.0 at the end of a paragraph, 0.0 for the last chunk.
    """
    text = (text or "").replace("\r\n", "\n").replace("\r", "\n")
    paragraphs = [re.sub(r"\s+", " ", p).strip() for p in re.split(r"\n\s*\n", text)]
    paragraphs = [p for p in paragraphs if p]
    chunks = []
    for p_index, paragraph in enumerate(paragraphs):
        sentences = [s.strip() for s in _SENTENCE_END.split(paragraph) if s.strip()]
        pieces = []
        for sentence in sentences:
            pieces.extend(_split_long(sentence, max_chars))
        merged, current = [], ""
        for piece in pieces:
            candidate = (current + " " + piece).strip()
            if current and len(candidate) > max_chars:
                merged.append(current)
                current = piece
            else:
                current = candidate
        if current:
            merged.append(current)
        for m_index, chunk in enumerate(merged):
            last_in_paragraph = m_index == len(merged) - 1
            chunks.append([chunk, 2.0 if last_in_paragraph else 1.0])
    if chunks:
        chunks[-1][1] = 0.0
    return [(c, w) for c, w in chunks]


# ---------------------------------------------------------------------------
# Model handling
# ---------------------------------------------------------------------------


class Cancelled(Exception):
    pass


def macos_version():
    """(major, minor) of the running macOS, or None off macOS."""
    import platform

    release = platform.mac_ver()[0]
    if not release:
        return None
    parts = (release.split(".") + ["0"])[:2]
    try:
        return int(parts[0]), int(parts[1])
    except ValueError:
        return None


def vocoder_can_use_gpu():
    """PyTorch refuses MPS convolutions with any dimension above 65536 on macOS
    before 15.1. Chatterbox's vocoder (s3gen) hits that for any clip longer than
    about 2.7 s, so on those systems it runs on the CPU while the language model
    (t3, the slow part) stays on the GPU."""
    forced = os.environ.get("AUDIFY_VOCODER_DEVICE")
    if forced:
        return forced != "cpu"
    version = macos_version()
    return version is None or version >= (15, 1)


def is_mps_error(error):
    text = str(error)
    return "MPS" in text or "mps" in text


class Engine:
    def __init__(self):
        self.tts = None
        self.vc = None
        self.device = None
        self.split = False  # True when the vocoder runs on the CPU and t3 on the GPU
        self.reference_key = None
        self.vc_reference_key = None
        self.cancel_event = threading.Event()

    # -- setup ------------------------------------------------------------
    def pick_device(self):
        import torch

        forced = os.environ.get("AUDIFY_DEVICE")
        if forced:
            return forced
        if torch.backends.mps.is_available():
            return "mps"
        return "cpu"

    def load_tts(self, request_id=None, device=None):
        if self.tts is not None:
            return self.tts
        import torch
        from chatterbox.tts import ChatterboxTTS

        device = device or self.pick_device()
        send({"id": request_id, "event": "status", "message": "Loading the voice model…"})
        started = time.time()
        try:
            self.tts = ChatterboxTTS.from_pretrained(device=device)
            self.device = device
        except Exception as error:  # MPS can fail on some setups: fall back honestly
            if device == "cpu":
                raise
            log("Loading on", device, "failed, using CPU:", repr(error))
            send({"id": request_id, "event": "warning",
                  "message": "The graphics processor could not run the model, so Audify is using the CPU. Generation will be slower."})
            self.tts = ChatterboxTTS.from_pretrained(device="cpu")
            self.device = "cpu"
        self.split = False
        self.reference_key = None
        if self.device == "mps" and not vocoder_can_use_gpu():
            self.split_vocoder()
        log("Model loaded on", self.device_label(), "in", round(time.time() - started, 1), "s; torch", torch.__version__)
        return self.tts

    def split_vocoder(self):
        """Keeps t3 on the GPU and moves the vocoder and speaker encoder to the CPU."""
        if self.split or self.tts is None:
            return
        tts = self.tts
        tts.s3gen.to("cpu")
        tts.ve.to("cpu")
        original = tts.s3gen.inference

        def inference(speech_tokens, *args, **kwargs):
            return original(speech_tokens.to("cpu"), *args, **kwargs)

        tts.s3gen.inference = inference
        self.split = True
        self.reference_key = None
        log("Vocoder on CPU, language model on", self.device, "(macOS", macos_version(), ")")

    def device_label(self):
        if self.device == "mps" and self.split:
            return "mps+cpu"
        return self.device

    def prepare_conditionals(self, reference, exaggeration):
        tts = self.tts
        if not self.split:
            tts.prepare_conditionals(reference, exaggeration=exaggeration)
            return
        # The reference is analysed by the vocoder's tokenizer and the speaker
        # encoder, both on the CPU now; only t3's part goes back to the GPU.
        tts.device = "cpu"
        try:
            tts.prepare_conditionals(reference, exaggeration=exaggeration)
        finally:
            tts.device = self.device
        tts.conds.t3 = tts.conds.t3.to(device=self.device)

    def step_down(self, request_id, error):
        """After a GPU failure: first move the vocoder to the CPU, then everything."""
        log("GPU step failed:", repr(error))
        if self.device == "mps" and not self.split:
            self.split_vocoder()
            send({"id": request_id, "event": "warning",
                  "message": "Part of the voice model now runs on the CPU on this version of macOS. Generation still works."})
            return
        self.tts = None
        try:
            import gc
            import torch

            gc.collect()
            torch.mps.empty_cache()
        except Exception:
            pass
        self.load_tts(request_id, device="cpu")
        send({"id": request_id, "event": "warning",
              "message": "The graphics processor could not run the model, so Audify is using the CPU. Generation will be slower."})

    def with_gpu_fallback(self, request_id, action):
        while True:
            try:
                return action()
            except Cancelled:
                raise
            except Exception as error:
                if self.device == "cpu" or not is_mps_error(error):
                    raise
                self.step_down(request_id, error)

    def load_vc(self, request_id=None, device=None):
        if self.vc is not None:
            return self.vc
        from chatterbox.vc import ChatterboxVC

        # Conversion is all vocoder, so it follows the vocoder's device.
        device = device or (self.pick_device() if vocoder_can_use_gpu() else "cpu")
        send({"id": request_id, "event": "status", "message": "Loading voice conversion…"})
        try:
            self.vc = ChatterboxVC.from_pretrained(device=device)
        except Exception as error:
            if device == "cpu":
                raise
            log("VC on", device, "failed, using CPU:", repr(error))
            self.vc = ChatterboxVC.from_pretrained(device="cpu")
        return self.vc

    # -- helpers ----------------------------------------------------------
    @staticmethod
    def seed_everything(seed):
        import numpy as np
        import torch

        random.seed(seed)
        np.random.seed(seed % (2 ** 32))
        torch.manual_seed(seed)

    def check_cancel(self):
        if self.cancel_event.is_set():
            raise Cancelled()

    @staticmethod
    def write_wav(path, samples, sample_rate):
        import soundfile as sf

        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        tmp = path + ".partial.wav"
        sf.write(tmp, samples, sample_rate, subtype="PCM_24")
        os.replace(tmp, path)

    # -- commands ---------------------------------------------------------
    def status(self, request):
        info = {"protocol": PROTOCOL, "loaded": self.tts is not None, "device": self.device_label(),
                "vocoderOnGPU": vocoder_can_use_gpu()}
        try:
            import torch
            import chatterbox  # noqa: F401
            from importlib.metadata import version

            import lameenc  # noqa: F401  (MP3 export)
            import perth

            info["torch"] = torch.__version__
            info["chatterbox"] = version("chatterbox-tts")
            info["mps"] = bool(torch.backends.mps.is_available())
            if perth.PerthImplicitWatermarker is None:
                info["importError"] = "The audio watermark component did not load (perth)."
        except Exception as error:
            info["importError"] = repr(error)
        return info

    def load(self, request):
        self.load_tts(request.get("id"))
        return {"device": self.device_label()}

    def generate(self, request):
        import numpy as np

        request_id = request.get("id")
        text = request.get("text", "")
        reference = request.get("reference")
        out_path = request["out"]
        if reference and not os.path.exists(reference):
            raise FileNotFoundError("The reference recording for this voice is missing: " + reference)
        chunks = split_text(text, int(request.get("maxChars", 280)))
        if not chunks:
            raise ValueError("There is no text to speak.")

        self.load_tts(request_id)
        exaggeration = float(request.get("exaggeration", 0.5))
        cfg_weight = float(request.get("cfgWeight", 0.5))
        temperature = float(request.get("temperature", 0.8))
        pause = max(0.0, float(request.get("pause", 0.35)))
        seed = int(request.get("seed", random.randint(1, 2 ** 31 - 1)))
        self.seed_everything(seed)

        def ensure_conditionals():
            if not reference:
                return
            key = (reference, os.path.getmtime(reference))
            if key != self.reference_key:
                send({"id": request_id, "event": "status", "message": "Learning the voice from its reference…"})
                self.prepare_conditionals(reference, exaggeration)
                self.reference_key = key

        def speak(chunk):
            ensure_conditionals()
            return self.tts.generate(chunk, exaggeration=exaggeration, cfg_weight=cfg_weight, temperature=temperature)

        self.with_gpu_fallback(request_id, ensure_conditionals)
        sr = self.tts.sr
        pieces = []
        started = time.time()
        for index, (chunk, pause_weight) in enumerate(chunks):
            self.check_cancel()
            send({"id": request_id, "event": "progress", "done": index, "total": len(chunks),
                  "message": "Speaking part %d of %d" % (index + 1, len(chunks))})
            wav = self.with_gpu_fallback(request_id, lambda: speak(chunk))
            samples = wav.squeeze(0).detach().cpu().numpy().astype("float32")
            pieces.append(samples)
            if pause_weight > 0 and pause > 0:
                pieces.append(np.zeros(int(sr * pause * pause_weight), dtype="float32"))
        self.check_cancel()
        audio = np.concatenate(pieces) if pieces else np.zeros(1, dtype="float32")
        peak = float(np.max(np.abs(audio))) if audio.size else 0.0
        if peak > 0.99:
            audio = audio * (0.99 / peak)
        self.write_wav(out_path, audio, sr)
        send({"id": request_id, "event": "progress", "done": len(chunks), "total": len(chunks), "message": "Finishing"})
        return {"path": out_path, "duration": round(len(audio) / sr, 3), "sampleRate": sr,
                "device": self.device_label(), "parts": len(chunks), "seed": seed,
                "seconds": round(time.time() - started, 2)}

    def encode_mp3(self, request):
        """Encodes a WAV file to MP3 with LAME (lameenc)."""
        import lameenc
        import numpy as np
        import soundfile as sf

        source = request["source"]
        out_path = request["out"]
        bitrate = int(request.get("bitrate", 192))
        samples, sample_rate = sf.read(source, dtype="float32", always_2d=True)
        channels = min(2, samples.shape[1])
        pcm = (np.clip(samples[:, :channels], -1, 1) * 32767).astype("<i2")
        encoder = lameenc.Encoder()
        encoder.set_bit_rate(bitrate)
        encoder.set_in_sample_rate(int(sample_rate))
        encoder.set_channels(channels)
        encoder.set_quality(2)
        data = encoder.encode(pcm.tobytes()) + encoder.flush()
        tmp = out_path + ".partial"
        with open(tmp, "wb") as handle:
            handle.write(data)
        os.replace(tmp, out_path)
        return {"path": out_path, "duration": round(len(samples) / sample_rate, 3)}

    def convert(self, request):
        request_id = request.get("id")
        source = request["source"]
        reference = request["reference"]
        out_path = request["out"]
        for path in (source, reference):
            if not os.path.exists(path):
                raise FileNotFoundError("Audio file is missing: " + path)
        self.load_vc(request_id)
        self.check_cancel()
        send({"id": request_id, "event": "progress", "done": 0, "total": 1, "message": "Converting the voice"})

        def run():
            key = (reference, os.path.getmtime(reference))
            if key != self.vc_reference_key:
                self.vc.set_target_voice(reference)
                self.vc_reference_key = key
            return self.vc.generate(source)

        try:
            wav = run()
        except Exception as error:
            if not is_mps_error(error):
                raise
            log("Conversion on GPU failed, using CPU:", repr(error))
            self.vc = None
            self.vc_reference_key = None
            self.load_vc(request_id, device="cpu")
            wav = run()
        vc = self.vc
        samples = wav.squeeze(0).detach().cpu().numpy().astype("float32")
        self.write_wav(out_path, samples, vc.sr)
        return {"path": out_path, "duration": round(len(samples) / vc.sr, 3), "sampleRate": vc.sr}


# ---------------------------------------------------------------------------
# Modes
# ---------------------------------------------------------------------------


def serve():
    engine = Engine()
    work = queue.Queue()

    def worker():
        while True:
            request = work.get()
            if request is None:
                return
            request_id = request.get("id")
            command = request.get("cmd")
            engine.cancel_event.clear()
            try:
                handler = {"status": engine.status, "load": engine.load,
                           "generate": engine.generate, "convert": engine.convert,
                           "encode_mp3": engine.encode_mp3}.get(command)
                if handler is None:
                    raise ValueError("Unknown command: %s" % command)
                result = handler(request)
                send({"id": request_id, "ok": True, "result": result})
            except Cancelled:
                send({"id": request_id, "ok": False, "cancelled": True, "error": "Stopped."})
            except Exception as error:
                log(traceback.format_exc())
                send({"id": request_id, "ok": False, "error": str(error) or repr(error)})

    thread = threading.Thread(target=worker, daemon=True)
    thread.start()
    send({"event": "ready", "protocol": PROTOCOL, "pid": os.getpid()})

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
        except ValueError:
            send({"ok": False, "error": "Malformed request"})
            continue
        command = request.get("cmd")
        if command == "cancel":
            engine.cancel_event.set()
            send({"id": request.get("id"), "ok": True, "result": {}})
        elif command == "shutdown":
            work.put(None)
            thread.join()
            send({"id": request.get("id"), "ok": True, "result": {}})
            return
        else:
            work.put(request)
    work.put(None)
    thread.join()


def download():
    from huggingface_hub import hf_hub_download

    for index, name in enumerate(MODEL_FILES):
        send({"event": "progress", "done": index, "total": len(MODEL_FILES), "message": "Downloading " + name})
        hf_hub_download(repo_id=MODEL_REPO, filename=name)
    send({"event": "progress", "done": len(MODEL_FILES), "total": len(MODEL_FILES), "message": "Model downloaded"})
    send({"ok": True, "result": {"files": MODEL_FILES}})


def check():
    engine = Engine()
    result = engine.status({})
    send({"ok": "importError" not in result, "result": result})
    return 0 if "importError" not in result else 1


def selftest():
    cases = [
        ("Hello there. How are you?", 1),
        ("One.\n\nTwo.", 2),
        ("", 0),
        ("word " * 200, None),
    ]
    for text, expected in cases:
        chunks = split_text(text, 120)
        if expected is not None:
            assert len(chunks) == expected, (text, chunks)
        assert all(len(c) <= 120 for c, _ in chunks), chunks
        if chunks:
            assert chunks[-1][1] == 0.0
    two = split_text("First paragraph here.\n\nSecond one.", 280)
    assert two[0][1] == 2.0, two
    long_sentence = "This clause keeps going, and going, and going; " * 20
    assert all(len(c) <= 280 for c, _ in split_text(long_sentence)), "long sentence not split"
    quoted = split_text('She said "stop." Then left.', 20)
    assert quoted[0][0] == 'She said "stop."', quoted
    send({"ok": True, "result": "selftest passed"})
    return 0


def main(argv):
    os.environ.setdefault("PYTORCH_ENABLE_MPS_FALLBACK", "1")
    os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")
    os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")
    mode = argv[1] if len(argv) > 1 else "serve"
    try:
        if mode == "serve":
            serve()
            return 0
        if mode == "download":
            download()
            return 0
        if mode == "check":
            return check()
        if mode == "selftest":
            return selftest()
        send({"ok": False, "error": "Unknown mode " + mode})
        return 2
    except Exception as error:
        log(traceback.format_exc())
        send({"ok": False, "error": str(error) or repr(error)})
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
