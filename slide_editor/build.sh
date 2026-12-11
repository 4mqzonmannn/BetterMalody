#!/bin/bash
# 上流Swiftエディタ+アダプタを Xcode無しで dylib 化する。
#   ./build.sh          → build/MalodySlideEditor.dylib (macabi / platform 6)
#   ./build.sh --ios    → 追加で build/MalodySlideEditor.ios.dylib (iOS platform 2)
# Rubber Band(GPL)は入れない (stubs/RubberBandStub.swift)。上流は改変せず patches/*.patch を一時コピーに当てる。
set -euo pipefail
cd "$(dirname "$0")"
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.0.sdk
# 環境変数(update_upstream.sh が使う): BMSE_UP=上流ソースの場所 / BMSE_BUILD=出力先 / BMSE_LUAROOT=Lua の置き場(既存を再利用)
UP=${BMSE_UP:-upstream}; B=${BMSE_BUILD:-build}; LUAROOT=${BMSE_LUAROOT:-$B/lua}; LUA=$LUAROOT/lua-5.4.9/src; SRC=$B/src
TGT=arm64-apple-ios17.0-macabi
IOSF=$SDK/System/iOSSupport/System/Library/Frameworks
CINC="-isystem $SDK/System/iOSSupport/usr/include"
mkdir -p $B/obj

# 0. Lua (未取得なら)
if [ ! -d $LUA ]; then
  mkdir -p $LUAROOT; curl -fsSL https://www.lua.org/ftp/lua-5.4.9.tar.gz -o $LUAROOT/lua.tgz; tar xzf $LUAROOT/lua.tgz -C $LUAROOT
fi
# 1. パッチ済みの一時コピー
rm -rf $SRC; mkdir -p $SRC; cp -R $UP/Sources $SRC/Sources
for p in patches/*.patch; do patch -s -p1 -d $SRC < $p; done
# 2. シェーダのソース文字列化 (実行時コンパイル用)
mkdir -p $B/gen
{ echo 'let bmseShaderSource = #"""'; cat $UP/Sources/Rendering/Shaders/EditorShaders.metal; echo '"""#'; } > $B/gen/ShaderSource.swift
# 3. C (Lua本体 / CLua bridge / stb_vorbis bridge)。既存の .o は再利用
for f in $LUA/*.c; do n=$(basename $f .c); { [ $n = lua ] || [ $n = luac ]; } && continue
  [ -f $B/obj/lua_$n.o ] || clang -target $TGT -isysroot $SDK $CINC -O2 -w '-Dl_system(c)=(-1)' -c $f -o $B/obj/lua_$n.o; done
for f in LuaCBridge LuaSandboxLibs; do
  clang -target $TGT -isysroot $SDK $CINC -std=gnu11 -O2 -w -I$LUA -c $SRC/Sources/Plugins/CLua/$f.c -o $B/obj/$f.o; done
clang -target $TGT -isysroot $SDK $CINC -O2 -w -c $SRC/Sources/Audio/Vorbis/StbVorbisBridge.c -o $B/obj/StbVorbisBridge.o
clang -target $TGT -isysroot $SDK $CINC -O2 -w -c stubs/VariantOSVersion.c -o $B/obj/VariantOSVersion.o   # iOS に無い libswiftCore の関数を内側で定義
# 4. Swift: @main (MalodySlideEditorApp) と Rubber Band 本体を除外し、スタブ+アダプタを足す
SWIFTSRC=$(find $SRC/Sources -name '*.swift' ! -name MalodySlideEditorApp.swift ! -name RubberBandPCMSource.swift)
rm -f $B/MalodySlideEditor.dylib
swiftc -target $TGT -sdk $SDK -F $IOSF -I $SDK/System/iOSSupport/usr/include \
  -module-name MalodySlideEditor -parse-as-library -swift-version 5 -O -DHAVE_STB_VORBIS \
  -import-objc-header $SRC/Sources/Audio/Vorbis/StbVorbisBridge.h \
  -Xcc -fmodule-map-file=$PWD/$SRC/Sources/Plugins/CLua/module.modulemap -I $SRC/Sources/Plugins/CLua -I $LUA \
  -emit-library -o $B/MalodySlideEditor.dylib \
  -Xlinker -install_name -Xlinker @rpath/MalodySlideEditor.framework/MalodySlideEditor \
  -Xlinker -exported_symbols_list -Xlinker adapter/exports.txt -Xlinker -dead_strip \
  $SWIFTSRC stubs/RubberBandStub.swift adapter/Adapter.swift adapter/Shaders.swift adapter/DocsRedirect.swift $B/gen/ShaderSource.swift $B/obj/*.o \
  -lc++ -lz -framework Accelerate -framework Metal -framework MetalKit -framework SwiftUI > $B/swiftc.log 2>&1 || { grep -E "error" -A3 $B/swiftc.log | head -60; exit 1; }
codesign -f -s - $B/MalodySlideEditor.dylib
echo "built $B/MalodySlideEditor.dylib"

# 4b. framework 化(iOS 式のフラット構造): MalodySlideEditor / Info.plist / Skins / Sounds / Plugins。素材は .app 直下に置かない(PlugIns と衝突するため)
#   mkfw <dylib> <出力 framework>
mkfw() {
  local D=$1 F=$2
  rm -rf "$F"; mkdir -p "$F"
  cp "$D" "$F/MalodySlideEditor"
  for r in Skins Sounds Plugins; do cp -R $UP/Resources/$r "$F/$r"; done
  cat > "$F/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>MalodySlideEditor</string><key>CFBundleIdentifier</key><string>me.bettermalody.slideeditor</string>
<key>CFBundleName</key><string>MalodySlideEditor</string><key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>1.0</string><key>CFBundleVersion</key><string>1</string><key>CFBundleInfoDictionaryVersion</key><string>6.0</string><key>MinimumOSVersion</key><string>17.0</string></dict></plist>
P
  codesign -f -s - "$F"
}
mkfw $B/MalodySlideEditor.dylib $B/MalodySlideEditor.framework
echo "built $B/MalodySlideEditor.framework"

# 5. --ios: iOSSupport のパスを実機のパスへ付け替え、platform を iOS(2) にする
if [ "${1:-}" = "--ios" ]; then
  O=$B/MalodySlideEditor.ios.dylib; cp $B/MalodySlideEditor.dylib $O
  otool -L $O | awk '/\/System\/iOSSupport\/System\/Library\/Frameworks\//{print $1}' | while read p; do
    fw=$(echo $p | sed -E 's|.*/Frameworks/([^/]+)\.framework/.*|\1|')
    install_name_tool -change $p /System/Library/Frameworks/$fw.framework/$fw $O
  done
  # Catalyst では UIFont 等が AppKit 経由で束縛される (7シンボル)。iOS では UIFoundation が出し、UIKitCore が再エクスポートする(iOS 17.0/18.0 SDK で確認)。
  # UIKit へ張り替えると UIKit の LC_LOAD_DYLIB が二重になり、iOS の dyld は "duplicate linked dylib" で dlopen を拒否する(v1.1.2 まで実機で開けなかった)
  install_name_tool -change /System/Library/Frameworks/AppKit.framework/Versions/C/AppKit /System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore $O 2>/dev/null
  otool -L $O | awk '/\/System\/iOSSupport\/usr\/lib\//{print $1}' | while read p; do
    install_name_tool -change $p ${p#/System/iOSSupport} $O 2>/dev/null
  done
  # macOS 形式 X.framework/Versions/A/X は iOS に無い (iOS18 実機で dlopen 失敗 → 純正エディタに戻っていた)。iOS のフラットなパスへ
  otool -L $O | awk '/^\t\/System\/Library\/Frameworks\/[^\/]+\.framework\/Versions\//{print $1}' | while read p; do
    fw=$(echo $p | sed -E 's|.*/Frameworks/([^/]+)\.framework/.*|\1|')
    install_name_tool -change $p /System/Library/Frameworks/$fw.framework/$fw $O
  done
  python3 -I fix_compat.py $O /System/Library/Frameworks/UIKit.framework/UIKit >/dev/null
  python3 -I fix_compat.py $O /System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore >/dev/null
  vtool -set-build-version 2 17.0 26.0 -replace -output $O $O >/dev/null
  codesign -f -s - $O
  mkfw $O $B/MalodySlideEditor.ios.framework/MalodySlideEditor.framework
  echo "built $O (+ $B/MalodySlideEditor.ios.framework/MalodySlideEditor.framework)"; otool -L $O | grep -E "AppKit|iOSSupport|/Versions/" && { echo "ERROR: macOS-only paths remain"; exit 1; } || echo "no AppKit/iOSSupport/Versions"
  D=$(otool -L $O | tail -n +2 | awk '{print $1}' | sort | uniq -d); [ -z "$D" ] || { echo "ERROR: duplicate linked dylib (iOS dyld refuses): $D"; exit 1; }
fi
