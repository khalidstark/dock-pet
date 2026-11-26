import SwiftUI
import Network
import UserNotifications
import CryptoKit

@main
struct DockPetApp: App {
    @StateObject private var model = Model()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if UserDefaults.standard.bool(forKey: "widgetcheck") { WidgetCheck() } else { ContentView() }
                #else
                ContentView()
                #endif
            }.environmentObject(model)
                .onChange(of: phase, initial: true) { _, p in model.setActive(p != .background) }
        }
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var end: Date?
    @Published var start: Date?
    @Published var fromMac = false
    @Published var line = PetLines.idle(at: Date(), name: PetStore.name, turn: Int.random(in: 0..<3))
    @Published var justDone = false
    @Published var mac = "Looking for the pet on your Mac…"
    @Published var minutes = PetStore.minutes { didSet { PetStore.minutes = minutes } }

    private var timer: Timer?
    private var browser: NWBrowser?
    private var endpoint: NWEndpoint?
    private var busy = false
    private var ticks = 0, turn = Int.random(in: 0..<9)

    func setActive(_ on: Bool) {
        guard on != (timer != nil) else { return }
        timer?.invalidate(); timer = nil
        guard on else { return }
        if !UserDefaults.standard.bool(forKey: "autostart") { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        if browser == nil { browse() }
        Task { await FocusSession.tidy(); refresh(); newLine() }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "autostart"), !PetStore.active { startHere() }      // simulator test: -autostart YES
        #endif
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    }

    private func refresh() { end = PetStore.active ? PetStore.end : nil; start = PetStore.start; fromMac = PetStore.fromMac }

    private func newLine() {
        turn += 1
        if let e = end { line = PetLines.cheer(minutesLeft: max(1, Int(e.timeIntervalSinceNow / 60)), name: PetStore.name, turn: turn) }
        else if justDone { line = PetLines.done(name: PetStore.name) }
        else { line = PetLines.idle(at: Date(), name: PetStore.name, turn: turn) }
    }

    private func tick() {
        ticks += 1
        if let e = end, e <= Date() { justDone = true; Task { await FocusSession.tidy(); refresh(); newLine() } }
        else { refresh() }
        if ticks % 8 == 0 { newLine() }
        if ticks % 3 == 0 { askMac() }
    }

    func startHere() {
        justDone = false
        Task { await FocusSession.start(to: Date().addingTimeInterval(Double(minutes) * 60), fromMac: false); refresh(); newLine() }
    }

    func stop() { Task { await FocusSession.stop(); refresh(); newLine() } }

    // MARK: the pet on the Mac

    private func browse() {
        let b = NWBrowser(for: .bonjour(type: "_dockpet._tcp", domain: nil), using: Model.pairedLink())
        b.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                self?.endpoint = results.first?.endpoint
                if results.isEmpty { self?.mac = "The pet on your Mac is not in reach. Same Wi-Fi?" } else { self?.askMac() }
            }
        }
        b.start(queue: .main); browser = b
    }

    /// An encrypted link that only opens for the other side holding the same pair key (never committed).
    static func pairedLink() -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let key = SymmetricKey(data: Data(pairKey.utf8))
        let code = Data(HMAC<SHA256>.authenticationCode(for: Data("dockpet-link".utf8), using: key))
        let k = code.withUnsafeBytes { DispatchData(bytes: $0) }, id = Data("dockpet".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, k as __DispatchData, id as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        return NWParameters(tls: tls)
    }

    private func askMac() {
        guard let endpoint, !busy else { return }
        let c = NWConnection(to: endpoint, using: Model.pairedLink())
        c.stateUpdateHandler = { s in if case .failed = s { c.cancel() } }
        c.start(queue: .main)
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            c.cancel()
            guard let data, let r = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            Task { @MainActor in await self?.follow(r) }
        }
    }

    /// Copies the Mac's session: starts when it starts, stops when it stops.
    private func follow(_ r: [String: Any]) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        if let n = r["name"] as? String, !n.isEmpty { PetStore.name = String(n.prefix(24)) }
        let on = r["focusing"] as? Bool ?? false
        mac = on ? "Following the focus session on your Mac." : "Linked to the pet on your Mac."
        if on, let e = r["end"] as? Double, e > Date().timeIntervalSince1970 + 2, e < Date().timeIntervalSince1970 + 4 * 3600 {
            let macEnd = Date(timeIntervalSince1970: e)
            if PetStore.end == nil || !PetStore.active || abs(PetStore.end!.timeIntervalSince(macEnd)) > 3 {
                justDone = false
                let s = (r["start"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date()
                await FocusSession.start(from: s, to: macEnd, fromMac: true); refresh(); newLine()
            }
        } else if !on, PetStore.fromMac, PetStore.active {
            await FocusSession.stop(); refresh(); newLine()
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: Model
    var body: some View {
        ZStack {
            Color.petCream.ignoresSafeArea()
            VStack(spacing: 18) {
                Spacer()
                Bubble(text: model.line, size: 19).padding(.horizontal, 30).animation(.default, value: model.line)
                PetImage(pose: model.end != nil ? "pet_talk" : model.justDone ? "pet_cheer" : "pet_wave").frame(height: 230)
                if let end = model.end {
                    Text(timerInterval: Date()...end, countsDown: true)
                        .font(.system(size: 64, weight: .heavy, design: .rounded)).monospacedDigit().foregroundStyle(Color.petInk)
                        .multilineTextAlignment(.center)
                    if let s = model.start { ProgressView(timerInterval: s...end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .tint(Color.petBlue).padding(.horizontal, 50) }
                    Button(action: model.stop) { Text("Stop").frame(maxWidth: .infinity) }
                        .buttonStyle(PetButton(fill: .white)).padding(.horizontal, 50)
                    Text(model.fromMac ? "Started on your Mac. The timer is on your Lock Screen." : "The timer is on your Lock Screen.")
                        .font(.footnote).foregroundStyle(Color.petInk.opacity(0.6))
                } else {
                    HStack(spacing: 10) {
                        ForEach([15, 25, 45, 60], id: \.self) { m in
                            Button { model.minutes = m } label: { Text("\(m)").frame(width: 44) }
                                .buttonStyle(PetButton(fill: model.minutes == m ? Color.petBlue : .white, small: true))
                        }
                    }
                    Button(action: model.startHere) { Text("Focus for \(model.minutes) minutes").frame(maxWidth: .infinity) }
                        .buttonStyle(PetButton(fill: Color.petBlue)).padding(.horizontal, 50)
                }
                Spacer()
                Text(model.mac).font(.footnote).foregroundStyle(Color.petInk.opacity(0.6)).multilineTextAlignment(.center).padding(.horizontal, 30)
            }.padding(.bottom, 12)
        }
    }
}

struct PetButton: ButtonStyle {
    var fill: Color
    var small = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: small ? 16 : 18, weight: .bold, design: .rounded))
            .foregroundStyle(fill == .white ? Color.petInk : .white)
            .padding(.vertical, small ? 9 : 14).padding(.horizontal, small ? 4 : 12)
            .background(RoundedRectangle(cornerRadius: 14).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.petInk, lineWidth: 2))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

#if DEBUG
/// Simulator test: the widget faces at their Home Screen sizes (-widgetcheck YES).
struct WidgetCheck: View {
    func box(_ e: PetEntry, _ medium: Bool) -> some View {
        PetHomeView(entry: e, medium: medium).padding(16).frame(width: medium ? 338 : 158, height: 158)
            .background(RoundedRectangle(cornerRadius: 22).fill(Color.petCream))
    }
    var body: some View {
        let end = Date().addingTimeInterval(1490)
        ZStack { Color.gray.ignoresSafeArea()
            VStack(spacing: 14) {
                HStack(spacing: 14) { box(PetEntry(date: Date(), line: "Ready for a focus round?"), false)
                    box(PetEntry(date: Date(), end: end, line: "فاضل 24 دقيقة. شد حيلك."), false) }
                box(PetEntry(date: Date(), line: "One session, Khalid. Just one."), true)
                box(PetEntry(date: Date(), end: end, line: "24 minutes left. You've got this."), true)
                box(PetEntry(date: Date(), done: true, line: PetLines.done(name: "Khalid")), true)
            } }
    }
}
#endif
