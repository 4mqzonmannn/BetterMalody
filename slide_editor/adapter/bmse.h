// bmse.h - MalodySlideEditor.dylib の C ABI (ホストが dlopen して dlsym で使う)
// すべてのスレッドから呼べる (内部でメインスレッドへ回す)。
#ifndef BMSE_H
#define BMSE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct bmse_callbacks {
    uint32_t size;      // sizeof(bmse_callbacks) を入れる (将来の拡張用)
    void *ctx;
    // エディタが閉じた (Quit / bmse_close / 読込失敗)。メインスレッドで呼ばれる。
    // saved: 1 = 編集結果を元の mcPath へ書き戻せた / 0 = 書き戻していない or 失敗 / -1 = 読込に失敗して開けなかった
    void (*on_close)(void *ctx, int saved);
    // TEST が押された。呼ぶ直前に元の mcPath へ書き戻し済み。メインスレッドで呼ばれる。
    // 非 NULL なら上流のテストプレイは使わない (エディタは開いたまま。閉じるかはホストが bmse_close で決める)。
    // fromBeginning: 1=曲の最初から / 0=現在位置から。startSec: 開始秒 (上流と同じ式) / startBeat: 開始拍
    void (*on_testplay)(void *ctx, int fromBeginning, double startSec, double startBeat);
} bmse_callbacks;

// 全画面でエディタを開く。mcPath は編集対象 (tmp/bmse/ の一時コピーを編集し、保存タイミングで書き戻す)。
// audioPath / bgPath は NULL 可。cb は NULL 可 (コピーされる)。
// 戻り値: 0=開始 (読込は非同期。失敗時は on_close(-1)) / 1=既に開いている / 2=引数不正 / 3=mc を読めない / 4=提示先の VC が無い
int  bmse_open(const char *mcPath, const char *audioPath, const char *bgPath, const bmse_callbacks *cb);
// 保存して閉じる (on_close が呼ばれる)。開いていなければ何もしない。
void bmse_close(void);
int  bmse_is_open(void);
// --- 純正経由モード (既定): Swift は元の mcPath を書かない。一時コピーだけを編集する ---
// 書き戻しモード: 1 にすると、Quit/TEST/bmse_close で元の mcPath へ .atomic で書き戻す (既定 0)
void bmse_set_writeback(int on);
// 同期で上流の保存を済ませ、一時コピー mc の絶対パスを返す (開いていなければ、閉じた直後に残した一時コピーのパス。無ければ NULL)。
// 返したポインタは次の bmse_flush まで有効。ホストはこのファイルを純正のメモリへ読み込んでから純正の保存を呼ぶ。
const char *bmse_flush(void);
// 閉じたあとに残してある一時コピーを捨てる (「保存せず終了」)。次の open でも自動で捨てる。
void bmse_discard(void);
// ABI v2: bmse_open と同じ。開いた直後の表示位置を startBeat (拍) にする (v1 の bmse_open はそのまま使える)
int  bmse_open_at(const char *mcPath, const char *audioPath, const char *bgPath, const bmse_callbacks *cb, double startBeat);
// ABI v2 追加: 直近に閉じた時点の表示位置 (拍)。純正のポーズメニューで「続ける」を選んだとき、bmse_open_at の startBeat に使う
double bmse_last_beat(void);
/* 直近の失敗理由(空 = なし)。次の呼び出しまで有効。古い framework には無いので dlsym で任意に引く */
const char *bmse_last_error(void);
// 実装の版 (ABI): 2
int  bmse_abi_version(void);

#ifdef __cplusplus
}
#endif
#endif
