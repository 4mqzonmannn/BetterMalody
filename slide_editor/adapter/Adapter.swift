// アダプタ: ホスト (ObjC) から使う C ABI (bmse.h)。上流ソースは改変せず、ここで包む。
import SwiftUI
import UIKit
import Metal
import CryptoKit
import ObjectiveC

private struct Callbacks {
    var ctx: UnsafeMutableRawPointer?
    var onClose: (@convention(c) (UnsafeMutableRawPointer?, Int32) -> Void)?
    var onTestPlay: (@convention(c) (UnsafeMutableRawPointer?, Int32, Double, Double) -> Void)?
}

/// 書き戻しモード (既定 0 = 純正経由: 元の mc は一切書かない)。1 のときだけ元 mcPath へ .atomic で書き戻す
nonisolated(unsafe) private var gWriteBack = false
/// 閉じたあとも残す一時コピー (純正の保存へ渡すため)。次の open / bmse_discard で消す
nonisolated(unsafe) private var gRetained: URL? = nil
nonisolated(unsafe) private var gFlushCStr: UnsafeMutablePointer<CChar>? = nil
/// 直近に閉じた時点の表示位置 (拍)。bmse_last_beat で返す
nonisolated(unsafe) private var gLastBeat: Double = 0
/// 直近の失敗理由 (bmse_last_error で返す。ホストが画面に出す)
nonisolated(unsafe) private var gLastError: String = ""

@MainActor
private final class Session {
    static var current: Session?

    let origMC: URL
    let tmpDir: URL
    let tmpMC: URL
    let cb: Callbacks
    var state: EditorState?
    var host: UIViewController?
    /// Swift 画面を載せる専用ウィンドウ(Malody の上の階層)。iOS 実機ではモーダル表示の上に純正エディタが重なり、触れなかった
    var window: UIWindow?
    weak var prevKey: UIWindow?
    var finished = false

    init(origMC: URL, tmpDir: URL, tmpMC: URL, cb: Callbacks) {
        self.origMC = origMC; self.tmpDir = tmpDir; self.tmpMC = tmpMC; self.cb = cb
    }

    /// 一時コピー → 元ファイルへ .atomic で書き戻す
    func writeBack() -> Bool {
        if !gWriteBack { return true }
        guard let d = try? Data(contentsOf: tmpMC) else { return false }
        do { try d.write(to: origMC, options: .atomic); return true } catch { return false }
    }

    func finish(saved: Int32) {
        guard !finished else { return }
        finished = true
        if let st = state { gLastBeat = st.viewport.viewBeat }
        EditorHostHooks.onTestPlay = nil
        let h = host
        host = nil
        let w = window
        window = nil
        state = nil
        Session.current = nil
        if let old = gRetained { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()); gRetained = nil }
        if gWriteBack { try? FileManager.default.removeItem(at: tmpDir) } else { gRetained = tmpMC }
        let done: () -> Void = { self.cb.onClose?(self.cb.ctx, saved) }
        if let w = w {
            w.isHidden = true
            w.rootViewController = nil
            prevKey?.makeKey()
            done()
        } else if let h = h, h.presentingViewController != nil {
            h.dismiss(animated: true, completion: done)
        } else { done() }
    }
}

private func hostWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let windows = scenes.flatMap { $0.windows }
    return windows.first(where: { $0.isKeyWindow }) ?? windows.first
}

private func topViewController() -> UIViewController? {
    guard let w = hostWindow() else { return nil }
    var vc = w.rootViewController
    while let p = vc?.presentedViewController { vc = p }
    return vc
}

@MainActor
private func openOnMain(_ mc: URL, _ audio: URL?, _ bg: URL?, _ cb: Callbacks, _ startBeat: Double?) -> Int32 {
    gLastError = ""
    if Session.current != nil { gLastError = "already open"; return 1 }
    guard let data = try? Data(contentsOf: mc) else { gLastError = "cannot read chart: \(mc.path)"; return 3 }
    guard let top = topViewController() else { gLastError = "no window to present on"; return 4 }
    BMSEShaders.install()
    BMSEDocsRedirect.install()   // 上流のバックアップ等を Documents の外へ(Malody が曲として索引して譜面が複製されたため)
    if let old = gRetained { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()); gRetained = nil }

    let fm = FileManager.default
    // 一時フォルダ名は元譜面のパスから決める(毎回同じ)。上流のレイヤー分け(LayerPersistence)は mcURL のパスをキーに保存するので、
    // UUID だと開き直すたびにレイヤーが戻らず Application Support/MalodySlideEditor/Layers に残骸が溜まる
    let key = SHA256.hash(data: Data(mc.standardizedFileURL.path.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    let dir = fm.temporaryDirectory.appendingPathComponent("bmse", isDirectory: true)
        .appendingPathComponent(key, isDirectory: true)
    let tmp = dir.appendingPathComponent(mc.lastPathComponent)
    do {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: tmp, options: .atomic)
    } catch { gLastError = "cannot write temp copy: \(error)"; return 3 }

    let s = Session(origMC: mc, tmpDir: dir, tmpMC: tmp, cb: cb)
    Session.current = s

    Task { @MainActor in
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                () throws -> (ChartData, SHA256Digest, SongPCM?, UIImage?) in
                let d = try Data(contentsOf: tmp)
                let digest = DiskBaseline.hash(d)
                let chart = try ChartData.parse(d)
                var song: SongPCM? = nil
                if let a = audio { song = try? SongPCM.decode(url: a) }
                return (chart, digest, song, EditorState.makeBackground(url: bg))
            }.value
            let st = EditorState(
                chart: loaded.0, mcURL: tmp, mcName: mc.lastPathComponent,
                song: loaded.2, oggURL: audio, oggFileName: audio?.lastPathComponent ?? "",
                bgURL: bg, bgFileName: bg?.lastPathComponent ?? "",
                bgImage: loaded.3, baselineDigest: loaded.1,
                defaults: UserDefaults(suiteName: "bmse") ?? .standard)
            s.state = st
            if let b = startBeat, b.isFinite { st.setViewBeat(b) }
            st.onClose = { [weak s] in
                guard let s = s else { return }
                let ok = s.writeBack()
                s.finish(saved: ok ? 1 : 0)
            }
            if cb.onTestPlay != nil {
                EditorHostHooks.onTestPlay = { [weak s] _, fromBeginning, sec, beat in
                    guard let s = s, !s.finished else { return false }
                    if let st = s.state { gLastBeat = st.viewport.viewBeat }   // TEST を押した時の表示位置(戻り先)。startBeat は再生開始位置なので別
                    _ = s.writeBack()
                    s.cb.onTestPlay?(s.cb.ctx, fromBeginning ? 1 : 0, sec, beat)
                    return true
                }
            }
            let hc = UIHostingController(rootView: EditorHostView(state: st).preferredColorScheme(.dark))
            hc.modalPresentationStyle = .fullScreen
            hc.view.backgroundColor = .black
            s.host = hc
            if let base = hostWindow(), let scene = base.windowScene {
                // 専用ウィンドウを Malody の上に出す(重なり順はシステムが管理するので、純正側の描画やビュー操作で上を取られない)
                let w = UIWindow(windowScene: scene)
                w.frame = base.frame
                w.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 50)
                w.backgroundColor = .black
                w.rootViewController = hc
                s.prevKey = base
                s.window = w
                w.makeKeyAndVisible()
            } else {
                (topViewController() ?? top).present(hc, animated: false)
            }
        } catch {
            gLastError = "cannot load chart: \(error)"
            s.finish(saved: -1)
        }
    }
    return 0
}

private func onMain<T>(_ f: @MainActor () -> T) -> T {
    if Thread.isMainThread { return MainActor.assumeIsolated(f) }
    return DispatchQueue.main.sync { MainActor.assumeIsolated(f) }
}

private struct RawCallbacks {   // bmse_callbacks のレイアウト
    var size: UInt32
    var ctx: UnsafeMutableRawPointer?
    var on_close: (@convention(c) (UnsafeMutableRawPointer?, Int32) -> Void)?
    var on_testplay: (@convention(c) (UnsafeMutableRawPointer?, Int32, Double, Double) -> Void)?
}

@_cdecl("bmse_open")
public func bmse_open(_ mcPath: UnsafePointer<CChar>?, _ audioPath: UnsafePointer<CChar>?,
                      _ bgPath: UnsafePointer<CChar>?, _ cbp: UnsafeRawPointer?) -> Int32 {
    return bmse_open_impl(mcPath, audioPath, bgPath, cbp, nil)
}

/// ABI v2: 開いた直後の表示位置 (拍) を指定する
@_cdecl("bmse_open_at")
public func bmse_open_at(_ mcPath: UnsafePointer<CChar>?, _ audioPath: UnsafePointer<CChar>?,
                         _ bgPath: UnsafePointer<CChar>?, _ cbp: UnsafeRawPointer?, _ startBeat: Double) -> Int32 {
    return bmse_open_impl(mcPath, audioPath, bgPath, cbp, startBeat)
}

private func bmse_open_impl(_ mcPath: UnsafePointer<CChar>?, _ audioPath: UnsafePointer<CChar>?,
                            _ bgPath: UnsafePointer<CChar>?, _ cbp: UnsafeRawPointer?, _ startBeat: Double?) -> Int32 {
    guard let mcPath = mcPath else { return 2 }
    let mc = URL(fileURLWithPath: String(cString: mcPath))
    let audio = audioPath.map { URL(fileURLWithPath: String(cString: $0)) }
    let bg = bgPath.map { URL(fileURLWithPath: String(cString: $0)) }
    var cb = Callbacks()
    if let p = cbp {
        let size = p.load(as: UInt32.self)
        let full = MemoryLayout<RawCallbacks>.size
        if size >= UInt32(full) {
            let r = p.load(as: RawCallbacks.self)
            cb = Callbacks(ctx: r.ctx, onClose: r.on_close, onTestPlay: r.on_testplay)
        } else { return 2 }
    }
    return onMain { openOnMain(mc, audio, bg, cb, startBeat) }
}

@_cdecl("bmse_close")
public func bmse_close() {
    onMain {
        guard let s = Session.current, !s.finished else { return }
        var ok = false
        if let st = s.state {
            st.saveNow()
            if st.saveState != .failed { ok = s.writeBack() }
            st.isClosed = true
            st.shutdownAudio()
        }
        s.finish(saved: ok ? 1 : 0)
    }
}

@_cdecl("bmse_is_open")
public func bmse_is_open() -> Int32 { onMain { Session.current != nil ? 1 : 0 } }

@_cdecl("bmse_abi_version")
public func bmse_abi_version() -> Int32 { 2 }

/// 純正経由モード用。1 = 書き戻しモード (Swift が元の mcPath へ直接書く) / 0 = 既定 (一時コピーにだけ書く)
@_cdecl("bmse_set_writeback")
public func bmse_set_writeback(_ on: Int32) { gWriteBack = on != 0 }

/// メインスレッドで同期的に上流の保存を済ませ、一時コピー mc の絶対パスを返す (次の flush / open / close まで有効)。
/// 開いていなくても、閉じた直後の一時コピーが残っていればそのパスを返す。無ければ NULL。
@_cdecl("bmse_flush")
public func bmse_flush() -> UnsafePointer<CChar>? {
    let path: String? = onMain {
        if let s = Session.current, !s.finished {
            s.state?.saveNow()
            return s.tmpMC.path
        }
        return gRetained?.path
    }
    gFlushCStr?.deallocate(); gFlushCStr = nil
    guard let p = path else { return nil }
    let u = Array(p.utf8CString)
    let m = UnsafeMutablePointer<CChar>.allocate(capacity: u.count)
    m.initialize(from: u, count: u.count)
    gFlushCStr = m
    return UnsafePointer(m)
}

/// 閉じたあとに残してある一時コピーを捨てる (「保存せず終了」)
@_cdecl("bmse_discard")
public func bmse_discard() {
    onMain { if let old = gRetained { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()); gRetained = nil } }
}

/// ABI v2 追加: 直近に閉じた時点の表示位置 (拍)。一度も閉じていなければ 0
@_cdecl("bmse_last_beat")
public func bmse_last_beat() -> Double { gLastBeat }

/// 直近の失敗理由 (空文字 = なし)。返した文字列は次の呼び出しまで有効
nonisolated(unsafe) private var gErrCStr: UnsafeMutablePointer<CChar>? = nil
@_cdecl("bmse_last_error")
public func bmse_last_error() -> UnsafePointer<CChar>? {
    gErrCStr?.deallocate()
    let u = Array(gLastError.utf8CString)
    let m = UnsafeMutablePointer<CChar>.allocate(capacity: u.count)
    m.initialize(from: u, count: u.count)
    gErrCStr = m
    return UnsafePointer(m)
}

/// 診断: framework のバンドルと素材の解決を確認する ("bundle=<path> skins=<n> hit.wav=<0/1> plugins=<n>")。返した文字列は次の呼び出しまで有効
nonisolated(unsafe) private var gProbeCStr: UnsafeMutablePointer<CChar>? = nil
@_cdecl("bmse_probe_resources")
public func bmse_probe_resources() -> UnsafePointer<CChar>? {
    let b = Bundle(for: SlideSkin.self)
    let s = "bundle=\(b.bundlePath) skins=\(SlideSkin.shared.allImageNames().count) hit.wav=\(KeySound.resourceURL(for: .hit) != nil ? 1 : 0) plugins=\(BuiltinPlugins.all.count)"
    gProbeCStr?.deallocate()
    let u = Array(s.utf8CString)
    let m = UnsafeMutablePointer<CChar>.allocate(capacity: u.count)
    m.initialize(from: u, count: u.count)
    gProbeCStr = m
    return UnsafePointer(m)
}
