import WidgetKit
import SwiftUI
import ActivityKit
import AppIntents

@main
struct PetWidgetBundle: WidgetBundle {
    var body: some Widget { PetHomeWidget(); FocusLiveActivity() }
}

// MARK: Lock Screen activity

struct FocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusAttributes.self) { ctx in
            let done = ctx.isStale || ctx.attributes.end <= Date()
            HStack(spacing: 14) {
                PetImage(pose: done ? "pet_cheer" : "pet_talk").frame(width: 58, height: 96)
                VStack(alignment: .leading, spacing: 6) {
                    Bubble(text: done ? PetLines.done(name: ctx.attributes.name) : ctx.state.line, size: 14)
                    if !done {
                        Text(timerInterval: Date()...ctx.attributes.end, countsDown: true)
                            .font(.system(size: 34, weight: .heavy, design: .rounded)).monospacedDigit().foregroundStyle(Color.petInk)
                        ProgressView(timerInterval: ctx.attributes.start...ctx.attributes.end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                            .tint(Color.petBlue)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .activityBackgroundTint(Color.petCream)
            .activitySystemActionForegroundColor(Color.petInk)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { PetImage(pose: "pet_talk").frame(width: 44, height: 70) }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: Date()...ctx.attributes.end, countsDown: true).font(.title2.bold()).monospacedDigit()
                        .multilineTextAlignment(.trailing).frame(width: 90)
                }
                DynamicIslandExpandedRegion(.bottom) { Text(ctx.state.line).font(.callout) }
            } compactLeading: {
                PetImage(pose: "pet_stand")
            } compactTrailing: {
                Text(timerInterval: Date()...ctx.attributes.end, countsDown: true).monospacedDigit().frame(width: 48)
            } minimal: {
                PetImage(pose: "pet_stand")
            }
        }
    }
}

// MARK: Home Screen widget

struct PetProvider: TimelineProvider {
    func placeholder(in context: Context) -> PetEntry { PetEntry(date: Date(), line: "Ready for a focus round?") }
    func getSnapshot(in context: Context, completion: @escaping (PetEntry) -> Void) { completion(entries().first!) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<PetEntry>) -> Void) {
        let e = entries()
        completion(Timeline(entries: e, policy: .after(e.last!.date.addingTimeInterval(1800))))
    }

    func entries() -> [PetEntry] {
        let now = Date(), name = PetStore.name
        var out: [PetEntry] = [], turn = Int(now.timeIntervalSince1970 / 300), t = now
        if let end = PetStore.end, end > now {                       // a new line every five minutes until the time is up
            while t < end {
                out.append(PetEntry(date: t, end: end, line: PetLines.cheer(minutesLeft: max(1, Int(end.timeIntervalSince(t) / 60)), name: name, turn: turn)))
                turn += 1; t = t.addingTimeInterval(300)
            }
            out.append(PetEntry(date: end, done: true, line: PetLines.done(name: name)))
            t = end.addingTimeInterval(900)
        }
        for _ in 0..<8 {                                             // then a different line every half hour
            out.append(PetEntry(date: t, line: PetLines.idle(at: t, name: name, turn: turn)))
            turn += 1; t = t.addingTimeInterval(1800)
        }
        return out
    }
}

struct PetHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PetHome", provider: PetProvider()) { entry in
            PetHomeFamily(entry: entry).containerBackground(Color.petCream, for: .widget)
        }
        .configurationDisplayName("DockPet")
        .description("Your pet, his lines and the focus timer.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct PetHomeFamily: View {
    @Environment(\.widgetFamily) var family
    let entry: PetEntry
    var body: some View { PetHomeView(entry: entry, medium: family == .systemMedium) }
}
