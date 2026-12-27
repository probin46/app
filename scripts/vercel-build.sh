#!/usr/bin/env bash
set -euo pipefail

FLUTTER_DIR="$PWD/.vercel/cache/flutter"
if [ ! -x "${FLUTTER_DIR}/bin/flutter" ]; then
  mkdir -p "$(dirname "$FLUTTER_DIR")"
  git clone --depth 1 --branch stable https://github.com/flutter/flutter.git "${FLUTTER_DIR}"
fi
export PATH="${FLUTTER_DIR}/bin:${PATH}"
flutter config --enable-web
flutter --version
flutter pub get
flutter build web --release --no-tree-shake-icons --no-wasm-dry-run
