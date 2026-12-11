# G1: Slide エディタ置き換え用フック d2cf4(slot 60)/ edexit(slot 61)

目的(dylib/slideext.inc):
- d2cf4 = 純正の譜面書き出し `sub_1001D2CF4(chart, std::string *path)`。Swift 有効かつ chart == holder+8 のときだけ、Swift の一時 mc を一時 chart へ `sub_1001BCB28` で読み込み、orig で書き出す(純正の直列化)。r≠0 は書かない。それ以外は素通し。
- edexit = ポーズメニューの結果処理 `sub_100075A58(ed, 600)`。Swift を閉じている間だけ箱 `sub_1001E9B44()+96` の 3 バイトを覗き、「続ける」なら orig の後で Swift を再表示、「終了」なら orig の後で一時コピーを破棄。
- `sub_1001C641C` は無加工(旧 slidesave フックは廃止)。tcprecv(実験用・公開版では未使用)は slot 62 へ移動。

| フック | 入口 | cave | slot |
|---|---|---|---|
| d2cf4 | 0x1001D2CF4 | 0x100005580(元は全ゼロ) | 60 |
| edexit | 0x100075A58 | 0x100005598(元は全ゼロ) | 61 |
次の空きケイブ 0x1000055B0。slot 62 = 0x1016CF9F0(__DATA 内)。

## 差分(旧:新)  ※tools/make_hook_patch.py の出力から
- `0x100005580=000000000000000000000000000000000000000000000000:50b600d010f244f9500000b400021fd6ff8303d1d9350714`
- `0x1001D2CF4=ff8303d1:23caf817`
- `0x100005598=000000000000000000000000000000000000000000000000:50b600d010f644f9500000b400021fd6ff4301d12cc10114`
- `0x100075A58=ff4301d1:d03efe17`
- 退避した先頭命令: D2CF4 = `sub sp,sp,#0xe0`(ff8303d1)、75A58 = `sub sp,sp,#0x50`(ff4301d1)。どちらも PC 非依存(capstone で確認)。
- 旧 G1(slidesave)の `0x1001C641C=ffc302d1:59fcf817` は不要。未適用の元バイナリには影響なし(適用済みなら ffc302d1 に戻す)。

## ロールバック
上の各行の「旧」バイトを同じ番地へ書き戻す(`tools/patch_bytes.py` に `ADDR=新:旧`)。入口 2 か所を元に戻せばケイブは到達不能で無害。slot が 0 のときケイブは元の処理へ素通しする。

## 実機ログ(os_log "slideext:")
save swap tmp=… r=… / save SKIPPED / native pause menu opened / exit menu result [1] [2] / continue -> re-show / exit save+quit | quit without save / bmse_open_at
