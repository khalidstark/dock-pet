import Foundation
import SwiftUI
import ActivityKit
import WidgetKit
import UserNotifications
import AppIntents

/// What the Lock Screen activity shows for one focus session.
struct FocusAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable { var line: String }
    var start: Date
    var end: Date
    var name: String
}

/// The session, shared between the app and the widgets.
enum PetStore {
    static let d = UserDefaults(suiteName: "group.com.vu4w4wcm97.dockpet") ?? .standard
    private static func date(_ k: String) -> Date? { let t = d.double(forKey: k); return t > 0 ? Date(timeIntervalSince1970: t) : nil }
    static var start: Date? { get { date("start") } set { d.set(newValue?.timeIntervalSince1970 ?? 0, forKey: "start") } }
    static var end: Date? { get { date("end") } set { d.set(newValue?.timeIntervalSince1970 ?? 0, forKey: "end") } }
    static var fromMac: Bool { get { d.bool(forKey: "fromMac") } set { d.set(newValue, forKey: "fromMac") } }
    static var name: String { get { d.string(forKey: "name") ?? "boss" } set { d.set(newValue, forKey: "name") } }
    static var minutes: Int { get { let m = d.integer(forKey: "minutes"); return m > 0 ? m : 25 } set { d.set(newValue, forKey: "minutes") } }
    static var active: Bool { (end ?? .distantPast) > Date() }
}

enum PetLines {
    /// The same encouraging lines the pet says on the Mac.
    static func cheer(minutesLeft m: Int, name: String, turn: Int) -> String {
        let all = ["Keep going.", "You're doing great, \(name).", "\(m) minutes left. You've got this.", "One page at a time.",
                   "Don't stop now.", "كمّل، إنت قدها.", "يلا يا بطل.", "فاضل \(m) دقيقة. شد حيلك.", "ركّز، قربت تخلص."]
        return all[abs(turn) % all.count]
    }
    static func idle(at date: Date, name: String, turn: Int) -> String {
        let all: [String]
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: all = ["Morning, \(name).", "Sabah el kheir, \(name).", "What are we building today?"]
        case 12..<17: all = ["Afternoon, \(name).", "Ready for a focus round?", "One session, \(name). Just one."]
        case 17..<23: all = ["Evening, \(name).", "Long day, \(name)?", "One more round before bed?"]
        default: all = ["It's late, \(name).", "You should sleep too, \(name).", "Tomorrow we go again."]
        }
        return all[abs(turn) % all.count]
    }
    static func done(name: String) -> String { "Session done! Nice work, \(name)." }
}

enum FocusSession {
    /// Starts the Lock Screen activity, the reminders and the widget for a session that ends at `end`.
    @MainActor static func start(from start: Date = Date(), to end: Date, fromMac: Bool) async {
        await endActivities()
        PetStore.start = start; PetStore.end = end; PetStore.fromMac = fromMac
        let name = PetStore.name
        let left = max(1, Int(end.timeIntervalSinceNow / 60))
        let attrs = FocusAttributes(start: start, end: end, name: name)
        let state = FocusAttributes.ContentState(line: PetLines.cheer(minutesLeft: left, name: name, turn: Int.random(in: 0..<9)))
        _ = try? Activity.request(attributes: attrs, content: .init(state: state, staleDate: end))
        schedule(until: end, name: name)
        WidgetCenter.shared.reloadAllTimelines()
    }

    @MainActor static func stop() async {
        PetStore.end = nil; PetStore.start = nil; PetStore.fromMac = false
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        await endActivities()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Clears a session that ran out while the app was closed.
    @MainActor static func tidy() async {
        if let e = PetStore.end, e <= Date() {
            PetStore.end = nil; PetStore.start = nil; PetStore.fromMac = false
            await endActivities(); WidgetCenter.shared.reloadAllTimelines()
        }
    }

    static func endActivities() async {
        for a in Activity<FocusAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }

    /// Encouraging lines every few minutes, and one when the time is up. They land on the Lock Screen.
    static func schedule(until end: Date, name: String) {
        let c = UNUserNotificationCenter.current()
        c.removeAllPendingNotificationRequests()
        var t = Date().addingTimeInterval(Double.random(in: 240...420)), turn = Int.random(in: 0..<9)
        while t < end.addingTimeInterval(-90) {
            let n = UNMutableNotificationContent()
            let left = max(1, Int(end.timeIntervalSince(t) / 60))
            n.title = PetLines.cheer(minutesLeft: left, name: name, turn: turn)
            n.body = "\(left) min left in this session."
            c.add(UNNotificationRequest(identifier: "cheer\(turn)", content: n,
                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, t.timeIntervalSinceNow), repeats: false)))
            turn += 1; t = t.addingTimeInterval(Double.random(in: 240...420))
        }
        let n = UNMutableNotificationContent()
        n.title = PetLines.done(name: name); n.body = "Open DockPet to clear the timer."; n.sound = .default
        c.add(UNNotificationRequest(identifier: "done", content: n,
                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, end.timeIntervalSinceNow), repeats: false)))
    }
}

/// The widget's button. Starts a session without opening the app.
struct StartFocusIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start focus"
    func perform() async throws -> some IntentResult {
        if !PetStore.active { await FocusSession.start(to: Date().addingTimeInterval(Double(PetStore.minutes) * 60), fromMac: false) }
        return .result()
    }
}

struct PetImage: View {
    let pose: String
    var body: some View { Image(pose).interpolation(.none).resizable().scaledToFit() }
}

struct Bubble: View {
    let text: String
    var size: CGFloat = 15
    var body: some View {
        Text(text).font(.system(size: size, weight: .semibold, design: .rounded)).foregroundStyle(.black)
            .multilineTextAlignment(.center).minimumScaleFactor(0.7)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 12).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.black, lineWidth: 2))
    }
}

extension Color {
    static let petCream = Color(red: 0.96, green: 0.89, blue: 0.77)
    static let petInk = Color(red: 0.16, green: 0.12, blue: 0.09)
    static let petBlue = Color(red: 0.35, green: 0.52, blue: 0.72)
}

// MARK: Home Screen widget face

struct PetEntry: TimelineEntry {
    let date: Date
    var end: Date? = nil        // set while a session is running
    var done = false
    var line: String
}

struct PetHomeView: View {
    let entry: PetEntry
    var medium = false
    var pose: String { entry.done ? "pet_cheer" : entry.end != nil ? "pet_talk" : "pet_wave" }

    var body: some View {
        if medium {
            HStack(spacing: 12) {
                PetImage(pose: pose).frame(width: 70)
                VStack(spacing: 8) {
                    Bubble(text: entry.line, size: 15)
                    action
                }.frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: 4) {
                Bubble(text: entry.line, size: 12)
                HStack(alignment: .bottom, spacing: 4) {
                    PetImage(pose: pose).frame(maxHeight: 84)
                    action
                }
            }
        }
    }

    @ViewBuilder var action: some View {
        if let end = entry.end {
            Text(timerInterval: entry.date...end, countsDown: true)
                .font(.system(size: medium ? 34 : 22, weight: .heavy, design: .rounded)).monospacedDigit()
                .foregroundStyle(Color.petInk).multilineTextAlignment(.center).minimumScaleFactor(0.6)
        } else {
            Button(intent: StartFocusIntent()) {
                Text(medium ? "Focus \(PetStore.minutes) min" : "Focus")
                    .font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Capsule().fill(Color.petBlue)).overlay(Capsule().stroke(Color.petInk, lineWidth: 2))
            }.buttonStyle(.plain)
        }
    }
}
