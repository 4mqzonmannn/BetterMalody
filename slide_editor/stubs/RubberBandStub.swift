// Rubber Band(GPL)を入れないための差し替え。init? が常に nil → GameAudio は stretched=nil で動く(減速は無効)。
import Foundation
final class RubberBandPCMSource: PCMSource {
    let sampleRate: Double = 44100
    let rate: Double = 1
    let engineLabel: String = ""
    init?(base: PCMSource, rate: Double, sharp: Bool) { return nil }
    func seek(to frame: Int64) {}
    func read(into l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, frames: Int) -> Int { 0 }
}
