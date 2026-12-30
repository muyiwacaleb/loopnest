import AVFoundation
import AudioToolbox

/// Copies the audio passing through one point of the playback graph, on the audio thread, with no added delay.
/// (AVAudioSinkNode is only driven from the input chain, so a sink fed by a mixer was never called: that is why
/// LoopNest Stream stayed silent in OBS while the meters, which use taps, still moved.)
final class PassTap {
    typealias Block = (AVAudioFrameCount, UnsafePointer<AudioBufferList>) -> Void
    /// A bypassed effect: audio goes through unchanged. Connect its output to something that is pulled.
    let node = AVAudioUnitDelay()
    private final class Box { let block: Block; init(_ b: @escaping Block) { block = b } }
    private let box: Box

    init(_ block: @escaping Block) {
        box = Box(block)
        node.bypass = true
        let notify: AURenderCallback = { ref, actions, _, bus, frames, data in
            let a = actions.pointee
            guard a.contains(.unitRenderAction_PostRender), !a.contains(.unitRenderAction_PostRenderError),
                  bus == 0, let data else { return noErr }
            Unmanaged<Box>.fromOpaque(ref).takeUnretainedValue().block(frames, UnsafePointer(data))
            return noErr
        }
        AudioUnitAddRenderNotify(node.audioUnit, notify, Unmanaged.passUnretained(box).toOpaque())
    }
}
