#!/bin/bash
# 成果物が新しければ再ビルドしない。使い方: slide_editor/ensure.sh [--ios]
# 判定: UPSTREAM_SHA / patches / adapter / stubs / build.sh のどれかが成果物より新しければビルド。
set -euo pipefail
cd "$(dirname "$0")"
# 上流(sheets sekanndopuro-code/test)は公開リポジトリに含めず、UPSTREAM_SHA の版をここで取得する
SHA=$(tr -d '[:space:]' < UPSTREAM_SHA)
if [ ! -d upstream/.git ]; then git clone -q https://github.com/sekanndopuro-code/test.git upstream; fi
if [ "$(git -C upstream rev-parse HEAD)" != "$SHA" ]; then
  git -C upstream fetch -q origin "$SHA" 2>/dev/null || git -C upstream fetch -q origin
  git -C upstream checkout -q "$SHA"
fi
OUT=build/MalodySlideEditor.framework/MalodySlideEditor; [ "${1:-}" = "--ios" ] && OUT=build/MalodySlideEditor.ios.framework/MalodySlideEditor.framework/MalodySlideEditor
if [ -f "$OUT" ] && [ -z "$(find UPSTREAM_SHA patches adapter stubs build.sh fix_compat.py -newer "$OUT" -type f 2>/dev/null | head -1)" ]; then echo "slide_editor: up to date ($OUT)"; exit 0; fi
./build.sh ${1:-}
