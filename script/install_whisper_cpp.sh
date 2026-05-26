#!/usr/bin/env bash
set -euo pipefail

MODEL_NAME="${1:-small}"
ROOT_DIR="${SLAVE_AGENT_HOME:-$HOME/Library/Application Support/SlaveAgent}"
MODEL_DIR="$ROOT_DIR/models"
MODEL_PATH="$MODEL_DIR/ggml-$MODEL_NAME.bin"
MODEL_URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-$MODEL_NAME.bin"

if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew is required to install whisper-cpp: https://brew.sh" >&2
  exit 2
fi

if ! command -v whisper-cli >/dev/null 2>&1; then
  brew install whisper-cpp
fi

mkdir -p "$MODEL_DIR"

if [[ ! -f "$MODEL_PATH" ]]; then
  echo "Downloading $MODEL_NAME model to $MODEL_PATH"
  curl -L --fail --progress-bar "$MODEL_URL" -o "$MODEL_PATH"
fi

echo "whisper-cli: $(command -v whisper-cli)"
echo "model: $MODEL_PATH"
echo "Done. Keep App settings model path as: ~/Library/Application Support/SlaveAgent/models/ggml-$MODEL_NAME.bin"
