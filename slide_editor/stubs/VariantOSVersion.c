// Mac Catalyst 向けにコンパイルすると、Swift の #available が libswiftCore の
// _stdlib_isVariantOSVersionAtLeast を呼ぶ。これは macOS の libswiftCore にしか無く(iOS 18.0〜18.6 の SDK に無いことを確認)、
// iOS 化した framework は dlopen で "Symbol not found" になり純正エディタに戻っていた。
// 同名をここで定義して束縛を framework 内に閉じる(exports.txt に無いので外へは出ない)。
//   macOS(Catalyst): 本物を呼ぶ = 従来どおり / iOS: _stdlib_isOSVersionAtLeast(= iOS のバージョン)を呼ぶ = 同じ意味
#include <dlfcn.h>
#include <stdbool.h>

typedef bool (*bmse_ver_fn)(long, long, long);

__attribute__((visibility("hidden")))
bool bmse_isVariantOSVersionAtLeast(long major, long minor, long patch) __asm__("_$ss33_stdlib_isVariantOSVersionAtLeastyBi1_Bw_BwBwtF");

bool bmse_isVariantOSVersionAtLeast(long major, long minor, long patch) {
    static bmse_ver_fn real, os;
    static int init;
    if (!init) {
        void *h = dlopen("/usr/lib/swift/libswiftCore.dylib", RTLD_NOLOAD | RTLD_LAZY);
        if (h) {
            real = (bmse_ver_fn)dlsym(h, "$ss33_stdlib_isVariantOSVersionAtLeastyBi1_Bw_BwBwtF");
            os = (bmse_ver_fn)dlsym(h, "$ss26_stdlib_isOSVersionAtLeastyBi1_Bw_BwBwtF");
        }
        init = 1;
    }
    if (real) return real(major, minor, patch);
    if (os) return os(major, minor, patch);
    return true;
}
