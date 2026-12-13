#!/bin/bash
# Installs Bella, the Kokoro-82M voice (Apache 2.0), for Point and Ask voice calls.
# Everything goes into ~/Library/Application Support/PointAsk/kokoro (about 900 MB):
#   uv           a small tool that fetches Python and the voice packages
#   venv         Python 3.12 with kokoro-onnx
#   models       the Kokoro model and voices, checked against known checksums
# Prints "STEP <n>/4 <text>" lines for the Settings window. Safe to run again.
set -euo pipefail

ROOT="${POINTASK_KOKORO:-$HOME/Library/Application Support/PointAsk/kokoro}"
UV_VERSION="0.13.15"
MODELS="https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1"
mkdir -p "$ROOT/models" "$ROOT/bin"
cd "$ROOT"

fetch() {  # fetch <url> <file> <sha256>
  local url="$1" out="$2" sum="$3"
  if [ -f "$out" ] && [ "$(shasum -a 256 "$out" | cut -d' ' -f1)" = "$sum" ]; then return 0; fi
  curl -fsSL --retry 3 -o "$out.part" "$url"
  local got; got="$(shasum -a 256 "$out.part" | cut -d' ' -f1)"
  if [ "$got" != "$sum" ]; then rm -f "$out.part"; echo "Checksum mismatch for $out" >&2; exit 1; fi
  mv "$out.part" "$out"
}

echo "STEP 1/4 Getting the installer tool"
if [ "$(uname -m)" = "arm64" ]; then
  ARCH="aarch64"; UV_SUM="fd5de59c5e2bb987ee79ecfc4176973a0ad0befa8a8833e2dbf09a17678a6c21"
else
  ARCH="x86_64";  UV_SUM="75e3ab5a3697d6dcc63c1a164d22e1737b7f3d14f81ee0a139eae6727f95def5"
fi
if [ ! -x bin/uv ]; then
  fetch "https://github.com/astral-sh/uv/releases/download/$UV_VERSION/uv-$ARCH-apple-darwin.tar.gz" bin/uv.tar.gz "$UV_SUM"
  tar -xzf bin/uv.tar.gz -C bin --strip-components 1
  rm -f bin/uv.tar.gz
fi
export UV_PYTHON_INSTALL_DIR="$ROOT/python" UV_CACHE_DIR="$ROOT/cache"

echo "STEP 2/4 Setting up Python"
[ -x venv/bin/python ] || bin/uv venv --quiet --python 3.12 venv

echo "STEP 3/4 Installing the voice engine"
bin/uv pip install --quiet --python venv/bin/python "kokoro-onnx==0.6.1" "soundfile==0.14.0"

echo "STEP 4/4 Downloading Bella's voice (about 350 MB)"
fetch "$MODELS/voices-v1.0.bin" models/voices-v1.0.bin bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d
fetch "$MODELS/kokoro-v1.0.onnx" models/kokoro-v1.0.onnx beb0d1848dee9a49da392cc3df26958d46cfa35d321edf434f52949153f0df3a

rm -rf cache
echo "DONE"
