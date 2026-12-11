// .metal が dylib に入らない (CLT に metal コンパイラが無い) ため、実行時コンパイルへ差し替える。
// 上流の MetalContext は makeDefaultLibrary(bundle:) / makeDefaultLibrary() しか見ないので、
// Metal デバイスの具象クラスの該当セレクタを、「元が nil のときだけソースから作る」ものに差し替える。
import Metal
import ObjectiveC

enum BMSEShaders {
    nonisolated(unsafe) private static var installed = false
    nonisolated(unsafe) private static var cache: MTLLibrary?

    private static func compile(_ dev: MTLDevice) -> MTLLibrary? {
        if let c = cache, c.device === dev { return c }
        let lib = try? dev.makeLibrary(source: bmseShaderSource, options: nil)
        if lib == nil { NSLog("[bmse] shader compile failed") }
        cache = lib
        return lib
    }

    static func install() {
        guard !installed, let dev = MTLCreateSystemDefaultDevice() else { return }
        installed = true
        let cls: AnyClass = object_getClass(dev)!

        // - (id)newDefaultLibrary
        do {
            let sel = NSSelectorFromString("newDefaultLibrary")
            if let m = class_getInstanceMethod(cls, sel) {
                typealias F = @convention(c) (AnyObject, Selector) -> UnsafeMutableRawPointer?
                let orig = unsafeBitCast(method_getImplementation(m), to: F.self)
                let blk: @convention(block) (AnyObject) -> UnsafeMutableRawPointer? = { me in
                    if let r = orig(me, sel) { return r }
                    // new* 系は +1 (retained) を返す約束なので passRetained
                    return compile(me as! MTLDevice).map { Unmanaged.passRetained($0 as AnyObject).toOpaque() }
                }
                class_replaceMethod(cls, sel, imp_implementationWithBlock(blk), method_getTypeEncoding(m))
            }
        }
        // - (id)newDefaultLibraryWithBundle:(NSBundle*)b error:(NSError**)e
        do {
            let sel = NSSelectorFromString("newDefaultLibraryWithBundle:error:")
            if let m = class_getInstanceMethod(cls, sel) {
                typealias F = @convention(c) (AnyObject, Selector, AnyObject?, UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
                let orig = unsafeBitCast(method_getImplementation(m), to: F.self)
                let blk: @convention(block) (AnyObject, AnyObject?, UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? = { me, b, e in
                    if let r = orig(me, sel, b, e) { return r }
                    guard let l = compile(me as! MTLDevice) else { return nil }
                    return Unmanaged.passRetained(l as AnyObject).toOpaque()
                }
                class_replaceMethod(cls, sel, imp_implementationWithBlock(blk), method_getTypeEncoding(m))
            }
        }
    }
}
