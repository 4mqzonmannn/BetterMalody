#!/bin/bash
# 上流(sheets sekanndopuro-code/test)の新しい版を取り込めるか判定し、通れば UPSTREAM_SHA を進める。
#   使い方: slide_editor/update_upstream.sh [--to <sha|ref>] [--dry-run]   (既定 = origin/main の先端)
#   流れ: fetch → コミット一覧 → 影響チェック(警告のみ)→ 一時ワークツリーで パッチ適用 / macabi+iOS ビルド / export / otool / harness スモーク
#         → 全部通れば(dry-run でなければ)UPSTREAM_SHA を更新し build/ を差し替え、UPSTREAM_LOG.md に追記。失敗なら UPSTREAM_SHA も build/ も元のまま(非 0 終了)。
#   upstream/ 本体の HEAD は動かさない(git worktree を build/update-<sha>/ に作って試す)。成功時のみ最後に checkout する。
set -uo pipefail
cd "$(dirname "$0")"
TO="origin/main"; DRY=0
while [ $# -gt 0 ]; do case "$1" in --to) TO="$2"; shift 2;; --dry-run) DRY=1; shift;; *) echo "usage: $0 [--to <sha|ref>] [--dry-run]"; exit 2;; esac; done
SLIDE=$PWD
OLD=$(tr -d '[:space:]' < UPSTREAM_SHA)
[ -d upstream/.git ] || git clone -q https://github.com/sekanndopuro-code/test.git upstream
G="git -C upstream"
[ "$($G rev-parse --is-shallow-repository)" = true ] && $G fetch -q --unshallow origin
$G fetch -q origin || { echo "fetch failed"; exit 1; }
NEW=$($G rev-parse --verify -q "$TO^{commit}") || NEW=$($G rev-parse --verify -q "origin/$TO^{commit}") || { echo "unknown ref: $TO"; exit 1; }
$G cat-file -e "$OLD^{commit}" 2>/dev/null || { echo "current UPSTREAM_SHA $OLD not in upstream"; exit 1; }
S=${NEW:0:8}
if [ "$OLD" = "$NEW" ]; then echo "up to date ($S)"; exit 0; fi
WARN=(); FAILS=""
warn() { WARN+=("$1"); echo "  [warn] $1"; }

echo "== $(echo $OLD | cut -c1-8) -> $S"
$G merge-base --is-ancestor "$OLD" "$NEW" || warn "新しい版が現在の版の子孫ではない(巻き戻し / 分岐)"
COMMITS=$($G log --format='%h %s' "$OLD..$NEW" | head -60)
echo "$COMMITS"

# ---- 影響チェック(警告のみ) ----
echo "== impact check"
NS=$($G diff --name-status "$OLD" "$NEW")
chg() { echo "$NS" | awk '{print $NF}' | grep -E "$1" | tr '\n' ' '; }
x=$(chg '^project\.yml$');                  [ -n "$x" ] && warn "project.yml 変更(依存SDK/除外/Vendor/Info.plist: build.sh の追随要否を確認)"
x=$(chg '^(scripts|\.github)/');            [ -n "$x" ] && warn "scripts/ .github/ 変更: $x"
x=$(echo "$NS" | awk '{print $NF}' | grep -E '^Resources/' | cut -d/ -f2 | sort -u | grep -vxE 'Skins|Sounds|Plugins' | tr '\n' ' ')
[ -n "$x" ] && warn "Resources/ に新しい項目: $x(framework に入れる対象か)"
x=$(echo "$NS" | grep -E '^(A|D|R)' | grep -E 'Sources/.*\.(swift|c|h|metal)' | awk '{print $1":"$NF}' | tr '\n' ' ')
[ -n "$x" ] && warn "Sources/ の追加/削除/改名(build.sh は find で拾う。例外が要るか確認): $x"
$G diff "$OLD" "$NEW" -- Sources | grep -E '^\+' | grep -E '\.documentDirectory|"Documents"' >/dev/null && warn "Documents を使う新しい箇所あり(DocsRedirect で足りるか)"
x=$(chg 'RubberBandPCMSource\.swift');      [ -n "$x" ] && warn "RubberBandPCMSource.swift 変更(スタブ stubs/RubberBandStub.swift の追随)"
x=$(chg '\.metal$');                        [ -n "$x" ] && echo "  [info] .metal 変更(自動で文字列化): $x"
for pat in 'EditorState\.init|init\(chart:' 'startTestPlay' 'quitEditor' 'onClose' 'EditorHostView' 'setViewBeat' 'viewport\.viewBeat' 'makeDefaultLibrary' 'onTestPlay' 'EditorHostHooks'; do
  f=$($G diff "$OLD" "$NEW" -- Sources | awk '/^\+\+\+ /{file=$2; next} /^---/{next} /^[-+]/{print file "\t" $0}' | grep -E "	.*($pat)" | cut -f1 | sort -u | tr '\n' ' ')
  [ -n "$f" ] && warn "アダプタ/パッチ依存 API「$pat」に変更: $f"
done
[ ${#WARN[@]} -eq 0 ] && echo "  (警告なし)"

# ---- 一時ワークツリーで試す ----
W=build/update-$S; WT=$W/up
cleanup() { $G worktree remove --force "$SLIDE/$WT" >/dev/null 2>&1; $G worktree prune; [ -n "$W" ] && [ -d "$W" ] && rm -rf "$W"; }
trap cleanup EXIT
mkdir -p $W; $G worktree add -q --detach "$SLIDE/$WT" "$NEW" || { echo "worktree failed"; exit 1; }
fail() { echo "== FAILED: $1"; [ -n "${2:-}" ] && echo "$2" | head -${3:-20}; echo "UPSTREAM_SHA と build/ は元のまま"; exit 1; }

echo "== 1. patches"
mkdir -p $W/chk; cp -R $WT/Sources $W/chk/Sources
for p in patches/*.patch; do
  out=$(patch -p1 -d $W/chk < $p 2>&1) || fail "patch 衝突: $p" "$out" 30
done
echo "   ok"

echo "== 2. build (macabi + iOS)"
mkdir -p $W/obj; cp build/obj/lua_*.o $W/obj/ 2>/dev/null
out=$(BMSE_UP=$SLIDE/$WT BMSE_BUILD=$W BMSE_LUAROOT=$SLIDE/build/lua ./build.sh --ios 2>&1) || fail "build" "$out" 20
echo "$out" | tail -1
[ -f $W/swiftc.log ] && grep -E "error:" $W/swiftc.log | head -5

echo "== 3. exports / otool"
want=$(sed 's/^_//' adapter/exports.txt | sort)
for d in $W/MalodySlideEditor.dylib $W/MalodySlideEditor.ios.dylib; do
  got=$(nm -gU $d | awk '$2=="T"{print $3}' | sed 's/^_//' | grep '^bmse_' | sort)
  [ "$got" = "$want" ] || fail "export 不一致: $d" "$(diff <(echo "$want") <(echo "$got"))"
done
otool -L $W/MalodySlideEditor.ios.dylib | grep -E "AppKit|iOSSupport|/Versions/" && fail "iOS 版に AppKit/iOSSupport//Versions/ 参照が残っている"
# iOS 実機で dlopen できるか(iOS に無いシンボル / 重複 LC_LOAD_DYLIB)。v1.1.0〜1.1.2 の実機不具合はここで止まる
for sdk in iPhoneOS17.0.sdk iPhoneOS18.0.sdk; do
  out=$(python3 -I ios_symcheck.py $W/MalodySlideEditor.ios.dylib $sdk 2>&1) || fail "iOS ロード検査 ($sdk)" "$out" 30
  echo "   $(echo "$out" | tail -1)"
done
echo "   ok"

echo "== 4. harness smoke"
[ -d build/harness/harness.app ] || harness/build.sh >/dev/null 2>&1 || fail "harness build"
SRCD=$HOME/Documents/BetterMalody/backup/beatmap-20261015-165804/_song_35794/0
[ -f $SRCD/1728112332.mc ] || fail "スモーク用の譜面が無い: $SRCD"
mkdir -p $W/smoke; cp $SRCD/1728112332.mc $SRCD/1728112332.ogg $W/smoke/
FW=$SLIDE/$W/MalodySlideEditor.framework/MalodySlideEditor
LOG=$W/harness.log
REAL_DOCS=$HOME/Documents/MalodySlideEditor; touch $W/marker; PRE=$([ -e "$REAL_DOCS" ] && stat -f %m "$REAL_DOCS" || echo none)
BMSE_DYLIB=$FW BMSE_MC=$SLIDE/$W/smoke/1728112332.mc BMSE_AUDIO=$SLIDE/$W/smoke/1728112332.ogg BMSE_CLOSE_AFTER=7 \
  build/harness/harness.app/Contents/MacOS/harness > $LOG 2>&1 &
HP=$!
for i in $(seq 1 60); do grep -q "\[harness\] done" $LOG 2>/dev/null && break; kill -0 $HP 2>/dev/null || break; sleep 1; done
kill $HP 2>/dev/null; wait $HP 2>/dev/null
miss=""
chk() { grep -qE "$2" $LOG || miss="$miss\n  - $1"; }
chk "dlopen"                       'dlopen ok'
chk "probe: bundle が framework"   "probe: bundle=$SLIDE/$W/MalodySlideEditor\.framework "
chk "probe: Skins>0"               'skins=[1-9]'
chk "probe: Sounds(hit.wav)"       'hit\.wav=1'
chk "probe: Plugins>0"             'plugins=[1-9]'
chk "bmse_open -> 0"               'bmse_open -> 0'
chk "表示(Metal レイヤー)"         'metalLayers=[1-9]'
chk "on_close"                     'on_close saved='
chk "bmse_flush が一時 mc を返す"  'flush: .*\.mc exists=1'
# Documents リダイレクト(HOME の差し替えは効かないので実パスで見る): 実 Documents/MalodySlideEditor が増えない / 変わらない、リダイレクト先ができている
DR="$HOME/Library/Application Support/MalodySlideEditor/Documents"
[ -d "$DR" ] || miss="$miss\n  - Documents リダイレクト先($DR)が無い"
POST=$([ -e "$REAL_DOCS" ] && stat -f %m "$REAL_DOCS" || echo none)
[ "$PRE" = "$POST" ] || miss="$miss\n  - 本物の $REAL_DOCS が作られた/変更された(リダイレクト漏れ)"
if [ -n "$miss" ]; then echo -e "smoke 失敗項目:$miss"; tail -15 $LOG; fail "harness smoke"; fi
grep -E "probe:|flush:" $LOG | sed 's/^/   /'
echo "   ok (redirect dir: $DR [$(ls "$DR" 2>/dev/null | tr '\n' ' ')], real Documents/MalodySlideEditor untouched)"

echo "== all checks passed"
if [ $DRY -eq 1 ]; then echo "(--dry-run: UPSTREAM_SHA / build/ は変更しない)"; exit 0; fi

# ---- 反映 ----
for n in MalodySlideEditor.dylib MalodySlideEditor.ios.dylib; do cp $W/$n build/$n; done
rm -rf build/MalodySlideEditor.framework build/MalodySlideEditor.ios.framework
mv $W/MalodySlideEditor.framework build/MalodySlideEditor.framework
mkdir -p build/MalodySlideEditor.ios.framework; mv $W/MalodySlideEditor.ios.framework/MalodySlideEditor.framework build/MalodySlideEditor.ios.framework/
echo "$NEW" > UPSTREAM_SHA
$G checkout -q "$NEW"
touch build/MalodySlideEditor.framework/MalodySlideEditor build/MalodySlideEditor.ios.framework/MalodySlideEditor.framework/MalodySlideEditor   # ensure.sh の再ビルドを避ける
{
  echo "## $(date +%Y-%m-%d) $(echo $OLD | cut -c1-8) -> $S"
  echo "- $OLD -> $NEW"; echo "- commits:"; echo "$COMMITS" | sed 's/^/  - /'
  echo "- warnings:"; if [ ${#WARN[@]} -eq 0 ]; then echo "  - (none)"; else for w in "${WARN[@]}"; do echo "  - $w"; done; fi
  echo
} >> UPSTREAM_LOG.md
echo "UPSTREAM_SHA -> $NEW(build/ を差し替え済み。UPSTREAM_LOG.md に追記)"
