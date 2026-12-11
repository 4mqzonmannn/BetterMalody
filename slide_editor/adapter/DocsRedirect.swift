// DocsRedirect.swift - 上流エディタの「Documents」を Malody が読まない場所へ差し替える
//
// 上流は FileManager.default.urls(for: .documentDirectory, ...) の下に MalodySlideEditor/Backups/<hash>/<name>.mc 等を書く。
// Malody 4.3.7 は Documents 配下のフォルダを曲として索引する (Library/chart.bin, song.bin) ので、バックアップが「複製された譜面」として
// 曲一覧に出てしまった。上流は改変せず、-[NSFileManager URLsForDirectory:inDomains:] の Documents だけを
// Library/Application Support/MalodySlideEditor/Documents に向ける。
// Malody 本体は URLsForDirectory を使っておらず (文字列 0 件)、BetterMalody.dylib は NSSearchPathForDirectoriesInDomains を使うので影響しない。
import Foundation
import ObjectiveC

enum BMSEDocsRedirect {
    nonisolated(unsafe) private static var installed = false

    static let root: URL = {
        let fm = FileManager.default
        let lib = NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()
        let u = URL(fileURLWithPath: lib, isDirectory: true)
            .appendingPathComponent("MalodySlideEditor", isDirectory: true)
            .appendingPathComponent("Documents", isDirectory: true)
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    static func install() {
        guard !installed else { return }
        installed = true
        migrateLegacy()
        let cls: AnyClass = FileManager.self
        let sel = NSSelectorFromString("URLsForDirectory:inDomains:")
        guard let m = class_getInstanceMethod(cls, sel) else { return }
        typealias F = @convention(c) (AnyObject, Selector, UInt, UInt) -> NSArray
        let orig = unsafeBitCast(method_getImplementation(m), to: F.self)
        let blk: @convention(block) (AnyObject, UInt, UInt) -> NSArray = { obj, dir, mask in
            // NSDocumentDirectory = 9, NSUserDomainMask = 1
            if dir == 9 && (mask & 1) != 0 { return [root] as NSArray }
            return orig(obj, sel, dir, mask)
        }
        method_setImplementation(m, imp_implementationWithBlock(blk))
    }

    /// 以前の版が Documents/MalodySlideEditor に作ったもの (バックアップ等) を新しい場所へ移す (消さない)
    private static func migrateLegacy() {
        let fm = FileManager.default
        guard let docs = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true).first else { return }
        let old = URL(fileURLWithPath: docs, isDirectory: true).appendingPathComponent("MalodySlideEditor", isDirectory: true)
        guard fm.fileExists(atPath: old.path) else { return }
        let dst = root.deletingLastPathComponent()
            .appendingPathComponent("legacy-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        try? fm.moveItem(at: old, to: dst)
    }
}
