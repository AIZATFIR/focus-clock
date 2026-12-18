#!/usr/bin/env bash
set -euo pipefail

flutter_version=3.41.9
sdk_root="${HOME}/.cache/focus-clock/flutter-${flutter_version}"

if ! command -v flutter >/dev/null 2>&1; then
  if [[ ! -x "${sdk_root}/bin/flutter" ]]; then
    mkdir -p "${HOME}/.cache/focus-clock"
    git clone --depth 1 --branch "${flutter_version}" \
      https://github.com/flutter/flutter.git "${sdk_root}"
  fi
  export PATH="${sdk_root}/bin:${PATH}"
fi

flutter config --enable-web --no-analytics
python3 tool/normalize_isar_web_ids.py
flutter pub get
flutter build web --release -t lib/main.dart --no-wasm-dry-run
cp version.json build/web/version.json
