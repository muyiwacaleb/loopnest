import SwiftUI
import AppKit
import Combine

/// The routing desk: every channel on the left, the four places it can go on the right, and a cable for each send.
/// Drag a channel's jack onto a destination to connect it; point at a cable and click the cross to remove it.
struct DeskView: View {
    @EnvironmentObject var app: AppState
    @LState private var bank = 0                       // 0 all, 1 inputs, 2 apps
    @LState private var scroll: CGFloat = 0
    @LState private var hover: DeskHover? = nil
    @LState private var drag: DeskDrag? = nil
    @LState private var redraw = 0

    private let rowH: CGFloat = 86, rowGap: CGFloat = 8, pad: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            FeedbackBanner()
            toolbar
            GeometryReader { geo in desk(geo.size) }
        }
        // Channels publish their own changes; the cables are drawn here, so listen to all of them.
        .onReceive(Publishers.MergeMany(app.strips.map { $0.objectWillChange })) { _ in
            DispatchQueue.main.async { redraw &+= 1 }
        }
        .onDisappear { app.talk(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if drag == nil { app.talk(false) }
        }
    }

    private var shown: [Strip] {
        app.strips.filter { bank == 0 || (bank == 1) == ($0.kind == .input) }
    }

    // MARK: toolbar
    private var toolbar: some View {
        HStack(spacing: 14) {
            Picker("", selection: $bank) {
                Text("All \(app.strips.count)").tag(0)
                Text("Inputs \(app.micStrips.count)").tag(1)
                Text("Apps \(app.strips.count - app.micStrips.count)").tag(2)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 230)
            legend("Live", [])
            legend("Armed", [6, 4])
            legend("Waiting", [2, 4])
            Spacer()
            Toggle("Push to talk", isOn: $app.pttMode).toggleStyle(.switch).controlSize(.small)
                .help("Keeps every microphone closed until you hold the talk button or your push-to-talk key.")
            talkButton
            Menu { InputMenuItems { app.addInput($0) }
                Divider()
                ForEach(app.addableApps(), id: \.id) { a in Button(a.name) { app.addApp(a.members) } }
            } label: { Label("Add channel", systemImage: "plus") }
                .fixedSize()
        }
        .padding(.horizontal, pad).padding(.vertical, 8)
    }

    private func legend(_ name: String, _ dash: [CGFloat]) -> some View {
        HStack(spacing: 5) {
            Path { p in p.move(to: CGPoint(x: 0, y: 1)); p.addLine(to: CGPoint(x: 22, y: 1)) }
                .stroke(name == "Waiting" ? Theme.dim : Theme.green, style: StrokeStyle(lineWidth: 2, dash: dash))
                .frame(width: 22, height: 2)
            Text(name).font(.system(size: 11)).foregroundColor(Theme.dim)
        }
    }

    private var talkButton: some View {
        Label(app.talking ? "Talking" : "Hold to talk", systemImage: app.talking ? "mic.fill" : "mic.slash")
            .font(.system(size: 12, weight: .bold))
            .frame(width: 116, height: 26)
            .foregroundColor(app.talking ? .black : Theme.text)
            .background(RoundedRectangle(cornerRadius: 7).fill(app.talking ? Theme.green : Color.white.opacity(0.09)))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in app.talk(true) }.onEnded { _ in app.talk(false) })
            .opacity(app.pttMode ? 1 : 0.4)
            .help(app.pttMode ? "Your microphones are open only while you hold this." : "Turn on Push to talk first.")
    }

    // MARK: layout
    private struct Metrics {
        var size: CGSize
        var rowW: CGFloat, cardW: CGFloat, cardH: CGFloat, cardsX: CGFloat
    }
    private func metrics(_ size: CGSize) -> Metrics {
        let cardW = max(240, min(330, size.width * 0.26))
        let gap = max(130, min(300, size.width * 0.18))
        let cardsX = size.width - pad - cardW
        let cardH = max(104, min(150, (size.height - 16 - 30) / 4))
        return Metrics(size: size, rowW: max(420, cardsX - gap - pad), cardW: cardW, cardH: cardH, cardsX: cardsX)
    }

    private func desk(_ size: CGSize) -> some View {
        let m = metrics(size)
        let cables = self.cables(m)
        return ZStack(alignment: .topLeading) {
            cableHoverArea(cables, m)
            sources(m)
            VStack(spacing: 10) {
                ForEach(DeskDest.allCases, id: \.rawValue) { d in
                    DeskDestCard(dest: d, count: shown.filter { $0.s[keyPath: d.switchPath] }.count,
                                 lit: drag != nil || hover == .dest(d))
                        .frame(width: m.cardW, height: m.cardH)
                        .onHover { inside in hover = inside ? .dest(d) : nil }
                }
            }
            .offset(x: m.cardsX, y: 8)
            cableLayer(cables, m).allowsHitTesting(false)
            removeButton(cables)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .coordinateSpace(name: "desk")
        .clipped()
    }

    private func sources(_ m: Metrics) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: rowGap) {
                ForEach(shown) { s in
                    DeskRow(strip: s, color: color(for: s))
                        .frame(width: m.rowW, height: rowH)
                        .overlay(alignment: .trailing) { jack(s).offset(x: 9) }
                        .onHover { inside in hover = inside ? .source(s.id) : nil }
                }
                if app.strips.isEmpty { EmptyHint().frame(width: m.rowW) }
            }
            .padding(.leading, pad).padding(.trailing, 12).padding(.vertical, 8)
            .background(GeometryReader { g in
                Color.clear.preference(key: DeskScrollKey.self, value: g.frame(in: .named("deskScroll")).minY)
            })
        }
        .coordinateSpace(name: "deskScroll")
        .onPreferenceChange(DeskScrollKey.self) { scroll = $0 }
        .frame(width: m.rowW + pad + 12)
    }

    private func jack(_ s: Strip) -> some View {
        Circle().fill(Theme.well)
            .overlay(Circle().stroke(color(for: s), lineWidth: 3))
            .overlay(Circle().fill(color(for: s)).frame(width: 6, height: 6))
            .frame(width: 18, height: 18)
            .contentShape(Circle().inset(by: -6))
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("desk"))
                .onChanged { g in drag = DeskDrag(id: s.id, start: g.startLocation, point: g.location) }
                .onEnded { g in drop(s, at: g.location) })
            .help("Drag onto a destination to send \(s.displayName) there")
    }

    private func drop(_ s: Strip, at p: CGPoint) {
        defer { drag = nil }
        guard let size = sizeBox.size else { return }
        let m = metrics(size)
        guard p.x >= m.cardsX - 20 else { return }
        let index = Int((p.y - 8) / (m.cardH + 10))
        guard let d = DeskDest(rawValue: index), p.y >= 8 else { return }
        app.requestRoute(s, to: d, on: true)
    }

    /// The drop handler needs the size the desk was last laid out with.
    @LState private var sizeBox = DeskSizeBox()

    // MARK: cables
    private func color(for s: Strip) -> Color {
        if s.s.colorIdx > 0 && s.s.colorIdx < channelColors.count { return channelColors[s.s.colorIdx] }
        let palette = s.kind == .input ? [Theme.green, Color(red: 0.35, green: 0.85, blue: 0.85)]
            : [Theme.purple, Theme.blue, Theme.gold, Color(red: 0.95, green: 0.45, blue: 0.7), Color(red: 0.95, green: 0.55, blue: 0.35)]
        return palette[s.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count]
    }

    private func state(_ s: Strip, _ d: DeskDest) -> CableState {
        let master = app.master
        var f = CableFacts()
        f.bypass = app.bypass
        f.active = s.isActive
        f.talkClosed = app.pttMode && !app.talking && s.kind == .input && s.s.mute
        let soloedOut = !s.s.solo && app.allStrips.contains { $0.s.solo }
        let groupMuted = s.s.group.map { master.vcaMute.indices.contains($0) && master.vcaMute[$0] } ?? false
        let subOnly = s.s.subOnly && (s.s.sub1 > 0 || s.s.sub2 > 0)
        f.silenced = s.s.mute || soloedOut || groupMuted || subOnly || s.s.gainDB <= StripSettings.minDB
        switch d {
        case .speakers: f.destMuted = master.mute && s.s.outputUID == nil
        case .stream: f.ready = app.stream.running; f.destMuted = master.streamMute
        case .meeting: f.ready = app.meeting.running
        case .record: f.standby = !(app.recorder.isRecording && app.recorder.mainSource == 2)
        }
        return f.state
    }

    private func cables(_ m: Metrics) -> [DeskCable] {
        sizeBox.size = m.size
        let list = shown
        var out: [DeskCable] = []
        for d in DeskDest.allCases {
            let connected = list.enumerated().filter { $0.element.s[keyPath: d.switchPath] }
            let spread = min(14, (m.cardH - 28) / CGFloat(max(1, connected.count - 1)))
            let mid = 8 + CGFloat(d.rawValue) * (m.cardH + 10) + m.cardH / 2
            for (n, item) in connected.enumerated() {
                let y = scroll + 8 + CGFloat(item.offset) * (rowH + rowGap) + rowH / 2
                let visible = y > 0 && y < m.size.height
                let a = CGPoint(x: pad + m.rowW + 9, y: max(2, min(m.size.height - 2, y)))
                let b = CGPoint(x: m.cardsX, y: mid + (CGFloat(n) - CGFloat(connected.count - 1) / 2) * spread)
                out.append(DeskCable(strip: item.element, dest: d, a: a, b: b, color: color(for: item.element),
                                     state: state(item.element, d), offscreen: !visible))
            }
        }
        return out
    }

    private func focused(_ c: DeskCable) -> Bool {
        switch hover {
        case .source(let id): return c.strip.id == id
        case .dest(let d): return c.dest == d
        case .cable(let id, let d): return c.strip.id == id && c.dest == d
        case nil: return true
        }
    }

    private func cableLayer(_ cables: [DeskCable], _ m: Metrics) -> some View {
        Canvas { ctx, _ in
            for c in cables.sorted(by: { !focused($0) && focused($1) }) {
                let strong = focused(c)
                let dim: Double = (strong ? 1 : 0.14) * (c.offscreen ? 0.35 : 1)
                let tint = c.state == .waiting ? Theme.dim : c.color
                let dash: [CGFloat] = c.state == .live ? [] : (c.state == .armed ? [8, 5] : [2, 6])
                if c.state == .live { ctx.stroke(c.path, with: .color(tint.opacity(0.22 * dim)), lineWidth: 7) }
                ctx.stroke(c.path, with: .color(tint.opacity(dim)),
                           style: StrokeStyle(lineWidth: hover != nil && strong ? 3.5 : 2.5, lineCap: .round, dash: dash))
                ctx.fill(Path(ellipseIn: CGRect(x: c.b.x - 4, y: c.b.y - 4, width: 8, height: 8)), with: .color(tint.opacity(dim)))
            }
            if let d = drag {
                var p = Path(); p.move(to: d.start)
                let dx = (d.point.x - d.start.x) * 0.5
                p.addCurve(to: d.point, control1: CGPoint(x: d.start.x + dx, y: d.start.y), control2: CGPoint(x: d.point.x - dx, y: d.point.y))
                ctx.stroke(p, with: .color(Theme.text), style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
            }
        }
        .frame(width: m.size.width, height: m.size.height)
    }

    /// The strip of desk between the two columns: finds the cable nearest the pointer.
    private func cableHoverArea(_ cables: [DeskCable], _ m: Metrics) -> some View {
        let left = pad + m.rowW + 12
        return Color.clear.contentShape(Rectangle())
            .frame(width: max(0, m.cardsX - left), height: m.size.height)
            .onContinuousHover(coordinateSpace: .named("desk")) { phase in
                guard case .active(let p) = phase else { return }
                var best: (CGFloat, DeskCable)?
                for c in cables where !c.offscreen {
                    let dist = c.distance(to: p)
                    if dist < 9 && dist < (best?.0 ?? .infinity) { best = (dist, c) }
                }
                let next = best.map { DeskHover.cable($0.1.strip.id, $0.1.dest) }
                if next != hover { hover = next }
            }
            .offset(x: left)
    }

    @ViewBuilder private func removeButton(_ cables: [DeskCable]) -> some View {
        if case .cable(let id, let dest) = hover, let c = cables.first(where: { $0.strip.id == id && $0.dest == dest }) {
            let mid = c.point(0.5)
            Button {
                app.setRoute(c.strip, to: c.dest, on: false)
                hover = nil
            } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 20))
                    .foregroundStyle(Color.white, Theme.red)
            }
            .buttonStyle(.plain)
            .help("Stop sending \(c.strip.displayName) to \(c.dest.title). Undo with the arrow in the toolbar.")
            .position(mid)
        }
    }
}

private enum DeskHover: Equatable { case source(String), dest(DeskDest), cable(String, DeskDest) }
private struct DeskDrag { var id: String; var start: CGPoint; var point: CGPoint }
/// Plain reference box: writing to it while laying out must not trigger another layout.
private final class DeskSizeBox { var size: CGSize? }
private struct DeskScrollKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct DeskCable {
    let strip: Strip
    let dest: DeskDest
    let a: CGPoint, b: CGPoint
    let color: Color
    let state: CableState
    let offscreen: Bool

    private var c1: CGPoint { CGPoint(x: a.x + (b.x - a.x) * 0.5, y: a.y) }
    private var c2: CGPoint { CGPoint(x: b.x - (b.x - a.x) * 0.5, y: b.y) }
    var path: Path {
        var p = Path(); p.move(to: a); p.addCurve(to: b, control1: c1, control2: c2); return p
    }
    func point(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t
        return CGPoint(x: w0 * a.x + w1 * c1.x + w2 * c2.x + w3 * b.x,
                       y: w0 * a.y + w1 * c1.y + w2 * c2.y + w3 * b.y)
    }
    func distance(to p: CGPoint) -> CGFloat {
        (0...60).map { i -> CGFloat in
            let q = point(CGFloat(i) / 60)
            return hypot(q.x - p.x, q.y - p.y)
        }.min() ?? .infinity
    }
}

/// One channel: name and state, fader and meter, level, mute / listen and the four send switches.
private struct DeskRow: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var strip: Strip
    let color: Color

    private var category: String {
        if strip.kind == .input { return "INPUT" }
        return callApps.contains(strip.id) ? "CALL APP" : "APP"
    }
    private var status: String {
        if app.bypass { return "LoopNest is off" }
        if !strip.isActive { return strip.kind == .input ? "Disconnected" : "Idle" }
        if strip.s.mute { return app.pttMode && strip.kind == .input ? "Hold to talk" : "Muted" }
        if wouldEcho(channelID: strip.id, to: .meeting, on: strip.s.toMeeting) { return "Echo risk: in meeting" }
        if let u = strip.s.outputUID, let d = app.devices.first(where: { $0.uid == u }) { return "Plays on \(d.name)" }
        if strip.s.subOnly && (strip.s.sub1 > 0 || strip.s.sub2 > 0) { return "Through submix only" }
        return strip.kind == .input ? "Listening" : "Playing"
    }

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(category).font(.system(size: 9, weight: .heavy)).foregroundColor(color)
                Text(strip.displayName).font(.system(size: 14, weight: .bold)).lineLimit(1)
                Text(status).font(.system(size: 10)).lineLimit(1)
                    .foregroundColor(status.hasPrefix("Echo") ? Theme.orange : Theme.dim)
            }.frame(width: 130, alignment: .leading)
            VStack(spacing: 5) {
                Slider(value: Binding(get: { strip.s.gainDB }, set: { app.setGain(strip, db: $0) }), in: StripSettings.minDB...6)
                    .tint(color)
                LayerMeter(meter: strip.meter, vertical: false).frame(height: 8)
            }.frame(maxWidth: .infinity)
            VStack(alignment: .trailing, spacing: 7) {
                HStack(spacing: 6) {
                    Text(dbText(strip.s.gainDB)).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(color)
                        .frame(width: 44, alignment: .trailing)
                        .onTapGesture(count: 2) { app.setGain(strip, db: 0) }
                        .help("Double-click to return to 0 dB")
                    iconButton(strip.s.mute ? "speaker.slash.fill" : "speaker.wave.2.fill", on: strip.s.mute, tint: Theme.orange, help: "Mute") { app.toggleMute(strip) }
                    iconButton("headphones", on: strip.pfl, tint: Theme.green, help: "Listen before the fader (headphones)") { strip.pfl.toggle() }
                }
                HStack(spacing: 4) {
                    send(.speakers, "speaker.wave.3.fill")
                    send(.stream, "dot.radiowaves.left.and.right")
                    send(.meeting, "person.2.fill")
                    send(.record, "record.circle")
                }
            }
        }
        .padding(.leading, 12).padding(.trailing, 16)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.strip))
        .overlay(alignment: .leading) { Capsule().fill(color).frame(width: 3).padding(.vertical, 12) }
        .contextMenu {
            if strip.kind == .input { Menu("Change input") { InputMenuItems { app.changeInput(strip, to: $0) } } }
            Button("Remove channel") { app.removeStrip(strip) }
        }
    }

    @ViewBuilder private var icon: some View {
        if let i = strip.icon { Image(nsImage: i).resizable() }
        else { Image(systemName: strip.kind == .input ? "mic.fill" : "app").font(.system(size: 20)).foregroundColor(color) }
    }

    private func iconButton(_ symbol: String, on: Bool, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11))
                .frame(width: 28, height: 22)
                .foregroundColor(on ? .black : Theme.text)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? tint : Color.white.opacity(0.08)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    private func send(_ d: DeskDest, _ symbol: String) -> some View {
        let on = strip.s[keyPath: d.switchPath]
        return iconButton(symbol, on: on, tint: color, help: (on ? "Stop sending to " : "Send to ") + d.title) {
            app.requestRoute(strip, to: d, on: !on)
        }
    }
}

/// One destination: what it is, whether it is taking audio, its meter and (where it has one) its level.
private struct DeskDestCard: View {
    @EnvironmentObject var app: AppState
    let dest: DeskDest
    let count: Int
    let lit: Bool

    private var symbol: String {
        switch dest {
        case .speakers: return "speaker.wave.3.fill"
        case .stream: return "dot.radiowaves.left.and.right"
        case .meeting: return "person.2.fill"
        case .record: return "record.circle"
        }
    }
    private var tint: Color {
        switch dest {
        case .speakers: return Theme.gold
        case .stream: return Theme.red
        case .meeting: return Theme.blue
        case .record: return Theme.orange
        }
    }
    private var meter: Meter {
        switch dest {
        case .speakers: return app.engine.masterMeter
        case .stream: return app.engine.streamMeter
        case .meeting: return app.engine.meetingMeter
        case .record: return app.engine.recMeter
        }
    }
    private var title: String {
        guard dest == .speakers else { return dest.title }
        let id = app.master.outputUID.flatMap { CA.deviceID(forUID: $0) } ?? CA.defaultOutput()
        return app.devices.first { $0.id == id }?.name ?? "Speakers"
    }
    private var status: String {
        let sources = "\(count) source\(count == 1 ? "" : "s")"
        if app.bypass { return "LoopNest is off" }
        switch dest {
        case .speakers: return app.master.mute ? "Muted" : "\(sources) · what you hear"
        case .stream:
            if !app.stream.running { return app.driverInstalled ? "Not live (see Stream page)" : "Driver not installed" }
            return app.master.streamMute ? "Muted" : "\(sources) · OBS, vMix"
        case .meeting:
            if !app.meeting.running { return app.driverInstalled ? "Not live (see Stream page)" : "Driver not installed" }
            return "\(sources) · Zoom, Meet, Teams"
        case .record:
            let using = app.recorder.mainSource == 2
            if app.recorder.isRecording { return using ? "Recording · \(sources)" : "Recording another mix" }
            return using ? "\(sources) · press REC to start" : "REC is set to another mix"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundColor(tint).frame(width: 18)
                Text(title).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Spacer(minLength: 4)
                muteButton
            }
            Text(status).font(.system(size: 10)).foregroundColor(Theme.dim).lineLimit(1)
            LayerMeter(meter: meter, vertical: false).frame(height: 8)
            control
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(lit ? 0.9 : 0.3), lineWidth: lit ? 2 : 1))
    }

    @ViewBuilder private var muteButton: some View {
        if dest == .speakers { mute(app.master.mute) { app.master.mute.toggle() } }
        if dest == .stream { mute(app.master.streamMute) { app.master.streamMute.toggle() } }
    }
    private func mute(_ on: Bool, _ action: @escaping () -> Void) -> some View {
        PillButton(label: "MUTE", on: on, tint: Theme.orange, action: action).frame(width: 46)
    }

    @ViewBuilder private var control: some View {
        switch dest {
        case .speakers: level(Binding(get: { app.master.gainDB }, set: { app.master.gainDB = $0 }), app.master.gainDB)
        case .stream: level(Binding(get: { app.master.streamGainDB }, set: { app.master.streamGainDB = $0 }), app.master.streamGainDB)
        case .record where app.recorder.mainSource != 2 && !app.recorder.isRecording:
            Button("Record this mix") { app.recorder.mainSource = 2 }.controlSize(.small)
                .help("Makes the toolbar REC button record the channels connected here.")
        default: EmptyView()
        }
    }
    private func level(_ value: Binding<Float>, _ db: Float) -> some View {
        HStack(spacing: 6) {
            Slider(value: value, in: StripSettings.minDB...6).controlSize(.small).tint(tint)
            Text(dbText(db)).font(.system(size: 10, design: .monospaced)).frame(width: 38, alignment: .trailing)
        }
    }
}
