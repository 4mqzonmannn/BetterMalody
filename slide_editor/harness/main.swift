// 最小の Catalyst ホスト: dlopen → bmse_open → ログ。環境変数 BMSE_DYLIB / BMSE_MC / BMSE_AUDIO。
import UIKit

typealias OpenFn = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafeRawPointer?) -> Int32
struct CB {
    var size: UInt32
    var ctx: UnsafeMutableRawPointer?
    var on_close: (@convention(c) (UnsafeMutableRawPointer?, Int32) -> Void)?
    var on_testplay: (@convention(c) (UnsafeMutableRawPointer?, Int32, Double, Double) -> Void)?
}
func log(_ s: String) { print("[harness] \(s)"); fflush(stdout) }

final class VC: UIViewController {
    override func viewDidLoad() { view.backgroundColor = .darkGray }
    var did = false
    override func viewDidAppear(_ a: Bool) {
        super.viewDidAppear(a)
        if did { return }; did = true
        let env = ProcessInfo.processInfo.environment
        guard let h = dlopen(env["BMSE_DYLIB"], RTLD_NOW | RTLD_LOCAL) else { log("dlopen failed: \(String(cString: dlerror()))"); return }
        log("dlopen ok")
        if let pr = dlsym(h, "bmse_probe_resources") {
            let f = unsafeBitCast(pr, to: (@convention(c) () -> UnsafePointer<CChar>?).self)
            log("probe: \(f().map { String(cString: $0) } ?? "nil")")
        } else { log("probe: symbol missing") }
        let open = unsafeBitCast(dlsym(h, "bmse_open"), to: OpenFn.self)
        var cb = CB(size: UInt32(MemoryLayout<CB>.size), ctx: nil,
            on_close: { _, saved in log("on_close saved=\(saved)") },
            on_testplay: { _, fb, sec, beat in log("on_testplay fromBeginning=\(fb) sec=\(sec) beat=\(beat)") })
        let r = (env["BMSE_AUDIO"] ?? "").isEmpty
            ? open(env["BMSE_MC"], nil, nil, &cb) : open(env["BMSE_MC"], env["BMSE_AUDIO"], nil, &cb)
        log("bmse_open -> \(r)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            var n = 0, metal = 0
            func walk(_ v: UIView) { n += 1; if v.layer is CAMetalLayer { metal += 1 }; v.subviews.forEach(walk) }
            let p = self.presentedViewController
            if let pv = p?.view { walk(pv) }
            log("presented=\(p.map { String(describing: type(of: $0)) } ?? "nil") views=\(n) metalLayers=\(metal) size=\(p?.view.bounds.size ?? .zero)")
        }
        if let s = env["BMSE_CLOSE_AFTER"], let t = Double(s) {
            let c = unsafeBitCast(dlsym(h, "bmse_close"), to: (@convention(c) () -> Void).self)
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { log("bmse_close"); c() }
        }
    }
}
@main class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds); window?.rootViewController = VC(); window?.makeKeyAndVisible(); return true
    }
}
