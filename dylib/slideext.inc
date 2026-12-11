// ============================================================================
// Slide エディタを Swift 製エディタ(MalodySlideEditor.dylib、slide_editor/)で置き換える(オプション bm.opt.slide_ext)
//   Slide のエディタ(EditorSlide)の hook_uiinit の後で、MalodySlideEditor.dylib を dlopen → bmse_open。Swift の画面が純正の上に全画面で重なる。
//   ・保存 = 純正経由: 純正の書き出し sub_1001D2CF4(chart, std::string *path)をフック(slot 60, cave 0x100005580)。Swift が有効で a1 == holder+8 のときだけ、
//     bmse_flush() が返す一時 mc を一時 chart(sub_1001D2B1C(496) + ctor sub_1001D2AB4)へ sub_1001BCB28 で読み込み、それを orig で書き出す(純正の直列化)。
//     読み込み失敗(r≠0)なら何も書かない(古い mc が残る)。開いている holder は読み直さない(スプライト/Undo がノーツの生ポインタを持つため)。
//     sub_1001C641C(60 秒自動保存 / 保存ボタン / テストプレイ前 / 終了時の保存)は無加工で走り、最終的にここを通る。
//   ・Quit = on_close: Swift を閉じ、純正のポーズメニュー(tag 14 と同じ (vtable+1568)(ed,1) → sub_100055374(*(ed+632),110,600))を出す。
//     結果は sub_100075A58(ed,600)のフック(slot 61, cave 0x100005598)で、箱 sub_1001E9B44()+96 の 3 バイトを覗いて判定する:
//       続ける([1]==0)→ orig の後、残してある一時 mc と bmse_last_beat() で Swift を再表示 / 保存して終了([1]==1,[2]==1)→ orig(保存+曲選択)の後 bmse_discard /
//       保存せず終了([1]==1,[2]==0)→ orig の後 bmse_discard(元 mc は未変更)。
//     Swift が閉じている間(gSlideExt && !gSxUp)の純正「戻る」も同じ経路になる。bm.opt.slide_ext OFF / 通常の Slide では gSlideExt=NO なので素通し。
//   ・TEST = on_testplay: Swift を閉じて ed+856(開始 ms, double)/ ed+886(1 = 現在位置から)を書き、純正のテストプレイ(hook_edplay)へ。戻ってきて
//     hook_uiinit が来たら、TEST を押した拍で Swift をもう一度開く。
//   失敗(dylib が無い / dlopen 失敗 / bmse_open ≠ 0 / on_close(-1))のときは純正のエディタのまま。
//   ここの「純正側の構造」の読み方(editor+728 = holder、holder+512 = mc フルパスの std::string、holder+8 = 譜面)は IDA の静的解析(実機未検証)
// ============================================================================
#include <dlfcn.h>
#include "../slide_editor/adapter/bmse.h"

typedef int (*sx_open_at_fn)(const char *, const char *, const char *, const bmse_callbacks *, double);
typedef int (*sx_open_fn)(const char *, const char *, const char *, const bmse_callbacks *);
typedef void (*sx_void_fn)(void);
typedef const char *(*sx_flush_fn)(void);
typedef void (*sx_wb_fn)(int);
typedef int (*sx_ver_fn)(void);
typedef void *(*d2cf4_fn)(void *, void *);
static d2cf4_fn orig_d2cf4;
typedef void (*edexit_fn)(void *, int64_t);
static edexit_fn orig_edexit;
typedef double (*sx_beat_fn)(void);
static struct { void *h; sx_open_at_fn open_at; sx_void_fn close, discard; sx_flush_fn flush; sx_wb_fn set_wb; sx_beat_fn last_beat; BOOL tried, ok; } gSx;
static BOOL gSlideExt;             // Swift エディタが有効(開いている or 閉じた直後で、保存は一時コピーから取る)
static BOOL gSxUp;                 // Swift の画面が今出ている(純正の毎フレーム処理を止める)
static BOOL gSxTesting;            // TEST のために自分で閉じている最中(on_close を Quit と取り違えない)
static BOOL gSxResume; static double gSxResumeBeat;   // テストプレイから戻ったら、この拍で Swift を開き直す
static void *gSxEd, *gSxHolder;
static NSString *gSxMc, *gSxAudio, *gSxBg;

typedef const char *(*sx_err_fn)(void);
static sx_err_fn sx_last_err;                // bmse_last_error(任意。古い framework には無い)
// 失敗の理由を画面に出す(1 起動 1 回)。実機は os_log を見づらいので、テスターがスクショで報告できるように
static void sx_fail(NSString *why) {
    static BOOL shown;
    os_log(L, "slideext: FAIL %{public}@", why);
    if (shown) return;
    shown = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        pl_alert(@"Slide editor could not open", [NSString stringWithFormat:@"%@\n\nThe built-in editor is used instead. You can turn this off in BetterMalody options (Slide editor).", why], nil, @[ @"OK" ], @[ @0 ], ^(NSInteger i, NSString *x) {});
    });
}
static NSString *sx_err_text(const char *what) {
    const char *e = sx_last_err ? sx_last_err() : NULL;
    return (e && *e) ? [NSString stringWithFormat:@"%s: %s", what, e] : @(what);
}

static BOOL sx_load(void) {
    if (gSx.tried) return gSx.ok;
    gSx.tried = YES;
    NSString *p = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks/MalodySlideEditor.framework/MalodySlideEditor"];
    gSx.h = dlopen(p.UTF8String, RTLD_NOW | RTLD_LOCAL);
    if (!gSx.h) { const char *e = dlerror(); os_log(L, "slideext: dlopen failed: %{public}s", e); sx_fail([NSString stringWithFormat:@"dlopen failed: %s", e ?: "?"]); return NO; }
    sx_last_err = (sx_err_fn)dlsym(gSx.h, "bmse_last_error");
    sx_ver_fn ver = (sx_ver_fn)dlsym(gSx.h, "bmse_abi_version");
    gSx.open_at = (sx_open_at_fn)dlsym(gSx.h, "bmse_open_at");
    gSx.close = (sx_void_fn)dlsym(gSx.h, "bmse_close");
    gSx.discard = (sx_void_fn)dlsym(gSx.h, "bmse_discard");
    gSx.flush = (sx_flush_fn)dlsym(gSx.h, "bmse_flush");
    gSx.set_wb = (sx_wb_fn)dlsym(gSx.h, "bmse_set_writeback");
    gSx.last_beat = (sx_beat_fn)dlsym(gSx.h, "bmse_last_beat");
    if (!ver || ver() < 2 || !gSx.open_at || !gSx.close || !gSx.discard || !gSx.flush || !gSx.set_wb || !gSx.last_beat) { os_log(L, "slideext: ABI mismatch"); sx_fail(@"ABI mismatch (framework is too old or too new)"); return NO; }
    gSx.set_wb(0);                                   // 純正経由: Swift は元の mc を書かない
    gSx.ok = YES;
    return YES;
}

static void sx_on_close(void *ctx, int saved);
static void sx_on_test(void *ctx, int fromBeginning, double startSec, double startBeat);

// 純正の書き出し sub_1001D2CF4(chart, std::string *path)。戻り値は chart(x19)
static void *hook_d2cf4(void *chart, void *path) {
    if (!(gSlideExt && gSx.ok && gSx.flush && gSxHolder && chart == (uint8_t *)gSxHolder + 8)) return orig_d2cf4(chart, path);
    const char *p = gSx.flush();                       // 同期で Swift 側の保存を済ませる(閉じた後なら残してある一時コピー)
    if (!p) { os_log(L, "slideext: save: no temp copy -> native chart as is"); return orig_d2cf4(chart, path); }
    uint8_t str[48] = {0};
    ((void (*)(void *, const char *))VA(0x10007309CULL))(str, p);   // std::string(一時 mc のパス。小さな文字列のリークは許容)
    void *T = ((void *(*)(size_t))VA(0x1001D2B1CULL))(496);
    ((void (*)(void *))VA(0x1001D2AB4ULL))(T);                        // ctor
    *(void **)((uint8_t *)T + 408) = *(void **)((uint8_t *)chart + 408);   // 共有の曲メタ
    int r = ((int (*)(void *, void *, int))VA(0x1001BCB28ULL))(T, str, 0);
    os_log(L, "slideext: save swap tmp=%{public}s r=%d", p, r);
    if (r == 0) orig_d2cf4(T, path);
    else {
        os_log(L, "slideext: save SKIPPED (r=%d: -1 time / -2 unreadable / -4 no notes / -7 bad meta); old mc kept", r);
        ed_toast_text(gSxEd, "Slide save failed: chart not written", 2);
    }
    (*(void (**)(void *))((*(void ***)T) + 2))(T);                    // deleting dtor(vtable+16)
    return chart;
}

// Swift を(再)表示。src = 開く mc(最初は元の mc、再表示は残してある一時コピー)
static void slideext_open_swift(NSString *src, double beat, BOOL discardOld) {
    void *ed = gSxEd, *holder = gSxHolder;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!sx_load()) return;
        if (discardOld && gSx.discard) gSx.discard();
        bmse_callbacks cb = { sizeof cb, NULL, sx_on_close, sx_on_test };
        gSxEd = ed; gSxHolder = holder; gSlideExt = YES; gSxUp = YES;
        int r = gSx.open_at(src.UTF8String, gSxAudio.UTF8String, gSxBg.UTF8String, &cb, beat);
        os_log(L, "slideext: bmse_open_at -> %d (src=%{public}@ beat=%.3f)", r, src, beat);
        if (r != 0) { gSlideExt = NO; gSxUp = NO; gSxHolder = NULL; sx_fail(sx_err_text([NSString stringWithFormat:@"open failed (code %d)", r].UTF8String)); }
    });
}

// 純正のポーズメニュー(layer 110)を出す = 戻るボタン(tag 14)と同じ
static void slideext_native_exit(void *ed) {
    uint8_t *e = (uint8_t *)ed;
    ((void (*)(void *, int))(*(void ***)ed)[1568 / 8])(ed, 1);
    ((void (*)(void *, int, int))VA(0x100055374ULL))(*(void **)(e + 632), 110, 600);
    os_log(L, "slideext: native pause menu opened");
}

// sub_100075A58(ed, code): ポーズメニューの結果処理。Swift が閉じている間(Quit 後 / 純正の戻る)だけ結果を覗く
static void hook_edexit(void *ed, int64_t code) {
    if (!(gSlideExt && ed == gSxEd && !gSxUp && code == 600)) { orig_edexit(ed, code); return; }
    uint8_t *box = ((uint8_t *(*)(void))VA(0x1001E9B44ULL))();
    uint8_t *res = box ? *(uint8_t **)(box + 96) : NULL;   // 非破壊で覗く(sub_1001EA438 は取り出して空にする)
    int a = res ? res[1] : -1, b = res ? res[2] : -1;
    os_log(L, "slideext: exit menu result [1]=%d [2]=%d (+903=%d)", a, b, *((uint8_t *)ed + 903));
    orig_edexit(ed, code);
    if (a == 0) {                                        // 続ける
        double beat = gSx.last_beat ? gSx.last_beat() : 0;
        const char *p = gSx.flush ? gSx.flush() : NULL;
        if (!p) { os_log(L, "slideext: continue: no temp copy -> native editor"); return; }
        NSString *tmp = [NSString stringWithUTF8String:p];
        os_log(L, "slideext: continue -> re-show Swift beat=%.4f from %{public}@", beat, tmp);
        slideext_open_swift(tmp, beat, NO);
    } else if (a == 1) {                                 // 保存して終了(b==1)/ 保存せず終了(b==0)。保存は orig 内で hook_d2cf4 を通っている
        os_log(L, "slideext: exit %s -> discard temp", b == 1 ? "save+quit" : "quit without save");
        if (gSx.discard) gSx.discard();
        gSlideExt = NO; gSxHolder = NULL; gSxUp = NO;
    }
}

static void sx_on_close(void *ctx, int saved) {
    gSxUp = NO;
    if (gSxTesting) { gSxTesting = NO; return; }       // TEST のために閉じた(dismiss が非同期なので、ここで消費する)
    if (saved < 0) { os_log(L, "slideext: Swift editor failed to load -> native editor"); gSlideExt = NO; gSxHolder = NULL; sx_fail(sx_err_text("load failed")); return; }
    os_log(L, "slideext: Swift closed (quit) saved=%d", saved);
    void *ed = gSxEd;
    dispatch_async(dispatch_get_main_queue(), ^{
        slideext_native_exit(ed);
    });
}
static void sx_on_test(void *ctx, int fromBeginning, double startSec, double startBeat) {
    void *ed = gSxEd;
    os_log(L, "slideext: TEST fromBeginning=%d sec=%.3f beat=%.4f", fromBeginning, startSec, startBeat);
    gSxResume = YES; gSxResumeBeat = gSx.last_beat ? gSx.last_beat() : startBeat;   /* 戻り先 = TEST を押した時の表示位置(startBeat は再生開始位置。最初からだと -2 秒になる) */ gSxTesting = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gSx.close();                                   // Swift を閉じる(一時コピーは残る = 純正の保存が取りに来る)
        gSxUp = NO;
        uint8_t *e = (uint8_t *)ed;
        *(double *)(e + 856) = startSec * 1000.0;
        *(uint8_t *)(e + 885) = 1;                       // 「位置を手で動かした」: 0 だと毎フレーム sub_100075D2C が +856 をタイムライン位置(0)で上書きする(MOD 画面を挟むと消えていた)
        *(uint8_t *)(e + 886) = fromBeginning ? 0 : 1;   // 誰も 0 に戻さないので毎回書く
        hook_edplay(ed);                                 // MOD 画面のオプションも通る。純正のテストプレイは先頭で保存(= hook_d2cf4)する
    });
}

// hook_uiinit の後(layout 有り)から。Slide のエディタなら Swift を開く
static void slideext_on_uiinit(void *ed) {
    const Lay *l = lay_of(ed);
    BOOL want = l && l->slide && bm_opt(BMO_SLIDE_EXT);
    if (!want) { if (gSlideExt && ed != gSxEd) { gSlideExt = NO; gSxHolder = NULL; gSxUp = NO; } return; }
    if (gSxUp && ed == gSxEd) return;                  // 同じエディタの二重の初期化
    void *holder = *(void **)((uint8_t *)ed + 728);
    if (!holder) return;
    NSString *mc = spec_find_chart_path(holder, 0x800);
    if (!mc) { os_log(L, "slideext: chart path not found"); sx_fail(@"chart file path not found"); return; }
    BOOL resume = gSxResume; double beat = gSxResumeBeat; gSxResume = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!sx_load()) return;
        NSData *js = [NSData dataWithContentsOfFile:mc];
        id root = js ? [NSJSONSerialization JSONObjectWithData:js options:0 error:nil] : nil;
        NSString *snd = nil, *bg = nil;
        if ([root isKindOfClass:NSDictionary.class]) {
            for (NSDictionary *n in root[@"note"]) if ([n isKindOfClass:NSDictionary.class] && [n[@"type"] intValue] == 1 && [n[@"sound"] isKindOfClass:NSString.class]) snd = n[@"sound"];
            id m = root[@"meta"]; if ([m isKindOfClass:NSDictionary.class] && [m[@"background"] isKindOfClass:NSString.class] && [m[@"background"] length]) bg = m[@"background"];
        }
        NSString *dir = mc.stringByDeletingLastPathComponent;
        NSString *ap = snd ? [dir stringByAppendingPathComponent:snd] : nil, *bp = bg ? [dir stringByAppendingPathComponent:bg] : nil;
        if (ap && ![NSFileManager.defaultManager fileExistsAtPath:ap]) ap = nil;
        if (bp && ![NSFileManager.defaultManager fileExistsAtPath:bp]) bp = nil;
        gSxMc = mc; gSxAudio = ap; gSxBg = bp; gSxEd = ed; gSxHolder = holder; gSxTesting = NO;
        slideext_open_swift(mc, resume ? beat : 0.0, YES);
    });
}
