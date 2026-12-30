import Foundation
import CRing

/// Reads interleaved stereo frames from a ring on the audio thread. The work is done in CRing/CPlayer.c:
/// matched clocks play bit for bit, other rates and drifting clocks use windowed-sinc resampling, and the
/// cushion sizes itself to the writer's bursts so there are no dropped or repeated samples.
final class RingPlayer {
    private let player: OpaquePointer = cplayer_create()
    deinit { cplayer_destroy(player) }

    /// Times the reader ran out of audio and had to wait for the buffer to refill.
    var underruns: Int { Int(cplayer_underruns(player)) }

    /// ratio = ring rate / output rate.
    func render(ring: OpaquePointer, n: Int, ratio: Double, l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        cplayer_render(player, ring, ratio, l, r, UInt32(n))
    }
}
