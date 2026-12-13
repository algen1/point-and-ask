#!/usr/bin/env python3
"""Local Kokoro text-to-speech server for Point and Ask voice calls.

Loads the Kokoro-82M model once (Apache 2.0, runs on this Mac, no internet),
then turns text into WAV files on request. Listens on 127.0.0.1 only, on a
random port that it prints as "PORT <n>" so Hammerspoon can find it.

  POST /synth  {"text": "...", "voice": "af_bella", "speed": 1.0, "out": "/path.wav"}
  GET  /health

Exits by itself when Hammerspoon (its parent) goes away.
"""
import json
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import numpy as np
import soundfile as sf
from kokoro_onnx import Kokoro

BASE = os.path.expanduser("~/Library/Application Support/PointAsk/kokoro/models")
OUT_DIR = os.path.realpath(os.path.expanduser("~/Library/Caches/point-and-ask/tts"))

kokoro = Kokoro(os.path.join(BASE, "kokoro-v1.0.onnx"), os.path.join(BASE, "voices-v1.0.bin"))
VOICES = set(kokoro.get_voices())
lock = threading.Lock()          # one sentence at a time through the model


def lang_for(voice):
    # Voice names start with a language letter: a = American, b = British English, ...
    return {"a": "en-us", "b": "en-gb", "e": "es", "f": "fr-fr", "h": "hi",
            "i": "it", "p": "pt-br", "j": "ja", "z": "cmn"}.get(voice[:1], "en-us")


def trim(audio, rate, lead=0.02, tail=0.09):
    """Cut Kokoro's built-in silence (~50 ms before, ~270 ms after) so sentences flow."""
    loud = np.where(np.abs(audio) > 0.006)[0]
    if len(loud) == 0:
        return audio
    a = max(0, loud[0] - int(lead * rate))
    b = min(len(audio), loud[-1] + int(tail * rate))
    return audio[a:b]


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self.reply(200, {"ok": True, "voices": sorted(VOICES)})
        else:
            self.reply(404, {"error": "not found"})

    def do_POST(self):
        if self.path != "/synth":
            return self.reply(404, {"error": "not found"})
        try:
            req = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
            text = str(req.get("text", "")).strip()
            voice = str(req.get("voice", "af_bella"))
            speed = float(req.get("speed", 1.0))
            out = os.path.realpath(str(req.get("out", "")))
            if not text:
                return self.reply(400, {"error": "no text"})
            if voice not in VOICES:
                return self.reply(400, {"error": "unknown voice " + voice})
            if os.path.dirname(out) != OUT_DIR or not out.endswith(".wav"):
                return self.reply(400, {"error": "bad output path"})
            with lock:
                audio, rate = kokoro.create(text, voice=voice, speed=max(0.5, min(speed, 2.0)),
                                            lang=lang_for(voice))
            sf.write(out, trim(audio, rate), rate)
            self.reply(200, {"ok": True, "out": out})
        except Exception as e:  # report, don't crash the server
            self.reply(500, {"error": str(e)})


def watch_parent(ppid):
    while True:
        time.sleep(2)
        if os.getppid() != ppid:
            os._exit(0)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=watch_parent, args=(os.getppid(),), daemon=True).start()
    print("PORT %d" % server.server_address[1], flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
