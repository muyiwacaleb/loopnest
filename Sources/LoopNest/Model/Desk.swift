import Foundation

/// The four places a channel can be sent. Each one is an existing per-channel switch.
enum DeskDest: Int, CaseIterable {
    case speakers, stream, meeting, record

    var title: String {
        switch self {
        case .speakers: return "Speakers"
        case .stream: return "LoopNest Stream"
        case .meeting: return "LoopNest Meeting"
        case .record: return "Recording mix"
        }
    }
    var switchPath: WritableKeyPath<StripSettings, Bool> {
        switch self {
        case .speakers: return \.toMonitor
        case .stream: return \.toStream
        case .meeting: return \.toMeeting
        case .record: return \.toRecord
        }
    }
}

enum CableState { case live, armed, waiting }

/// Everything that decides how one cable is drawn, kept free of UI so the self-test can check it.
struct CableFacts {
    var bypass = false          // LoopNest is OFF
    var active = true           // the app is playing / the input is connected
    var ready = true            // the destination device exists
    var talkClosed = false      // push-to-talk mic that is not being held
    var silenced = false        // muted, soloed out, fader at -inf, group muted or submix-only
    var destMuted = false
    var standby = false         // destination is set up but not taking audio yet (recorder stopped)

    var state: CableState {
        if bypass || !active || !ready { return .waiting }
        if talkClosed { return .armed }
        if silenced || destMuted { return .waiting }
        return standby ? .armed : .live
    }
}

/// Sending a call app back into the meeting mix means the people on the call hear themselves.
func wouldEcho(channelID: String, to dest: DeskDest, on: Bool) -> Bool {
    on && dest == .meeting && callApps.contains(channelID)
}
