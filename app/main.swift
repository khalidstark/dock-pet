// Dock pet: a pixel character who wanders the screen.
// Click, double-click or drag him; right-click for a menu.
// Type stop / continue / disappear / comeback anywhere. Option+L: introduce a friend. Option+W over him: message Claude.
import AppKit
import Carbon.HIToolbox
import AVFoundation
import Speech
import ServiceManagement
import CryptoKit
import Network

// MARK: sprites

struct Sheet {
    let image: CGImage
    let frameW: Int, frameH: Int, frames: Int, cols: Int
    let baseline: CGFloat, bodyH: CGFloat

    func frame(_ i: Int) -> CGImage? {
        let n = max(0, min(frames - 1, i))
        return image.cropping(to: CGRect(x: (n % cols) * frameW, y: (n / cols) * frameH, width: frameW, height: frameH))
    }
}

func loadSheets() -> [String: Sheet] {
    let res = Bundle.main.resourceURL!
    guard let data = try? Data(contentsOf: res.appendingPathComponent("sprites.json")),
          let meta = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [:] }
    var out: [String: Sheet] = [:]
    for (name, m) in meta {
        guard let file = m["file"] as? String,
              let img = NSImage(contentsOf: res.appendingPathComponent(file)),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
        func n(_ k: String) -> Int { (m[k] as? NSNumber)?.intValue ?? 0 }
        out[name] = Sheet(image: cg, frameW: n("frameW"), frameH: n("frameH"), frames: n("frames"), cols: max(1, n("cols")),
                          baseline: CGFloat(n("baseline")), bodyH: CGFloat(n("bodyH")))
    }
    return out
}

enum PlayMode { case loop, pingpong, once }

struct Anim {
    let sheet: String
    let from: Int, to: Int          // `from` > `to` plays backwards
    let mode: PlayMode
    let fps: Double
}

enum A {
    static let idle = Anim(sheet: "idle", from: 0, to: 60, mode: .pingpong, fps: 12)
    static let jerseyIdle = Anim(sheet: "jersey_idle", from: 0, to: 60, mode: .pingpong, fps: 12)
    static let hoodieIdle = Anim(sheet: "hoodie_idle", from: 0, to: 6, mode: .pingpong, fps: 3)
    static let walk = Anim(sheet: "walk", from: 0, to: 6, mode: .loop, fps: 9)
    static let hoodieWalk = Anim(sheet: "hoodie_walk", from: 0, to: 6, mode: .loop, fps: 5)
    static let wave = Anim(sheet: "wave", from: 0, to: 6, mode: .pingpong, fps: 9)
    static let talk = Anim(sheet: "talk", from: 0, to: 6, mode: .loop, fps: 7)
    static let angry = Anim(sheet: "angry", from: 1, to: 5, mode: .pingpong, fps: 7)
    static let thinking = Anim(sheet: "think", from: 0, to: 4, mode: .once, fps: 4)
    static let idea = Anim(sheet: "think", from: 7, to: 7, mode: .once, fps: 1)
    static let celebrate = Anim(sheet: "celebrate", from: 0, to: 6, mode: .once, fps: 9)
    static let run = Anim(sheet: "run", from: 0, to: 7, mode: .loop, fps: 14)
    static let hoodieRun = Anim(sheet: "hoodie_run", from: 0, to: 7, mode: .loop, fps: 7)
    static let fallAsleep = Anim(sheet: "sleep", from: 0, to: 4, mode: .once, fps: 4)
    static let asleep = Anim(sheet: "sleep", from: 4, to: 6, mode: .pingpong, fps: 1.6)
    static let wake = Anim(sheet: "wake", from: 0, to: 6, mode: .once, fps: 6)
    static let phoneOut = Anim(sheet: "phone", from: 0, to: 16, mode: .once, fps: 12)
    static let phone = Anim(sheet: "phone", from: 16, to: 60, mode: .pingpong, fps: 12)
    static let phoneAway = Anim(sheet: "phone", from: 16, to: 0, mode: .once, fps: 16)
    static let laptopOpen = Anim(sheet: "laptop", from: 0, to: 20, mode: .once, fps: 12)
    static let laptop = Anim(sheet: "laptop", from: 20, to: 60, mode: .pingpong, fps: 12)
    static let laptopClose = Anim(sheet: "laptop", from: 20, to: 0, mode: .once, fps: 18)
}

// MARK: words

func pick(_ lines: [String]) -> String { lines.randomElement()! }

enum Lines {
    static var name: String { NSFullUserName().split(separator: " ").first.map(String.init) ?? "boss" }
    static func greeting() -> String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return pick(["Morning, \(name).", "Sabah el kheir, \(name)."])
        case 12..<17: return pick(["Afternoon, \(name).", "Still here, \(name)?"])
        case 17..<23: return pick(["Evening, \(name).", "Long day, \(name)?"])
        default: return pick(["It's late, \(name).", "You should sleep too, \(name)."])
        }
    }
    static let woken = ["I'm up! I'm up!", "Huh?! I wasn't sleeping.", "Five more minutes...", "What year is it?"]
    static let poked = ["You rang?", "Hey, that tickles.", "I'm on it. Whatever it is.", "Yes, chef?", "Need something?",
                        "I saw that tab. No judgement."]
    static let selfTalk = ["Where did I put my keys...", "La la la...", "Nice screen. Roomy.", "I should drink water.",
                           "Was it left or right?", "Okay. Focus. Focus.", "Who keeps moving these windows?",
                           "One day I'll have a second outfit. Oh wait.", "Hmm hm hmm...", "Is it lunch yet?",
                           "Don't mind me. Just passing."]
    static let thoughts = ["What if the Dock is the floor?", "Do pixels dream?", "Tabs. So many tabs.",
                           "Maybe I should learn Swift.", "Is the cursor following me?", "Koshary or shawarma...",
                           "What was that deadline again?", "If I stand still, am I a wallpaper?"]
    static let angry = ["Who closed my tab?!", "I said NO more meetings!", "This bug again?!", "Ugh. Merge conflicts.",
                        "Why is the Wi-Fi like this?!", "Stop poking me!"]
    static let sad = ["Nobody clicks me anymore...", "Sigh.", "It's raining. On me. Only me.", "I miss the sun.",
                      "Leave me. I'm being dramatic.", "Monday again, isn't it."]
    static let sadOver = ["Okay. I'm fine now.", "Cloud's gone. Back to it."]
    static let cheered = ["Thanks. I needed that.", "...okay, a little better."]
    static let phone = ["One more reel. Then work. Promise.", "Just checking one thing.", "This will take a second."]
    static let phoneCaught = ["Okay okay, phone away.", "It was research!", "You saw nothing."]
    static let laptop = ["Deep work mode.", "Shipping it today.", "Let me fix this one bug."]
    static let laptopPoked = ["Not now, I'm in the zone.", "Almost done. Probably.", "Compiling..."]
    static let dropped = ["Oof.", "Back on the Dock.", "Do that again."]
    static let held = ["Whoa!", "Put me down!", "I can see my house from here."]
    static let jacketOn = ["Back to the jacket.", "Classic look."]
    static let goal = ["GOOOAL!", "Yalla yalla yalla!", "Did you see that?!"]
    static let sleepy = ["Wake me if anything happens.", "Just resting my eyes.", "Yawn..."]
    static let back = ["Oh, you're back, \(name).", "Missed you. A little."]
    static let stopped = ["Okay. Not moving.", "Statue mode.", "Frozen. Like my code."]
    static let freed = ["Free again!", "Finally. My legs.", "And we're off."]
    static let returned = ["Miss me?", "I'm back!", "Did anything happen?"]
}

struct Question {
    let text: String
    var yesLabel = "YES", noLabel = "NO"
    let yes: (PetView) -> Void
    let no: (PetView) -> Void
}

// MARK: the pet

enum State { case idle, walking, asleep, phone, laptop, busy, held }
enum Outfit { case jacket, jersey, hoodie }
enum BubbleStyle { case speech, thought }

final class PetView: NSView {
    let sheets = loadSheets()
    let bodyPt: CGFloat = 82                  // standing height on screen
    let groundY: CGFloat = 6                  // feet, from the window's bottom

    var state: State = .idle
    var outfit: Outfit = .jacket
    var anim = A.idle
    var frameF: Double = 0
    var dir = 1
    var onDone: (() -> Void)?
    var facingLeft = false

    var petX: CGFloat = 400, petY: CGFloat = 0     // feet, in screen points (y from the top of the Dock)
    var target = CGPoint.zero
    var hopY: CGFloat = 0
    var hopUntil = Date.distantPast
    var nextThink = Date().addingTimeInterval(3)
    var sleptFromIdle = false

    var frozen = false                        // "stop": stays where he is
    var waiting = false                       // an input panel is open
    var angryUntil = Date.distantPast
    var sadUntil = Date.distantPast
    var poofAt = Date.distantPast
    var vanishing = false
    var actUntil: Date?                       // a looping act (talk, wave, angry, think) ends then
    var ideaAt: Date?
    var running = false
    var timerRect = CGRect.zero
    var timerText: String?                    // focus countdown shown above his head
    var focusing = false
    var returning = false                     // walking back to the Dock after "stop"
    var flying = false                        // off the Dock on purpose (closing a tab, a tantrum): nothing pulls him down
    var speedOverride: CGFloat?
    var onArrive: (() -> Void)?               // runs when a flight reaches its target
    var crazy = false                         // tantrum: red shouting, shaking
    var armedUntil = Date.distantPast         // typed words count only for 10 s after a tap on Option

    var bubbleText: String?
    var bubbleStyle = BubbleStyle.speech
    var bubbleFrom = Date.distantPast         // a thought shows "..." until then
    var bubbleUntil = Date.distantPast
    var question: Question?
    var yesRect = CGRect.zero, noRect = CGRect.zero, bubbleRect = CGRect.zero

    var dragStart: NSPoint?
    var dragging = false
    var touched = false                       // clicked since he last came out by himself
    var last = Date()

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var angry: Bool { Date() < angryUntil }
    var sad: Bool { outfit == .hoodie }
    var home: NSScreen?                       // the display he is standing on
    var screenFrame: CGRect { (home ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900) }
    /// Moves him to the display the mouse is on, so he turns up where you are looking.
    func followYou(near: Bool = false) {
        let m = NSEvent.mouseLocation
        guard let scr = NSScreen.screens.first(where: { $0.frame.contains(m) }) ?? NSScreen.main else { return }
        let vf = scr.visibleFrame
        if home != scr || near || petX < vf.minX + 40 || petX > vf.maxX - 40 {
            let side: CGFloat = m.x < vf.midX ? 1 : -1
            petX = min(vf.maxX - 80, max(vf.minX + 80, m.x + side * 160)); petY = 0
        }
        home = scr
        window?.setFrameOrigin(NSPoint(x: petX - bounds.width / 2, y: vf.minY + petY - groundY))
    }
    var mouseOver: Bool {
        let m = NSEvent.mouseLocation, vf = screenFrame
        return abs(m.x - petX) < bodyPt * 0.4 && m.y > vf.minY + petY - 4 && m.y < vf.minY + petY + bodyPt + 8
    }

    // MARK: animation plumbing

    func play(_ a: Anim, then: (() -> Void)? = nil) { anim = a; frameF = 0; dir = 1; onDone = then }

    var currentFrame: Int {
        let span = abs(anim.to - anim.from), step = min(span, Int(frameF))
        return anim.from <= anim.to ? anim.from + step : anim.from - step
    }

    func advance(_ dt: Double) {
        let span = Double(abs(anim.to - anim.from))
        guard span > 0 else { return }
        switch anim.mode {
        case .loop: frameF = (frameF + dt * anim.fps).truncatingRemainder(dividingBy: span + 1)
        case .pingpong:
            frameF += dt * anim.fps * Double(dir)
            if frameF >= span { frameF = span; dir = -1 }
            if frameF <= 0 { frameF = 0; dir = 1 }
        case .once:
            if frameF < span {
                frameF = min(span, frameF + dt * anim.fps)
                if frameF >= span, let done = onDone { onDone = nil; done() }
            }
        }
    }

    var idleAnim: Anim { outfit == .jersey ? A.jerseyIdle : outfit == .hoodie ? A.hoodieIdle : A.idle }

    func goIdle(think after: TimeInterval = 2) {
        actUntil = nil
        state = .idle
        play(idleAnim)
        nextThink = Date().addingTimeInterval(after + Double.random(in: 0...2))
    }

    /// Plays a looping act for a few seconds, then goes back to idle.
    func act(_ a: Anim, for seconds: TimeInterval) {
        guard outfit == .jacket, state == .idle || state == .walking || state == .busy && actUntil != nil else { return }
        state = .busy; facingLeft = false
        play(a)
        actUntil = Date().addingTimeInterval(seconds)
    }

    /// Thinking it over with a "..." thought bubble until an answer arrives.
    func ponder() {
        wear(.jacket)
        question = nil; bubbleStyle = .thought; bubbleFrom = .distantFuture
        bubbleText = "..."; bubbleUntil = Date().addingTimeInterval(90)
        act(A.thinking, for: 90)
        ideaAt = nil
    }

    func talkAloud(_ line: String) { say(line); act(A.talk, for: 2.8) }
    func waveSay(_ line: String) { say(line); act(A.wave, for: 1.5) }

    // MARK: talking

    func say(_ text: String, for seconds: TimeInterval = 3.2) {
        question = nil; bubbleStyle = .speech; bubbleFrom = Date()
        bubbleText = text; bubbleUntil = Date().addingTimeInterval(seconds)
    }

    func thinkAloud(_ text: String) {
        question = nil; bubbleStyle = .thought; bubbleFrom = Date().addingTimeInterval(1.4)
        bubbleText = text; bubbleUntil = Date().addingTimeInterval(5.2)
        act(A.thinking, for: 5.2)
        ideaAt = bubbleFrom
    }

    func ask(_ q: Question) {
        question = q; bubbleStyle = .speech; bubbleFrom = Date()
        bubbleText = q.text; bubbleUntil = Date().addingTimeInterval(14)
    }

    // MARK: outfits and moods

    /// Swaps the outfit in a puff of smoke (no spin).
    func wear(_ o: Outfit, line: String? = nil) {
        guard o != outfit else { return }
        outfit = o
        poofAt = Date()
        if o != .hoodie { sadUntil = .distantPast }
        if let line { say(line) }
        let midOneShot = state == .busy && actUntil == nil && onDone != nil
        if state == .idle || state == .walking || (state == .busy && !midOneShot) { goIdle() }
    }

    func nextOutfit() {
        switch outfit {
        case .jacket, .jersey: getSad()
        case .hoodie: wear(.jacket, line: pick(Lines.jacketOn))
        }
    }

    func inJacket(_ body: @escaping () -> Void) { wear(.jacket); body() }

    func getAngry() {
        angryUntil = Date().addingTimeInterval(5)
        say(pick(Lines.angry), for: 3)
        act(A.angry, for: 5)
    }

    func getSad() {
        wear(.hoodie, line: pick(Lines.sad))
        sadUntil = Date().addingTimeInterval(Double.random(in: 30...45))
    }

    // MARK: behaviours

    func sleep(fromIdle: Bool = false) {
        guard state != .asleep else { return }
        inJacket { [weak self] in
            guard let self else { return }
            self.sleptFromIdle = fromIdle
            self.state = .busy; self.facingLeft = false
            self.say(pick(Lines.sleepy), for: 2.4)
            self.play(A.fallAsleep) { [weak self] in self?.state = .asleep; self?.play(A.asleep) }
        }
    }

    func wake(_ line: String) {
        guard state == .asleep else { return }
        state = .busy
        say(line)
        facingLeft = false
        play(A.wake) { [weak self] in self?.goIdle() }
    }

    func usePhone() {
        inJacket { [weak self] in
            guard let self else { return }
            self.state = .busy; self.facingLeft = false
            self.play(A.phoneOut) { [weak self] in
                guard let self else { return }
                self.state = .phone; self.play(A.phone); self.say(pick(Lines.phone))
                self.nextThink = Date().addingTimeInterval(Double.random(in: 7...12))
            }
        }
    }

    func work() {
        inJacket { [weak self] in
            guard let self else { return }
            self.state = .busy; self.facingLeft = false
            self.play(A.laptopOpen) { [weak self] in
                guard let self else { return }
                self.state = .laptop; self.play(A.laptop); self.say(pick(Lines.laptop))
                self.nextThink = Date().addingTimeInterval(Double.random(in: 10...18))
            }
        }
    }

    /// Puts the phone or laptop away, then runs `then`.
    func putAway(then: @escaping () -> Void) {
        switch state {
        case .phone: state = .busy; play(A.phoneAway) { then() }
        case .laptop: state = .busy; play(A.laptopClose) { then() }
        default: then()
        }
    }

    func walk(to p: CGPoint, fast: Bool = false) {
        running = fast; onArrive = nil
        target = CGPoint(x: p.x, y: 0)             // he only walks along the Dock
        if abs(p.x - petX) > 2 { facingLeft = p.x < petX }
        state = .walking
        switch outfit {
        case .jacket: play(fast ? A.run : A.walk)
        case .hoodie: play(fast ? A.hoodieRun : A.hoodieWalk)
        case .jersey: play(A.jerseyIdle)          // no running sheet in the kit: he bounces along
        }
    }

    /// Runs straight to any point on the screen (y counts up from the Dock), then calls `then`.
    func fly(to p: CGPoint, speed: CGFloat, then: (() -> Void)? = nil) {
        actUntil = nil; onDone = nil; ideaAt = nil
        flying = true; speedOverride = speed; onArrive = then
        running = true; target = p
        if abs(p.x - petX) > 2 { facingLeft = p.x < petX }
        state = .walking
        let a = outfit == .hoodie ? A.hoodieRun : A.run
        if anim.sheet != a.sheet { play(a) }
    }

    /// Ends a flight: he drops back to the Dock.
    func land() {
        flying = false; speedOverride = nil; onArrive = nil; crazy = false
        if state == .walking { goIdle() }
    }

    func randomSpot(ground: Bool = false) -> CGPoint {
        let vf = screenFrame
        let x = CGFloat.random(in: (vf.minX + 60)...(vf.maxX - 60))
        let top = max(0, vf.height - bodyPt - 150)
        return CGPoint(x: x, y: ground ? 0 : CGFloat.random(in: 0...top))
    }

    func hop(_ line: String) {
        say(line, for: 2.2)
        guard outfit == .jacket, state == .idle || state == .walking else { hopUntil = Date().addingTimeInterval(1.2); return }
        state = .busy; facingLeft = false
        play(A.celebrate) { [weak self] in self?.goIdle() }
    }

    func think() {
        if focusing {                                             // he stands still while you work; only the encouraging lines move him
            nextThink = Date().addingTimeInterval(3)
            return
        }
        let idleSecs = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if idleSecs > 300 { sleep(fromIdle: true); return }       // nobody at the keyboard: he naps
        nextThink = Date().addingTimeInterval(Double.random(in: 2...4))

        if sad {
            if Date() > sadUntil { wear(.jacket, line: pick(Lines.sadOver)); return }
            switch Int.random(in: 0..<100) {
            case 0..<50: walk(to: randomSpot(ground: Bool.random()))
            case 50..<85: say(pick(Lines.sad))
            default: break
            }
            return
        }
        if outfit == .jersey {
            switch Int.random(in: 0..<100) {
            case 0..<45: walk(to: randomSpot(ground: Int.random(in: 0..<3) == 0))
            case 45..<75: hop(pick(Lines.goal))
            default: break
            }
            return
        }
        switch Int.random(in: 0..<100) {
        case 0..<34: walk(to: randomSpot())
        case 34..<46: walk(to: randomSpot(ground: true))
        case 46..<53:                                    // comes to see what the cursor is doing
            let m = NSEvent.mouseLocation, vf = screenFrame
            walk(to: CGPoint(x: min(vf.maxX - 60, max(vf.minX + 60, m.x + 50)),
                             y: min(max(0, vf.height - bodyPt - 150), max(0, m.y - vf.minY - bodyPt / 2))), fast: true)
        case 53..<67: talkAloud(pick(Lines.selfTalk))
        case 67..<77: thinkAloud(pick(Lines.thoughts)); nextThink = Date().addingTimeInterval(5.5)
        case 77..<83: talkAloud(pick(Lines.selfTalk))
        case 83..<88: work()
        case 88..<93: getAngry()
        case 93..<97: getSad()
        default: ask(randomQuestion()); nextThink = Date().addingTimeInterval(14)
        }
    }

    func randomQuestion() -> Question {
        var qs: [Question] = []
        switch outfit {
        case .jacket:
            qs.append(Question(text: "Should I get some work done?",
                               yes: { $0.putAway { [weak p = $0] in p?.work() } },
                               no: { $0.say("Good. I didn't want to.") }))
            qs.append(Question(text: "Nap time?",
                               yes: { $0.putAway { [weak p = $0] in p?.sleep() } },
                               no: { $0.say("Fine. Coffee then.") }))
        case .jersey:
            qs.append(Question(text: "Did we win?", yes: { $0.hop(pick(Lines.goal)) }, no: { $0.getSad() }))
            qs.append(Question(text: "Match over?", yes: { $0.wear(.jacket, line: pick(Lines.jacketOn)) }, no: { $0.hop("Extra time!") }))
        case .hoodie:
            qs.append(Question(text: "Do you still like me?",
                               yes: { $0.wear(.jacket, line: pick(Lines.cheered)) },
                               no: { $0.say("I knew it.") }))
        }
        return qs.randomElement()!
    }

    // MARK: commands (typed words, shortcuts, menu)

    /// "stop": he goes back down to the Dock and stays there.
    func stop() {
        frozen = true
        putAway { [weak self] in
            guard let self else { return }
            self.say(pick(Lines.stopped))
            guard self.state != .asleep, self.petY > 2 else { if self.state != .asleep { self.goIdle() }; return }
            let vf = self.screenFrame
            let side: CGFloat = self.petX < vf.midX ? 1 : -1                 // a diagonal run down, toward the middle
            self.returning = true
            self.walk(to: CGPoint(x: min(vf.maxX - 60, max(vf.minX + 60, self.petX + side * self.petY * 0.7)), y: 0), fast: true)
        }
    }
    func resume() { frozen = false; returning = false; say(pick(Lines.freed)); nextThink = Date().addingTimeInterval(1) }

    func disappear() {
        guard window?.isVisible == true, !vanishing else { return }
        bubbleText = nil; question = nil; poofAt = Date(); vanishing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.window?.orderOut(nil); self?.vanishing = false
        }
    }

    /// Comes out of the widget keeping what he was about to say or ask.
    func emerge() {
        guard window?.isVisible == false else { return }
        followYou()
        window?.orderFrontRegardless()
        poofAt = Date()
        bubbleUntil = max(bubbleUntil, Date().addingTimeInterval(question == nil ? 6 : 14))
        if state != .asleep, state != .busy { goIdle(think: 8) }
    }

    func comeBack() {
        guard window?.isVisible == false else { return }
        followYou()
        window?.orderFrontRegardless()
        poofAt = Date()
        say(pick(Lines.returned))
        if state != .asleep { goIdle() }
    }

    // MARK: tick

    func tick() {
        let now = Date()
        let dt = min(0.1, now.timeIntervalSince(last)); last = now
        guard window?.isVisible == true else { return }
        advance(dt)
        let vf = screenFrame

        switch state {
        case .walking:
            if !flying, (frozen && !returning) || waiting { goIdle() } else {
                let speed: CGFloat = speedOverride ?? (running ? 170 : sad ? 34 : 62)
                let dx = target.x - petX, dy = target.y - petY, dist = hypot(dx, dy), step = speed * CGFloat(dt)
                if dist <= step {
                    petX = target.x; petY = target.y; returning = false
                    if let arrived = onArrive { onArrive = nil; arrived() } else { goIdle() }
                }
                else { petX += dx / dist * step; petY += dy / dist * step }
            }
        case .idle, .phone, .laptop:
            if now > nextThink, question == nil, !frozen, !waiting, !flying {
                if state == .idle { think() } else { putAway { [weak self] in self?.goIdle() } }
            }
        case .asleep:
            if sleptFromIdle,
               CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 2 {
                sleptFromIdle = false
                wake(pick(Lines.back))
            }
        case .busy:
            if let i = ideaAt, now > i { ideaAt = nil; if anim.sheet == "think" { play(A.idea) } }
            if let u = actUntil, now > u { actUntil = nil; ideaAt = nil; goIdle() }
            // Safety net: a finished one-shot with nothing queued must not leave him frozen.
            else if actUntil == nil, onDone == nil, anim.mode == .once, frameF >= Double(abs(anim.to - anim.from)), anim.sheet != "think" { goIdle() }
        default: break
        }

        let bouncing = now < hopUntil || (state == .walking && outfit == .jersey)
        hopY = bouncing ? abs(sin(CGFloat(now.timeIntervalSinceReferenceDate) * 9)) * 16 : 0
        petX = min(vf.maxX - 40, max(vf.minX + 40, petX))
        if state != .held, !flying, petY > 0 { petY = max(0, petY - CGFloat(1100 * dt)) }   // dropped from a drag: falls back to the Dock
        petY = min(max(0, flying ? vf.height - bodyPt * 0.45 : vf.height - bodyPt - 60), max(0, petY))
        if state != .held {
            let shake: CGFloat = crazy ? CGFloat.random(in: -3...3) : 0
            window?.setFrameOrigin(NSPoint(x: petX - bounds.width / 2 + shake, y: vf.minY + petY - groundY + hopY))
        }
        if bubbleText != nil, now > bubbleUntil { bubbleText = nil; question = nil }
        needsDisplay = true
    }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let sheet = sheets[anim.sheet],
              let img = sheet.frame(currentFrame) else { return }
        let now = Date()
        let s = bodyPt / sheet.bodyH
        let w = CGFloat(sheet.frameW) * s, h = CGFloat(sheet.frameH) * s
        let cx = bounds.midX
        let rect = CGRect(x: cx - w / 2, y: groundY - (CGFloat(sheet.frameH) - sheet.baseline) * s, width: w, height: h)
        let poof = now.timeIntervalSince(poofAt)

        ctx.interpolationQuality = .high
        if !(vanishing && poof > 0.12) {
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            if facingLeft { ctx.translateBy(x: cx * 2, y: 0); ctx.scaleBy(x: -1, y: 1) }
            ctx.draw(img, in: rect)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }

        let headY = groundY + bodyPt
        if let tt = timerText, !vanishing {
            let font = NSFont(name: "Menlo-Bold", size: 11) ?? .boldSystemFont(ofSize: 11)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
            let sz = (tt as NSString).size(withAttributes: attrs)
            let sitting = state == .laptop || state == .asleep
            let r = CGRect(x: cx - sz.width / 2 - 6, y: groundY + bodyPt * (sitting ? 0.8 : 1.0) + 5, width: sz.width + 12, height: sz.height + 4)
            timerRect = r
            NSColor.black.setFill(); NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            NSColor(red: 0.96, green: 0.82, blue: 0.36, alpha: 1).setStroke()
            let b = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3); b.lineWidth = 1.5; b.stroke()
            (tt as NSString).draw(at: CGPoint(x: r.minX + 6, y: r.minY + 2), withAttributes: attrs)
        }
        let t = now.timeIntervalSinceReferenceDate
        if sad, !vanishing { drawRainCloud(ctx, cx: cx, y: headY + 8, t: t) }
        if crazy, !vanishing { drawAngerMark(ctx, at: CGPoint(x: cx + (facingLeft ? -22 : 22), y: headY - 8), t: t) }
        if state == .asleep, bubbleText == nil { drawZs(cx: cx, t: t) }
        if poof < 0.5 { drawPoof(ctx, cx: cx, cy: groundY + bodyPt * 0.5, p: CGFloat(poof / 0.5)) }
        drawBubble(cx: cx, now: now)
    }

    func drawZs(cx: CGFloat, t: TimeInterval) {
        for i in 0..<3 {
            let p = (t * 0.5 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1)
            let font = NSFont(name: "Menlo-Bold", size: 9 + CGFloat(p) * 7) ?? .boldSystemFont(ofSize: 11)
            let attrs: [NSAttributedString.Key: Any] = [.font: font,
                .foregroundColor: NSColor.white.withAlphaComponent(CGFloat(1 - p)),
                .strokeColor: NSColor.black.withAlphaComponent(CGFloat(1 - p)), .strokeWidth: -3]
            ("z" as NSString).draw(at: CGPoint(x: cx + 10 + CGFloat(p) * 22, y: groundY + bodyPt * 0.5 + CGFloat(p) * 36), withAttributes: attrs)
        }
    }

    func drawAngerMark(_ ctx: CGContext, at p: CGPoint, t: TimeInterval) {
        let u: CGFloat = 2.6 * (1 + 0.18 * sin(CGFloat(t) * 12))         // pulsing cross-shaped vein
        ctx.setFillColor(NSColor(red: 0.9, green: 0.08, blue: 0.08, alpha: 1).cgColor)
        for (dx, dy) in [(-2, 1), (-2, 2), (-1, 2), (1, 2), (2, 2), (2, 1), (-2, -1), (-2, -2), (-1, -2), (1, -2), (2, -2), (2, -1)] as [(CGFloat, CGFloat)] {
            ctx.fill(CGRect(x: p.x + dx * u, y: p.y + dy * u, width: u, height: u))
        }
    }

    func drawRainCloud(_ ctx: CGContext, cx: CGFloat, y: CGFloat, t: TimeInterval) {
        let u: CGFloat = 3
        func blocks(_ rs: [CGRect]) { for r in rs { ctx.fill(CGRect(x: cx + r.minX * u, y: y + r.minY * u, width: r.width * u, height: r.height * u)) } }
        ctx.setFillColor(NSColor(white: 0.08, alpha: 1).cgColor)          // outline
        blocks([CGRect(x: -7, y: -1, width: 14, height: 5), CGRect(x: -5, y: 3, width: 6, height: 3), CGRect(x: 0, y: 3, width: 5, height: 4)])
        ctx.setFillColor(NSColor(white: 0.62, alpha: 1).cgColor)
        blocks([CGRect(x: -6, y: 0, width: 12, height: 3), CGRect(x: -4, y: 3, width: 4, height: 2), CGRect(x: 1, y: 3, width: 3, height: 3)])
        ctx.setFillColor(NSColor(red: 0.35, green: 0.62, blue: 0.95, alpha: 1).cgColor)
        for i in 0..<4 {                                                   // drops
            let p = CGFloat((t * 1.6 + Double(i) * 0.27).truncatingRemainder(dividingBy: 1))
            ctx.fill(CGRect(x: cx + (CGFloat(i) * 3.4 - 5.5) * u, y: y - 2 * u - p * 20, width: 2, height: 5))
        }
    }

    func drawPoof(_ ctx: CGContext, cx: CGFloat, cy: CGFloat, p: CGFloat) {
        if p < 0.45 {
            let r = bodyPt * 0.36
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r * 1.3, width: r * 2, height: r * 2.6))
        }
        let n = 7
        for i in 0..<n {
            let a = CGFloat(i) / CGFloat(n) * 2 * .pi
            let d = bodyPt * (0.12 + 0.42 * p), r = bodyPt * (0.3 - 0.2 * p)
            let c = CGRect(x: cx + cos(a) * d - r, y: cy + sin(a) * d * 1.1 - r, width: r * 2, height: r * 2)
            ctx.setFillColor(NSColor.white.withAlphaComponent(1 - p * 0.7).cgColor); ctx.fillEllipse(in: c)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(1 - p).cgColor); ctx.setLineWidth(2); ctx.strokeEllipse(in: c)
        }
    }

    func drawBubble(cx: CGFloat, now: Date) {
        guard var text = bubbleText else { bubbleRect = .zero; return }
        if bubbleStyle == .thought, now < bubbleFrom {
            text = String(repeating: ".", count: 1 + Int(now.timeIntervalSinceReferenceDate * 3) % 3)
        }
        let font = crazy ? NSFont(name: "Menlo-Bold", size: 15) ?? .boldSystemFont(ofSize: 15)              // shouting
                         : NSFont(name: "Menlo", size: 11.5) ?? .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font,
            .foregroundColor: crazy ? NSColor(red: 0.85, green: 0.05, blue: 0.05, alpha: 1) : NSColor.black]
        let maxW: CGFloat = 230
        let ts = (text as NSString).boundingRect(with: CGSize(width: maxW, height: 200), options: [.usesLineFragmentOrigin], attributes: attrs).size
        let padX: CGFloat = 11, padY: CGFloat = 8
        let btnH: CGFloat = question == nil ? 0 : 28
        let bw = max(ts.width + padX * 2, question == nil ? 34 : 170), bh = ts.height + padY * 2 + btnH
        let sitting = state == .asleep || state == .laptop
        let by = groundY + bodyPt * (state == .asleep ? 0.62 : sitting ? 0.86 : 1.12) + (sad ? 30 : 14) + (timerText != nil ? 20 : 0)
        var bx = cx - 16
        if let win = window {                                             // keep the bubble on the screen
            let vf = screenFrame
            bx = min(vf.maxX - 8 - bw - win.frame.minX, max(vf.minX + 8 - win.frame.minX, bx))
        }
        bx = min(bounds.maxX - bw - 8, max(8, bx))
        bubbleRect = CGRect(x: bx, y: by, width: bw, height: bh)

        if bubbleStyle == .thought {
            let path = NSBezierPath(roundedRect: bubbleRect, xRadius: 13, yRadius: 13)
            NSColor.white.setFill(); path.fill()
            NSColor.black.setStroke(); path.lineWidth = 2; path.stroke()
            for (i, r) in [4.5, 3.0].enumerated() {
                let c = NSBezierPath(ovalIn: CGRect(x: cx + 2 - CGFloat(i) * 6, y: by - 12 - CGFloat(i) * 8, width: r * 2, height: r * 2))
                NSColor.white.setFill(); c.fill(); c.lineWidth = 2; c.stroke()
            }
        } else {
            NSColor.black.setFill()
            bubbleRect.offsetBy(dx: 3, dy: -3).fill()                     // hard shadow
            NSColor.white.setFill(); bubbleRect.fill()
            NSColor.black.setStroke()
            let border = NSBezierPath(rect: bubbleRect.insetBy(dx: 1, dy: 1)); border.lineWidth = 2; border.stroke()
            let tx = min(bubbleRect.maxX - 26, max(bubbleRect.minX + 6, cx - 4))
            let tail = NSBezierPath()
            tail.move(to: CGPoint(x: tx, y: by + 1)); tail.line(to: CGPoint(x: tx + 5, y: by - 10)); tail.line(to: CGPoint(x: tx + 17, y: by + 1)); tail.close()
            NSColor.white.setFill(); tail.fill()
            let edge = NSBezierPath(); edge.lineWidth = 2
            edge.move(to: CGPoint(x: tx, y: by + 1)); edge.line(to: CGPoint(x: tx + 5, y: by - 10)); edge.line(to: CGPoint(x: tx + 17, y: by + 1)); edge.stroke()
        }
        (text as NSString).draw(with: CGRect(x: bx + padX, y: by + padY + btnH, width: maxW, height: ts.height),
                                options: [.usesLineFragmentOrigin], attributes: attrs)

        if let q = question {
            let w = (bw - padX * 2 - 8) / 2
            yesRect = CGRect(x: bx + padX, y: by + 7, width: w, height: 21)
            noRect = CGRect(x: bx + padX + w + 8, y: by + 7, width: w, height: 21)
            for (r, label, colour) in [(yesRect, q.yesLabel, NSColor(red: 0.96, green: 0.82, blue: 0.36, alpha: 1)),
                                       (noRect, q.noLabel, NSColor(red: 0.95, green: 0.55, blue: 0.6, alpha: 1))] {
                colour.setFill(); r.fill()
                let p = NSBezierPath(rect: r.insetBy(dx: 1, dy: 1)); p.lineWidth = 2; p.stroke()
                let la: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Menlo-Bold", size: 10.5) ?? .boldSystemFont(ofSize: 10.5), .foregroundColor: NSColor.black]
                let ls = (label as NSString).size(withAttributes: la)
                (label as NSString).draw(at: CGPoint(x: r.midX - ls.width / 2, y: r.midY - ls.height / 2), withAttributes: la)
            }
        } else { yesRect = .zero; noRect = .zero }
    }

    // MARK: mouse

    override func mouseDown(with event: NSEvent) {
        touched = true
        (NSApp.delegate as? AppDelegate)?.attended()
        let p = convert(event.locationInWindow, from: nil)
        if timerText != nil, timerRect.insetBy(dx: -4, dy: -4).contains(p) {       // a click on the timer ends the session
            (NSApp.delegate as? AppDelegate)?.stopFocus(finished: false)
            return
        }
        if flying { return }                             // busy with a tab or a tantrum: not pickable
        if let q = question {
            if yesRect.contains(p) { question = nil; bubbleText = nil; q.yes(self); return }
            if noRect.contains(p) { question = nil; bubbleText = nil; q.no(self); return }
            if bubbleRect.contains(p) { return }
        }
        dragStart = NSEvent.mouseLocation
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let m = NSEvent.mouseLocation, vf = screenFrame
        if !dragging, hypot(m.x - start.x, m.y - start.y) > 5 {
            guard state != .busy, state != .asleep else { return }
            dragging = true
            state = .held
            play(idleAnim)
            say(pick(Lines.held), for: 1.6)
        }
        if dragging {
            petX = m.x
            petY = max(0, m.y - vf.minY - bodyPt * 0.6)
            window?.setFrameOrigin(NSPoint(x: petX - bounds.width / 2, y: vf.minY + petY - groundY))
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil; dragging = false }
        if dragging {
            if let card = (NSApp.delegate as? AppDelegate)?.widget.cardOnScreen, card.insetBy(dx: -10, dy: -10).contains(NSEvent.mouseLocation) {
                goIdle(think: 3); petY = 0; disappear()                      // dropped on the widget: he goes home
                return
            }
            say(pick(Lines.dropped), for: 1.8); goIdle(think: 3); return
        }
        guard dragStart != nil else { return }
        if event.clickCount >= 2 {                       // double-click: next outfit
            if state == .asleep { return }
            putAway { [weak self] in self?.nextOutfit() }
            return
        }
        switch state {
        case .asleep: wake(pick(Lines.woken))
        case .phone: say(pick(Lines.phoneCaught)); putAway { [weak self] in self?.goIdle(think: 3) }
        case .laptop: say(pick(Lines.laptopPoked))
        case .idle, .walking:
            if state == .walking { goIdle() }
            if angry { say("Stop poking me!") }
            else if sad { if Bool.random() { wear(.jacket, line: pick(Lines.cheered)) } else { say(pick(Lines.sad)) } }
            else if outfit == .jersey { hop(pick(Lines.goal)) }
            else if Int.random(in: 0..<4) == 0 { ask(randomQuestion()) }
            else { waveSay(pick(Lines.poked + [Lines.greeting()])) }
            nextThink = Date().addingTimeInterval(question == nil ? 4 : 14)
        default: break
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        NSMenu.popUpContextMenu((NSApp.delegate as! AppDelegate).buildMenu(), with: event, for: self)
    }
}

// MARK: text panel

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// The app has no Edit menu, so Command+V and friends are handed to the text box here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command || flags == [.command, .shift] {
            let table: [String: Selector] = ["v": #selector(NSText.paste(_:)), "c": #selector(NSText.copy(_:)), "x": #selector(NSText.cut(_:)),
                                             "a": #selector(NSText.selectAll(_:)), "z": Selector((flags.contains(.shift) ? "redo:" : "undo:"))]
            if let key = event.charactersIgnoringModifiers?.lowercased(), let sel = table[key], NSApp.sendAction(sel, to: nil, from: self) { return true }
            // the same keys on an Arabic layout, by their position on the keyboard
            let byCode: [UInt16: Selector] = [9: #selector(NSText.paste(_:)), 8: #selector(NSText.copy(_:)), 7: #selector(NSText.cut(_:)), 0: #selector(NSText.selectAll(_:))]
            if let sel = byCode[event.keyCode], NSApp.sendAction(sel, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class InputPanel: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    let panel: KeyPanel
    let field = NSTextField()
    var onDone: ((String?) -> Void)?
    var finished = false

    init(title: String, width: CGFloat, at origin: NSPoint) {
        panel = KeyPanel(contentRect: NSRect(x: origin.x, y: origin.y, width: width, height: 70),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        let box = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 70))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.white.cgColor
        box.layer?.borderColor = NSColor.black.cgColor
        box.layer?.borderWidth = 2
        let label = NSTextField(labelWithString: title)
        label.font = NSFont(name: "Menlo-Bold", size: 11) ?? .boldSystemFont(ofSize: 11)
        label.textColor = .black
        label.frame = NSRect(x: 12, y: 44, width: width - 24, height: 16)
        field.frame = NSRect(x: 12, y: 12, width: width - 24, height: 24)
        field.font = NSFont(name: "Menlo", size: 13) ?? .monospacedSystemFont(ofSize: 13, weight: .regular)
        field.textColor = .black
        field.backgroundColor = NSColor(white: 0.94, alpha: 1)
        field.isBordered = false
        field.focusRingType = .none
        field.delegate = self
        field.placeholderString = "type, then Enter (Esc cancels)"
        box.addSubview(label); box.addSubview(field)
        panel.contentView = box
    }

    func show(_ done: @escaping (String?) -> Void) {
        onDone = done
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    func finish(_ text: String?) {
        guard !finished else { return }
        finished = true
        panel.orderOut(nil)
        let clean = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        onDone?(clean?.isEmpty == false ? clean : nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) { finish(field.stringValue); return true }
        if sel == #selector(NSResponder.cancelOperation(_:)) { finish(nil); return true }
        return false
    }

    func windowDidResignKey(_ notification: Notification) { finish(nil) }
}

// MARK: hot keys

func hotKeyHandler(_ next: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    var hk = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                      MemoryLayout<EventHotKeyID>.size, nil, &hk)
    let id = Int(hk.id)
    DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.hotKey(id) }
    return noErr
}

final class Recorder {
    let engine = AVAudioEngine()
    let recognizer = SFSpeechRecognizer()
    var request: SFSpeechAudioBufferRecognitionRequest?
    var task: SFSpeechRecognitionTask?
    var text = ""
    var running = false
    /// The sound of what you said, kept for a moment so his brain can hear it properly (Arabic included).
    let heardURL = FileManager.default.temporaryDirectory.appendingPathComponent("dockpet-heard.caf")
    private var file: AVAudioFile?

    func start(onText: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else { onError("Allow Speech Recognition for DockPet in Privacy settings."); return }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async {
                        guard ok else { onError("Allow the microphone for DockPet in Privacy settings."); return }
                        self.begin(onText, onError)
                    }
                }
            }
        }
    }

    private func begin(_ onText: @escaping (String) -> Void, _ onError: @escaping (String) -> Void) {
        guard let rec = recognizer, rec.isAvailable else { onError("Speech recognition isn't available right now."); return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req; text = ""
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let fmt = input.outputFormat(forBus: 0)
        try? FileManager.default.removeItem(at: heardURL)
        file = try? AVAudioFile(forWriting: heardURL, settings: fmt.settings)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in req.append(buf); try? self?.file?.write(from: buf) }
        engine.prepare()
        do { try engine.start() } catch { onError("I couldn't start the microphone."); return }
        running = true
        task = rec.recognitionTask(with: req) { [weak self] result, _ in
            guard let r = result else { return }
            DispatchQueue.main.async { self?.text = r.bestTranscription.formattedString; if self?.running == true { onText(self?.text ?? "") } }
        }
    }

    func stop(_ done: @escaping (String) -> Void) {
        guard running else { done(""); return }
        running = false
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
        file = nil                                                              // closes the recording
        request?.endAudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {                 // the last words arrive a moment later
            self.task?.cancel(); self.task = nil; self.request = nil
            done(self.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

// MARK: his voice (the Mac's own Arabic and English voices)

final class Voice {
    let synth = AVSpeechSynthesizer()
    var speaking: Bool { synth.isSpeaking }

    static func isArabic(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        return letters.filter { (0x0600...0x06FF).contains($0.value) }.count * 2 > letters.count
    }

    /// Speaks a line. A line said while he is still talking waits its turn; a third one is dropped so he never falls behind.
    func say(_ text: String, rate: Float = 1, pitch: Float = 1.1) {
        if waiting >= 2 { return }
        let u = AVSpeechUtterance(string: text)
        if Voice.isArabic(text) {
            u.voice = AVSpeechSynthesisVoice(language: "ar-001") ?? AVSpeechSynthesisVoice(language: "ar-SA")
        } else {
            let en = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" }
            u.voice = en.first { $0.name.hasPrefix("Reed") } ?? en.first { $0.name.hasPrefix("Eddy") } ?? AVSpeechSynthesisVoice(language: "en-US")
        }
        u.rate = AVSpeechUtteranceDefaultSpeechRate * rate
        u.pitchMultiplier = pitch
        waiting += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1.5, Double(text.count) / 14)) { [weak self] in self?.waiting -= 1 }
        synth.speak(u)
    }
    private var waiting = 0

    func hush() { synth.stopSpeaking(at: .immediate) }
}

// MARK: his brain (Meta's Muse models)

struct BrainReply { let say: String, mood: String, act: String, remember: String, asks: Bool }

final class Muse {
    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DockPet")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static let moods = ["happy", "playful", "bored", "needy", "grumpy", "sleepy", "hyper"]
    static let acts = ["none", "wave", "jump", "angry", "sad", "think", "run", "come", "sleep", "work", "phone"]

    /// The key stays outside the project: in the environment, or in muse.key next to his other saved things.
    fileprivate let key: String?
    fileprivate let session: URLSession
    var ready: Bool { key != nil }

    init() {
        let file = try? String(contentsOf: Muse.dir.appendingPathComponent("muse.key"), encoding: .utf8)
        let k = (ProcessInfo.processInfo.environment["MODEL_API_KEY"] ?? file ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        key = k.isEmpty ? nil : k
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 25; c.timeoutIntervalForResource = 30
        session = URLSession(configuration: c)
    }

    /// One short answer from the fast model, as his line, his mood and what his body does.
    func chat(system: String, messages: [[String: String]], done: @escaping (BrainReply?, String?) -> Void) {
        guard let key else { done(nil, "no key"); return }
        let schema: [String: Any] = [
            "type": "object", "additionalProperties": false, "required": ["say", "mood", "act", "asks", "remember"],
            "properties": ["say": ["type": "string"], "mood": ["type": "string", "enum": Muse.moods], "act": ["type": "string", "enum": Muse.acts],
                           "asks": ["type": "boolean"], "remember": ["type": "string"]]]
        let body: [String: Any] = [
            "model": "muse-ember-1.0", "reasoning_effort": "minimal", "max_completion_tokens": 2000,
            "response_format": ["type": "json_schema", "json_schema": ["name": "pet", "schema": schema, "strict": true]],
            "messages": [["role": "system", "content": system]] + messages]
        var req = URLRequest(url: URL(string: "https://api.meta.ai/v1/chat/completions")!)
        req.httpMethod = "POST"
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        session.dataTask(with: req) { data, resp, err in
            var out: BrainReply?, problem: String?
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if let err { problem = (err as NSError).code == NSURLErrorTimedOut ? "timed out" : "network" }
            else if let data, let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let msg = (top["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any], let content = msg["content"] as? String,
                    let j = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any],
                    let say = (j["say"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !say.isEmpty {
                out = BrainReply(say: say, mood: j["mood"] as? String ?? "", act: j["act"] as? String ?? "none",
                                 remember: j["remember"] as? String ?? "", asks: j["asks"] as? Bool ?? false)
            } else { problem = "status \(status)" }
            DispatchQueue.main.async { done(out, problem) }
        }.resume()
    }
}

extension Muse {
    /// Turns the recording into words with Muse Voice Transcribe, which follows Arabic and English in one sentence.
    /// Whatever goes wrong, he falls back on what the Mac heard.
    func transcribe(_ recording: URL, fallback: String, done: @escaping (String) -> Void) {
        guard let key, FileManager.default.fileExists(atPath: recording.path) else { done(fallback); return }
        let wav = recording.deletingPathExtension().appendingPathExtension("wav")
        DispatchQueue.global(qos: .userInitiated).async {
            let conv = Process()
            conv.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
            conv.arguments = ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", recording.path, wav.path]
            try? conv.run(); conv.waitUntilExit()
            defer { try? FileManager.default.removeItem(at: wav); try? FileManager.default.removeItem(at: recording) }
            guard conv.terminationStatus == 0, let audio = try? Data(contentsOf: wav), audio.count > 16_000, audio.count < 30_000_000 else {
                DispatchQueue.main.async { done(fallback) }; return
            }
            let boundary = "dockpet-" + UUID().uuidString
            var body = Data()
            func add(_ s: String) { body.append(Data(s.utf8)) }
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"request\"\r\nContent-Type: application/json\r\n\r\n")
            add("{\"model\":\"muse-voice-transcribe-1.0\",\"audioEncoding\":\"WAV\",\"mode\":\"PUSH_TO_TALK\",\"languageBias\":[\"Arabic\",\"English\"]}\r\n")
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"heard.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
            body.append(audio); add("\r\n--\(boundary)--\r\n")
            var req = URLRequest(url: URL(string: "https://api.meta.ai/v1/asr/transcribe")!)
            req.httpMethod = "POST"; req.timeoutInterval = 15
            req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
            self.session.dataTask(with: req) { data, _, _ in
                let heard = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }.flatMap { $0["transcript"] as? String }?
                    .replacingOccurrences(of: "\u{3002}", with: "").trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                DispatchQueue.main.async { done(heard.isEmpty ? fallback : heard) }
            }.resume()
        }
    }
}

/// What he keeps between launches: the last stretch of conversation, facts about you, and today's plan.
final class BrainMemory {
    let file = Muse.dir.appendingPathComponent("brain.json")
    var history: [[String: String]] = []
    var facts: [String] = []
    var plan = "", planDay = ""

    init() {
        guard let d = try? Data(contentsOf: file), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        history = j["history"] as? [[String: String]] ?? []
        facts = j["facts"] as? [String] ?? []
        plan = j["plan"] as? String ?? ""; planDay = j["planDay"] as? String ?? ""
    }

    func save() {
        let j: [String: Any] = ["history": history, "facts": facts, "plan": plan, "planDay": planDay]
        guard let d = try? JSONSerialization.data(withJSONObject: j) else { return }
        try? d.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func add(_ role: String, _ content: String) {
        history.append(["role": role, "content": content])
        if history.count > 24 { history.removeFirst(history.count - 24) }
        while history.first?["role"] == "assistant" { history.removeFirst() }
        save()
    }

    func learn(_ fact: String) {
        let f = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard f.count > 3, f.count < 200, !facts.contains(where: { $0.caseInsensitiveCompare(f) == .orderedSame }) else { return }
        facts.append(f)
        if facts.count > 40 { facts.removeFirst(facts.count - 40) }
        save()
    }

    func wipe() { history = []; facts = []; plan = ""; planDay = ""; save() }
}

// MARK: his day book (today's tasks, money spent, habits: what the card shows)

struct DayTask { var id: String, title: String, time: Int?, done = false, moved = 0, asked = Date.distantPast }
struct Spend { var amount: Double, what: String, day: String }
struct Habit { var name: String, days: [String] }

final class DayBook {
    let file: URL = {
        let env = ProcessInfo.processInfo.environment
        if let f = env["DOCKPET_DAY_FILE"] { return URL(fileURLWithPath: f) }
        if env["DOCKPET_SNAPSHOT"] != nil { return FileManager.default.temporaryDirectory.appendingPathComponent("dockpet-test-day.json") }   // tests never touch your real day
        return Muse.dir.appendingPathComponent("day.json")
    }()
    var day = ""
    var tasks: [DayTask] = []
    var spends: [Spend] = []
    var habits: [Habit] = []

    static func key(_ d: Date = Date()) -> String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d) }
    static func clock(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }
    static func minutes(_ s: String) -> Int? {
        let p = s.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (0..<24).contains(p[0]), (0..<60).contains(p[1]) else { return nil }
        return p[0] * 60 + p[1]
    }
    static var nowMinutes: Int { let c = Calendar.current.dateComponents([.hour, .minute], from: Date()); return (c.hour ?? 0) * 60 + (c.minute ?? 0) }
    static func money(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }
    var currency: String { UserDefaults.standard.string(forKey: "currency") ?? "EGP" }

    init() {
        if let d = try? Data(contentsOf: file), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            day = j["day"] as? String ?? ""
            tasks = (j["tasks"] as? [[String: Any]] ?? []).compactMap {
                guard let id = $0["id"] as? String, let title = $0["title"] as? String else { return nil }
                return DayTask(id: id, title: title, time: $0["time"] as? Int, done: $0["done"] as? Bool ?? false, moved: $0["moved"] as? Int ?? 0)
            }
            spends = (j["spends"] as? [[String: Any]] ?? []).compactMap {
                guard let a = $0["amount"] as? Double, let d = $0["day"] as? String else { return nil }
                return Spend(amount: a, what: $0["what"] as? String ?? "", day: d)
            }
            habits = (j["habits"] as? [[String: Any]] ?? []).compactMap {
                guard let n = $0["name"] as? String else { return nil }
                return Habit(name: n, days: $0["days"] as? [String] ?? [])
            }
        }
        roll()
    }

    /// A new day: yesterday's tasks go, old spending and habit marks are trimmed.
    func roll() {
        let today = DayBook.key()
        guard day != today else { return }
        day = today; tasks = []
        let cut = DayBook.key(Date().addingTimeInterval(-40 * 86400))
        spends.removeAll { $0.day < cut }
        for i in habits.indices { habits[i].days.removeAll { $0 < cut } }
        save()
    }

    func save() {
        let j: [String: Any] = [
            "day": day,
            "tasks": tasks.map { t -> [String: Any] in
                var d: [String: Any] = ["id": t.id, "title": t.title, "done": t.done, "moved": t.moved]
                if let m = t.time { d["time"] = m }
                return d },
            "spends": spends.map { ["amount": $0.amount, "what": $0.what, "day": $0.day] as [String: Any] },
            "habits": habits.map { ["name": $0.name, "days": $0.days] as [String: Any] }]
        guard let d = try? JSONSerialization.data(withJSONObject: j) else { return }
        try? d.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// In the order of the day: timed ones by the clock, then the ones with no time.
    var ordered: [DayTask] {
        tasks.enumerated().sorted { a, b in
            let ta = a.element.time ?? Int.max, tb = b.element.time ?? Int.max
            return ta != tb ? ta < tb : a.offset < b.offset
        }.map { $0.element }
    }
    func index(_ id: String) -> Int? { tasks.firstIndex { $0.id == id } }
    func spent(on d: String) -> Double { spends.filter { $0.day == d }.reduce(0) { $0 + $1.amount } }
    func did(_ h: Habit, _ d: String = DayBook.key()) -> Bool { h.days.contains(d) }
    func streak(_ h: Habit) -> Int {
        var n = 0, d = Date()
        if !did(h) { d = d.addingTimeInterval(-86400) }
        while did(h, DayBook.key(d)) { n += 1; d = d.addingTimeInterval(-86400) }
        return n
    }
    /// What his brain is told about the day.
    var summary: String {
        var s = ""
        if !tasks.isEmpty {
            s += "\nToday's tasks on your card: " + ordered.map { ($0.time.map { DayBook.clock($0) + " " } ?? "") + $0.title + ($0.done ? " (done)" : "") }.joined(separator: "; ")
        }
        let t = spent(on: day)
        if t > 0 { s += "\nHe spent \(currency) \(DayBook.money(t)) today." }
        if !habits.isEmpty { s += "\nHis habits: " + habits.map { $0.name + (did($0) ? " (done today)" : " (not yet today)") }.joined(separator: "; ") }
        return s
    }
}

extension Muse {
    /// Reads one of his messages for what it changes in the day book. Most messages change nothing.
    func extract(system: String, text: String, done: @escaping ([String: Any]?) -> Void) {
        guard let key else { done(nil); return }
        func obj(_ props: [String: Any]) -> [String: Any] {
            ["type": "object", "additionalProperties": false, "required": Array(props.keys).sorted(), "properties": props]
        }
        func list(_ item: [String: Any]) -> [String: Any] { ["type": "array", "items": item] }
        let str: [String: Any] = ["type": "string"], int: [String: Any] = ["type": "integer"]
        let schema = obj([
            "tasks": list(obj(["title": str, "time": str])), "replace": ["type": "boolean"],
            "done": list(int), "move": list(obj(["id": int, "time": str])), "drop": list(int),
            "spent": list(obj(["amount": ["type": "number"], "what": str])),
            "habits_new": list(str), "habits_done": list(str)])
        let body: [String: Any] = [
            "model": "muse-ember-1.0", "reasoning_effort": "low", "max_completion_tokens": 3000,
            "response_format": ["type": "json_schema", "json_schema": ["name": "day", "schema": schema, "strict": true]],
            "messages": [["role": "system", "content": system], ["role": "user", "content": text]]]
        var req = URLRequest(url: URL(string: "https://api.meta.ai/v1/chat/completions")!)
        req.httpMethod = "POST"
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        session.dataTask(with: req) { data, _, _ in
            let j = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                .flatMap { ($0["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any] }
                .flatMap { $0["content"] as? String }
                .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            DispatchQueue.main.async { done(j) }
        }.resume()
    }
}

// MARK: focus session window (shown before every session)

final class FlippedView: NSView { override var isFlipped: Bool { true } }

final class FocusSettings: NSObject {
    static let defaultSites = "google.com, claude.ai, wikipedia.org, github.com, stackoverflow.com, notion.so"
    static let defaultApps = "Google Chrome, Preview, Notes"
    var window: NSWindow?
    let minutes = NSTextField(), extraSites = NSTextField()
    var appBoxes: [NSButton] = [], siteBoxes: [NSButton] = []
    var onStart: (() -> Void)?
    var chromeHosts: () -> [String] = { [] }
    var currentHost: String?                  // the site you are on when the window opens: ticked for you

    static var minutesValue: Int { let m = UserDefaults.standard.integer(forKey: "focusMinutes"); return m > 0 ? m : 25 }
    static func list(_ key: String, _ fallback: String) -> [String] {
        (UserDefaults.standard.string(forKey: key) ?? fallback).split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
    }
    static var siteList: [String] { list("focusSites", defaultSites) }
    static var appList: [String] { list("focusApps", defaultApps) }

    private func checklist(_ items: [(String, Bool)], frame: NSRect, into v: NSView) -> [NSButton] {
        let scroll = NSScrollView(frame: frame)
        scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
        let doc = FlippedView(frame: NSRect(x: 0, y: 0, width: frame.width - 18, height: max(frame.height - 2, CGFloat(items.count) * 22 + 6)))
        var boxes: [NSButton] = []
        for (n, item) in items.enumerated() {
            let b = NSButton(checkboxWithTitle: item.0, target: nil, action: nil)
            b.state = item.1 ? .on : .off
            b.frame = NSRect(x: 8, y: 4 + CGFloat(n) * 22, width: frame.width - 34, height: 20)
            doc.addSubview(b); boxes.append(b)
        }
        scroll.documentView = doc
        v.addSubview(scroll)
        return boxes
    }

    /// Lists what is running and open right now, so each session is chosen from scratch.
    func show() {
        window?.orderOut(nil)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "New focus session"
        w.isReleasedWhenClosed = false
        w.level = .floating
        let v = w.contentView!
        func label(_ t: String, _ y: CGFloat, bold: Bool = true) {
            let l = NSTextField(labelWithString: t); l.frame = NSRect(x: 20, y: y, width: 440, height: 18)
            l.font = bold ? .boldSystemFont(ofSize: 12) : .systemFont(ofSize: 11); if !bold { l.textColor = .secondaryLabelColor }
            v.addSubview(l)
        }
        label("Minutes", 528)
        minutes.frame = NSRect(x: 20, y: 500, width: 80, height: 24); minutes.stringValue = String(FocusSettings.minutesValue); v.addSubview(minutes)

        let savedApps = FocusSettings.appList
        var apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { $0.localizedName }.filter { $0 != "DockPet" }
        for a in (UserDefaults.standard.string(forKey: "focusApps") ?? FocusSettings.defaultApps).split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) })
            where !a.isEmpty && !apps.contains(where: { $0.lowercased() == a.lowercased() }) { apps.append(a) }
        apps = Array(Set(apps)).sorted { $0.lowercased() < $1.lowercased() }
        label("Apps you may use (any other app gets hidden)", 470)
        appBoxes = checklist(apps.map { ($0, savedApps.contains($0.lowercased())) }, frame: NSRect(x: 20, y: 330, width: 440, height: 136), into: v)

        let savedSites = FocusSettings.siteList
        func allowed(_ h: String) -> Bool { savedSites.contains { h == $0 || h.hasSuffix("." + $0) } }
        let hosts = Array(Set(chromeHosts())).sorted()
        label("Websites open in Chrome now (unticked ones get closed)", 302)
        siteBoxes = checklist(hosts.map { ($0, allowed($0) || $0 == currentHost) }, frame: NSRect(x: 20, y: 162, width: 440, height: 136), into: v)

        label("More websites to allow (comma separated)", 134)
        extraSites.frame = NSRect(x: 20, y: 88, width: 440, height: 44)
        extraSites.cell?.wraps = true; extraSites.cell?.isScrollable = false; extraSites.usesSingleLineMode = false
        extraSites.stringValue = savedSites.filter { s in !hosts.contains { $0 == s || $0.hasSuffix("." + s) } }.joined(separator: ", ")
        v.addSubview(extraSites)
        label("To stop a session: click the timer above his head, or press Option+F.", 60, bold: false)

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelIt)); cancel.frame = NSRect(x: 262, y: 14, width: 90, height: 32)
        let start = NSButton(title: "Start", target: self, action: #selector(startIt)); start.frame = NSRect(x: 354, y: 14, width: 108, height: 32)
        start.keyEquivalent = "\r"; cancel.keyEquivalent = "\u{1b}"
        v.addSubview(cancel); v.addSubview(start)
        window = w
        w.center()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    @objc func cancelIt() { window?.orderOut(nil) }

    @objc func startIt() {
        UserDefaults.standard.set(max(1, min(600, minutes.integerValue)), forKey: "focusMinutes")
        UserDefaults.standard.set(appBoxes.filter { $0.state == .on }.map { $0.title }.joined(separator: ", "), forKey: "focusApps")
        let typed = extraSites.stringValue.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .map { $0.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "www.", with: "") }
            .map { String($0.split(separator: "/").first ?? "") }.filter { !$0.isEmpty }
        let sites = siteBoxes.filter { $0.state == .on }.map { $0.title } + typed
        UserDefaults.standard.set(Array(Set(sites)).sorted().joined(separator: ", "), forKey: "focusSites")
        window?.orderOut(nil)
        onStart?()
    }
}

// MARK: the widget

/// A card on the desktop where he lives while he is off the Dock. Click it and he comes out to the Dock
/// (the one in the card goes to sleep); click it again and he goes back in.
final class WidgetView: NSView {
    unowned let pet: PetView
    let card = CGRect(x: 150, y: 14, width: 320, height: 320)
    let body: CGFloat = 60
    var floorY: CGFloat { card.minY + 20 }

    enum Mode { case idle, moving, acting, away }
    var mode = Mode.idle
    var leaving = false
    var nextVisit = Date().addingTimeInterval(Double.random(in: 240...360))   // he comes out by himself about every 5 minutes
    var visitEnd: Date?
    var visitBye = false
    var visitSulk = true                       // out to complain (hoodie), or only out to say something
    static let visitHome = ["Okay, back in the card.", "I'll be in the card.", "Call me if you need me.", "راجع الكارت."]
    static let visit = ["So you won't get me out of there?", "Don't you wanna talk to me?", "Hello? I've been in that card for ages.",
                        "You forgot about me, didn't you.", "بقولك إيه... مش هتطلعني؟", "Like... am I a wallpaper to you?",
                        "See, I just wanted to say hi.", "Nobody clicks the card anymore..."]
    static let visitBye = ["Fine. Back in I go.", "Okay. I'll be in the card. Alone.", "Whatever. Call me.", "ماشي. أنا راجع."]
    var x: CGFloat = 310
    var facingLeft = false
    var anim = A.idle
    var frameF: Double = 0
    var dir = 1
    var onDone: (() -> Void)?
    var targetX: CGFloat = 0
    var fast = false
    var arrive: (() -> Void)?
    var actUntil = Date.distantFuture
    var actDone: (() -> Void)?
    var next = Date().addingTimeInterval(2.5)
    var text: String?
    var thought = false
    var textUntil = Date.distantPast
    var poofAt = Date.distantPast
    var hopUntil = Date.distantPast
    var lastHover = Date.distantPast
    var lastPetText: String?
    var last = Date()
    var dragFrom: NSPoint?
    var winFrom = NSPoint.zero
    var dragged = false
    var lastKind = -1

    // His day on the card: the pages it turns through, the circles, and the errands he runs to them.
    enum Page: Int, CaseIterable { case scene, day, money, habits }
    struct Errand { let page: Page, id: String?, line: String?, cheer: Bool }
    var page = Page.scene
    var pinnedUntil = Date.distantPast
    var nextTurn = Date().addingTimeInterval(25)
    var errands: [Errand] = []
    var onErrand = false
    var errandUntil = Date.distantPast
    var pending: [String: Date] = [:]          // circles he has not run over to tick yet
    var tickedAt: [String: Date] = [:]
    var shownAt: [String: CGPoint] = [:]        // where each circle is drawn; it slides to its place
    var prompt: (id: String, until: Date)?     // he is asking about this task: DONE / LATER are on the card
    var book: DayBook { (NSApp.delegate as! AppDelegate).book }
    var rowY: CGFloat { card.maxY - 62 }
    var doneRect: CGRect { CGRect(x: card.maxX - 114, y: card.maxY - 33, width: 46, height: 20) }
    var laterRect: CGRect { CGRect(x: card.maxX - 64, y: card.maxY - 33, width: 52, height: 20) }
    func dot(_ p: Page) -> CGPoint { CGPoint(x: card.midX - 18 + CGFloat(p.rawValue) * 12, y: card.minY + 9) }

    func visibleTasks() -> [DayTask] {
        let all = book.ordered
        guard all.count > 18 else { return all }
        let first = all.firstIndex { !$0.done } ?? all.count - 1
        let start = max(0, min(first - 1, all.count - 18))
        return Array(all[start..<start + 18])
    }

    func slots(_ n: Int) -> [CGFloat] {
        guard n > 0 else { return [] }
        let gap: CGFloat = n > 1 ? min(52, 260 / CGFloat(n - 1)) : 0
        let x0 = card.midX - gap * CGFloat(n - 1) / 2
        return (0..<n).map { x0 + gap * CGFloat($0) }
    }

    /// Where every circle of a page sits: tasks in rows of six, habits as a list in two columns of eight.
    func circles(_ p: Page) -> [(id: String, x: CGFloat, y: CGFloat, title: String)] {
        switch p {
        case .day:
            let v = visibleTasks()
            var out: [(id: String, x: CGFloat, y: CGFloat, title: String)] = []
            for (i, t) in v.enumerated() {
                let row = i / 6, inRow = min(6, v.count - row * 6)
                let ty: CGFloat = rowY - CGFloat(row) * 50
                let clock: String = t.time.map { DayBook.clock($0) + " " } ?? ""
                out.append((id: t.id, x: slots(inRow)[i % 6], y: ty, title: clock + t.title))
            }
            return out
        case .habits:
            var out: [(id: String, x: CGFloat, y: CGFloat, title: String)] = []
            for (i, h) in book.habits.prefix(16).enumerated() {
                let hx: CGFloat = card.minX + 26 + CGFloat(i / 8) * 150
                let hy: CGFloat = rowY + 8 - CGFloat(i % 8) * 23
                out.append((id: "h:" + h.name, x: hx, y: hy, title: h.name))
            }
            return out
        default: return []
        }
    }

    func show(_ p: Page, for seconds: TimeInterval = 25) { page = p; pinnedUntil = Date().addingTimeInterval(seconds) }

    /// Something changed in the day book: he runs over to that circle. `cheer` is a tick, made when he gets there.
    func errand(_ p: Page, _ id: String?, line: String? = nil, cheer: Bool = false) {
        if cheer, let id { pending[id] = Date().addingTimeInterval(7) }
        errands.append(Errand(page: p, id: id, line: line, cheer: cheer))
    }

    /// A task's time has come: he runs to its circle and asks, with DONE and LATER on the card.
    func check(_ t: DayTask) {
        prompt = (t.id, Date().addingTimeInterval(90))
        show(.day, for: 95)
        let tx = circles(.day).first { $0.id == t.id }?.x ?? x
        actDone = nil; onDone = nil
        let q = (t.time.map { DayBook.clock($0) + ", " } ?? "") + t.title + ". Done?"
        go(to: tx, fast: true) { [weak self] in self?.say(q, for: 90); self?.act(A.talk, for: 2.5) }
    }

    func dayTick(_ now: Date) {
        for p in [Page.day, .habits] {
            for c in circles(p) {
                let to = CGPoint(x: c.x, y: c.y), cur = shownAt[c.id] ?? to
                shownAt[c.id] = hypot(to.x - cur.x, to.y - cur.y) < 0.5 ? to : CGPoint(x: cur.x + (to.x - cur.x) * 0.12, y: cur.y + (to.y - cur.y) * 0.12)
            }
        }
        if let p = prompt, now > p.until { prompt = nil; text = nil }
        if onErrand, now > errandUntil { onErrand = false }
        if !errands.isEmpty, !onErrand {
            if mode == .away || leaving {                              // he is out on the Dock: the card updates by itself
                for e in errands { show(e.page); if e.cheer, let id = e.id { pending[id] = nil; tickedAt[id] = now } }
                errands = []
            } else {
                let e = errands.removeFirst()
                onErrand = true; errandUntil = now.addingTimeInterval(6)
                show(e.page, for: 30)
                let tx = e.id.flatMap { id in circles(e.page).first { $0.id == id }?.x } ?? x
                actDone = nil; onDone = nil
                go(to: tx, fast: true) { [weak self] in
                    guard let self else { return }
                    self.onErrand = false
                    if let l = e.line, self.text == nil { self.say(l, for: 2.8) }
                    if e.cheer, let id = e.id {
                        self.pending[id] = nil; self.tickedAt[id] = Date(); self.hopUntil = Date().addingTimeInterval(0.6)
                        self.once(A.celebrate) { [weak self] in self?.goIdle() }
                    } else if e.line != nil { self.act(A.talk, for: 2.2) } else { self.goIdle(after: 1) }
                }
            }
        }
        if now > pinnedUntil, now > nextTurn, prompt == nil, errands.isEmpty, !onErrand {
            nextTurn = now.addingTimeInterval(22)
            let weekAgo = DayBook.key(now.addingTimeInterval(-6 * 86400))
            var has = [Page.scene]
            if !book.tasks.isEmpty { has.append(.day) }
            if book.spends.contains(where: { $0.day >= weekAgo }) { has.append(.money) }
            if !book.habits.isEmpty { has.append(.habits) }
            page = has[((has.firstIndex(of: page) ?? -1) + 1) % has.count]
        }
    }

    /// A click on the card that is meant for the day book and not for him.
    func tap(_ p: CGPoint) -> Bool {
        guard let app = NSApp.delegate as? AppDelegate else { return false }
        if let pr = prompt {
            if doneRect.contains(p) { app.finish(pr.id); return true }
            if laterRect.contains(p) { app.later(pr.id); return true }
        }
        for pg in Page.allCases where hypot(p.x - dot(pg).x, p.y - dot(pg).y) < 7 { show(pg, for: 60); return true }
        for c in circles(page) {
            let at = shownAt[c.id] ?? CGPoint(x: c.x, y: c.y)
            let row = CGRect(x: at.x - 11, y: at.y - 11, width: 140, height: 22)              // a habit's whole line counts
            guard page == .habits ? row.contains(p) : hypot(p.x - at.x, p.y - at.y) < 15 else { continue }
            if page == .day { app.toggleTask(c.id) } else { app.toggleHabit(String(c.id.dropFirst(2))) }
            return true
        }
        return false
    }

    static let lines = ["See, I live in here now.", "Like... nice card, right?", "Did you drink water?", "Yalla, one more page.",
                        "Okay okay, focus.", "Who keeps moving these windows?", "Hmm hm hmm...", "Is it lunch yet?",
                        "You good over there?", "I can see your whole desktop from here.", "Don't mind me.",
                        "Click the card and I'll come out.", "So... what are we doing today?", "Tabs. So many tabs."]
    static let thoughts = ["Koshary or shawarma...", "Do pixels dream?", "What was that deadline again?",
                           "If I stand still, am I a wallpaper?", "Should I go outside?", "Is he studying or scrolling?"]
    static let outside = ["Whoa. It's big out here.", "Just stretching my legs.", "Nothing here but wallpaper.", "Fresh air!"]
    static let backIn = ["Back. Missed me?", "Okay, home again.", "Too much space out there."]
    static let hover = ["Oh, hey \(Lines.name).", "Click and I'll come out.", "Need me on the Dock?", "Yes?"]
    static let woke = ["I'm in here now.", "Home sweet card.", "Call me if you need me."]

    init(pet: PetView) {
        self.pet = pet
        super.init(frame: NSRect(x: 0, y: 0, width: 620, height: 348))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: animation

    func play(_ a: Anim, then: (() -> Void)? = nil) { anim = a; frameF = 0; dir = 1; onDone = then }

    var currentFrame: Int {
        let span = abs(anim.to - anim.from), step = min(span, Int(frameF))
        return anim.from <= anim.to ? anim.from + step : anim.from - step
    }

    func advance(_ dt: Double) {
        let span = Double(abs(anim.to - anim.from))
        guard span > 0 else { return }
        switch anim.mode {
        case .loop: frameF = (frameF + dt * anim.fps).truncatingRemainder(dividingBy: span + 1)
        case .pingpong:
            frameF += dt * anim.fps * Double(dir)
            if frameF >= span { frameF = span; dir = -1 }
            if frameF <= 0 { frameF = 0; dir = 1 }
        case .once:
            if frameF < span {
                frameF = min(span, frameF + dt * anim.fps)
                if frameF >= span, let done = onDone { onDone = nil; done() }
            }
        }
    }

    func goIdle(after: TimeInterval = 3) {
        mode = .idle; facingLeft = false; arrive = nil; actDone = nil; onDone = nil
        play(A.idle)
        next = Date().addingTimeInterval(after + Double.random(in: 0...3))
    }

    func act(_ a: Anim, for seconds: TimeInterval, then: (() -> Void)? = nil) {
        mode = .acting; facingLeft = false
        play(a)
        actUntil = Date().addingTimeInterval(seconds); actDone = then
    }

    func once(_ a: Anim, then: @escaping () -> Void) {
        mode = .acting; facingLeft = false
        actUntil = .distantFuture; actDone = nil
        play(a, then: then)
    }

    func go(to tx: CGFloat, fast: Bool = false, then: (() -> Void)? = nil) {
        mode = .moving; targetX = tx; self.fast = fast; arrive = then
        facingLeft = tx < x
        play(fast ? A.run : A.walk)
    }

    func say(_ t: String, for seconds: TimeInterval = 3.4, thought: Bool = false) {
        text = t; self.thought = thought; textUntil = Date().addingTimeInterval(seconds)
    }

    // MARK: what he does by himself

    func choose() {
        var k = Int.random(in: 0..<10)
        if k == lastKind { k = (k + 1) % 10 }
        lastKind = k
        let inside = card.minX + 36 ... card.maxX - 36
        switch k {
        case 0, 1: go(to: CGFloat.random(in: inside))
        case 2: say(pick(Self.lines + [timeLine()])); act(A.talk, for: 3)
        case 3: say(pick(Self.thoughts), for: 4.5, thought: true); act(A.thinking, for: 3) { [weak self] in
                    self?.act(A.idea, for: 1.5) }
        case 4: stepOutside()
        case 5: say(pick(Lines.laptop)); once(A.laptopOpen) { [weak self] in
                    self?.act(A.laptop, for: Double.random(in: 6...10)) { [weak self] in
                        self?.once(A.laptopClose) { [weak self] in self?.goIdle() } } }
        case 6: say(pick(["Yes!", "Let's go!", "Yalla!"]), for: 1.6); hopUntil = Date().addingTimeInterval(0.7)
                once(A.celebrate) { [weak self] in self?.goIdle() }
        case 7: say(pick(Lines.angry), for: 3); act(A.angry, for: 3.5)
        case 8: say(Lines.greeting()); act(A.wave, for: 1.6)
        default: say(statusLine()); act(A.talk, for: 3)
        }
    }

    func timeLine() -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return "It's \(f.string(from: Date())). Just saying."
    }

    func statusLine() -> String {
        guard let app = NSApp.delegate as? AppDelegate else { return timeLine() }
        if app.focusEnd != nil { return "Focus is on. Eyes on the page." }
        return app.planGiven ? "You gave me today's plan. Stick to it." : "No plan for today yet. Click me."
    }

    /// Runs out of the card, has a look around, and runs back in.
    func stepOutside() {
        let screen = window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let originX = window?.frame.minX ?? 0
        let leftOK = originX + card.minX - 100 > screen.minX + 20
        let rightOK = originX + card.maxX + 100 < screen.maxX - 20
        guard leftOK || rightOK else { go(to: card.midX); return }
        let goLeft = leftOK && (!rightOK || Bool.random())
        let out = goLeft ? card.minX - 95 : card.maxX + 95
        say(pick(["Be right back.", "I'm going out.", "One sec."]), for: 1.6)
        go(to: out, fast: true) { [weak self] in
            guard let self else { return }
            self.say(pick(Self.outside))
            self.act(A.talk, for: 2.6) { [weak self] in
                guard let self else { return }
                self.go(to: CGFloat.random(in: self.card.minX + 60 ... self.card.maxX - 60), fast: true) { [weak self] in
                    self?.say(pick(Self.backIn)); self?.act(A.wave, for: 1.5)
                }
            }
        }
    }

    /// The card's rectangle on the screen (he comes home when he is dropped on it).
    var cardOnScreen: CGRect? {
        guard let w = window, w.isVisible else { return nil }
        return card.offsetBy(dx: w.frame.minX, dy: w.frame.minY)
    }

    // MARK: tick

    func tick() {
        let now = Date()
        let dt = min(0.1, now.timeIntervalSince(last)); last = now
        guard window?.isVisible == true else { return }
        advance(dt)
        let onDock = pet.window?.isVisible == true

        // He is in one place at a time: asleep here while he is on the Dock.
        if onDock, mode != .away {
            mode = .away; leaving = false; text = nil; arrive = nil; actDone = nil; onDone = nil
            if x > card.minX, x < card.maxX { poofAt = Date() }
            UserDefaults.standard.set(false, forKey: "inWidget")
        }
        if !onDock, mode == .away, !pet.vanishing {
            x = card.midX; poofAt = Date()
            goIdle(after: 2); say(pick(Self.woke)); act(A.wave, for: 1.6)
            UserDefaults.standard.set(true, forKey: "inWidget")
        }

        // Anything the app wants him to say while he is in here comes out here; questions and long answers bring him out.
        if !onDock, mode != .away, !leaving {
            if pet.question != nil || (pet.bubbleText ?? "").count > 80 {      // he steps out to say it, then goes home by himself
                pet.emerge(); pet.touched = false
                visitEnd = max(now.addingTimeInterval(10), pet.bubbleUntil.addingTimeInterval(3)); visitBye = false; visitSulk = false
            }
            else if let t = pet.bubbleText, now < pet.bubbleUntil {
                if t != lastPetText {
                    lastPetText = t
                    let isThought = pet.bubbleStyle == .thought
                    say(t, for: max(3, min(8, pet.bubbleUntil.timeIntervalSince(now))), thought: isThought)
                    if !onErrand, mode == .idle || mode == .moving { act(isThought ? A.thinking : A.talk, for: 3) }
                }
            } else { lastPetText = nil; pet.bubbleText = nil }
        }

        dayTick(now)
        visitTick(now)
        if mode == .away { nextVisit = now.addingTimeInterval(Double.random(in: 240...360)) }
        else if now > nextVisit, mode == .idle { nextVisit = now.addingTimeInterval(Double.random(in: 240...360)); visit() }
        switch mode {
        case .moving:
            let step = (fast ? 150 : 46) * CGFloat(dt), dx = targetX - x
            if abs(dx) <= step { x = targetX; let a = arrive; arrive = nil; if let a { a() } else { goIdle() } }
            else { x += dx > 0 ? step : -step }
        case .acting:
            if now > actUntil { let d = actDone; actDone = nil; actUntil = .distantFuture; if let d { d() } else { goIdle() } }
        case .idle:
            let m = NSEvent.mouseLocation
            if prompt != nil { break }                                   // he is waiting for your answer
            if let w = window, card.offsetBy(dx: w.frame.minX, dy: w.frame.minY).contains(m), now.timeIntervalSince(lastHover) > 20 {
                lastHover = now
                say(pick(Self.hover)); act(A.wave, for: 1.6)
            } else if now > next { choose() }
        case .away: break
        }
        if text != nil, now > textUntil { text = nil }
        needsDisplay = true
    }

    // MARK: drawing

    func sky() -> (NSColor, NSColor, Bool) {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<9: return (NSColor(red: 0.99, green: 0.76, blue: 0.55, alpha: 1), NSColor(red: 0.55, green: 0.75, blue: 0.95, alpha: 1), false)
        case 9..<17: return (NSColor(red: 0.62, green: 0.84, blue: 0.98, alpha: 1), NSColor(red: 0.27, green: 0.58, blue: 0.93, alpha: 1), false)
        case 17..<20: return (NSColor(red: 0.99, green: 0.62, blue: 0.38, alpha: 1), NSColor(red: 0.42, green: 0.3, blue: 0.6, alpha: 1), false)
        default: return (NSColor(red: 0.1, green: 0.12, blue: 0.28, alpha: 1), NSColor(red: 0.2, green: 0.2, blue: 0.42, alpha: 1), true)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let now = Date(), t = now.timeIntervalSinceReferenceDate
        let (low, high, night) = sky()

        // the card
        let shape = NSBezierPath(roundedRect: card, xRadius: 22, yRadius: 22)
        ctx.saveGState()
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.35); shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3); shadow.set()
        low.setFill(); shape.fill()
        ctx.restoreGState()
        ctx.saveGState()
        shape.addClip()
        NSGradient(starting: low, ending: high)?.draw(in: card, angle: 90)
        if page != .scene {
            NSColor.black.withAlphaComponent(night ? 0.1 : 0.16).setFill(); ctx.fill(card)      // a calmer sky behind the circles and numbers
        } else if night {
            NSColor.white.setFill()
            for i in 0..<16 {
                let sx = card.minX + CGFloat((i * 73 + 29) % 300) + 10, sy = card.minY + 70 + CGFloat((i * 41 + 13) % 235)
                let tw = 0.45 + 0.55 * abs(sin(t * 1.3 + Double(i)))
                ctx.setAlpha(CGFloat(tw)); ctx.fill(CGRect(x: sx, y: sy, width: 2, height: 2))
            }
            ctx.setAlpha(1)
            NSColor(red: 0.98, green: 0.95, blue: 0.8, alpha: 1).setFill()
            ctx.fillEllipse(in: CGRect(x: card.maxX - 58, y: card.maxY - 74, width: 26, height: 26))
            high.setFill(); ctx.fillEllipse(in: CGRect(x: card.maxX - 50, y: card.maxY - 68, width: 24, height: 24))
        } else {
            NSColor(red: 1, green: 0.9, blue: 0.45, alpha: 1).setFill()
            ctx.fillEllipse(in: CGRect(x: card.maxX - 60, y: card.maxY - 76, width: 28, height: 28))
            NSColor.white.withAlphaComponent(0.85).setFill()
            for (i, base) in [(0, CGFloat(40)), (1, CGFloat(190))] {                     // drifting clouds
                let cx = card.minX + (base + CGFloat(t * (6 + Double(i) * 3))).truncatingRemainder(dividingBy: 380) - 40
                let cy = card.maxY - 78 - CGFloat(i) * 20
                for r in [CGRect(x: 0, y: 0, width: 34, height: 9), CGRect(x: 6, y: 6, width: 20, height: 8)] {
                    ctx.fill(r.offsetBy(dx: cx, dy: cy))
                }
            }
        }
        // the ground
        (night ? NSColor(red: 0.13, green: 0.22, blue: 0.2, alpha: 1) : NSColor(red: 0.36, green: 0.66, blue: 0.36, alpha: 1)).setFill()
        ctx.fill(CGRect(x: card.minX, y: card.minY, width: card.width, height: floorY - card.minY + 4))
        (night ? NSColor(red: 0.2, green: 0.33, blue: 0.28, alpha: 1) : NSColor(red: 0.5, green: 0.8, blue: 0.45, alpha: 1)).setFill()
        ctx.fill(CGRect(x: card.minX, y: floorY + 1, width: card.width, height: 3))
        ctx.restoreGState()
        NSColor.black.setStroke()
        let edge = NSBezierPath(roundedRect: card.insetBy(dx: 1, dy: 1), xRadius: 21, yRadius: 21); edge.lineWidth = 2; edge.stroke()

        // header: time, date, state
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        let df = DateFormatter(); df.dateFormat = "EEE d MMM"
        let ink = NSShadow(); ink.shadowColor = NSColor.black.withAlphaComponent(0.55); ink.shadowOffset = NSSize(width: 1, height: -1)
        let big: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Menlo-Bold", size: 17) ?? .boldSystemFont(ofSize: 17),
                                                  .foregroundColor: NSColor.white, .shadow: ink]
        let small: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Menlo-Bold", size: 10) ?? .boldSystemFont(ofSize: 10),
                                                    .foregroundColor: NSColor.white, .shadow: ink]
        let time = tf.string(from: now) as NSString
        time.draw(at: CGPoint(x: card.minX + 16, y: card.maxY - 31), withAttributes: big)
        (df.string(from: now) as NSString).draw(at: CGPoint(x: card.minX + 22 + time.size(withAttributes: big).width, y: card.maxY - 27), withAttributes: small)
        let mouse = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? .zero
        let hovered = page == .habits ? nil : circles(page).first { c -> Bool in let at = shownAt[c.id] ?? CGPoint(x: c.x, y: c.y); return hypot(mouse.x - at.x, mouse.y - at.y) < 14 }?.title
        var label = hovered ?? pet.timerText.map { "FOCUS " + $0 } ?? ""
        if label.isEmpty {
            switch page {
            case .scene: label = mode == .away ? "out · drop him here" : ""
            case .day:
                let all = book.ordered
                if let n = all.first(where: { !$0.done }) { label = "NEXT " + (n.time.map { DayBook.clock($0) + " " } ?? "") + n.title }
                else if !all.isEmpty { label = "ALL DONE \(all.count)/\(all.count)" }
            case .money: label = "SPENDING"
            case .habits: if !book.habits.isEmpty { label = "HABITS \(book.habits.filter { book.did($0) }.count)/\(book.habits.count)" }
            }
        }
        if label.count > 26 { label = String(label.prefix(25)) + "…" }
        if prompt != nil {
            for (r, name, color) in [(doneRect, "DONE", NSColor(red: 0.3, green: 0.8, blue: 0.4, alpha: 1)), (laterRect, "LATER", NSColor(red: 1, green: 0.82, blue: 0.25, alpha: 1))] {
                NSColor.black.setFill(); NSBezierPath(roundedRect: r.offsetBy(dx: 2, dy: -2), xRadius: 5, yRadius: 5).fill()
                color.setFill(); let b = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5); b.fill(); NSColor.black.setStroke(); b.lineWidth = 2; b.stroke()
                let a: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Menlo-Bold", size: 10) ?? .boldSystemFont(ofSize: 10), .foregroundColor: NSColor.black]
                let s = (name as NSString).size(withAttributes: a)
                (name as NSString).draw(at: CGPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2), withAttributes: a)
            }
        } else if !label.isEmpty {
            let ls = (label as NSString).size(withAttributes: small)
            let r = CGRect(x: card.maxX - ls.width - 26, y: card.maxY - 30, width: ls.width + 12, height: ls.height + 5)
            NSColor.black.withAlphaComponent(0.55).setFill(); NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
            (label as NSString).draw(at: CGPoint(x: r.minX + 6, y: r.minY + 3), withAttributes: small)
        }

        // his day: the circles, the money, the habits
        switch page {
        case .scene: break
        case .day:
            let v = visibleTasks(), nowM = DayBook.nowMinutes
            if v.isEmpty { hint("No plan yet. Tell me your day.", small) }
            for row in 0...(max(0, v.count - 1) / 6) {
                track(ctx, v[min(v.count, row * 6)..<min(v.count, row * 6 + 6)].map { shownAt[$0.id]?.x ?? card.midX }, y: rowY - CGFloat(row) * 50)
            }
            for t in v {
                let waiting = pending[t.id].map { now < $0 } ?? false, at = shownAt[t.id] ?? CGPoint(x: card.midX, y: rowY)
                circle(ctx, x: at.x, y: at.y, id: t.id, done: t.done && !waiting, due: !t.done && (t.time ?? Int.max) <= nowM,
                       inner: t.moved > 0 ? "»" : "", under: t.time.map { DayBook.clock($0) } ?? String(t.title.prefix(8)),
                       below: t.time == nil ? "" : String(t.title.prefix(8)), now: now)
            }
        case .habits:
            let v = Array(book.habits.prefix(16))
            if v.isEmpty { hint("No habits yet. Tell me one to track.", small) }
            for h in v {
                let id = "h:" + h.name, waiting = pending[id].map { now < $0 } ?? false, n = book.streak(h)
                guard let at = shownAt[id] else { continue }
                circle(ctx, x: at.x, y: at.y, r0: 9, id: id, done: book.did(h) && !waiting, due: false, inner: n > 0 ? "\(n)" : "", under: "", now: now)
                let name = h.name.count > 17 ? String(h.name.prefix(16)) + "…" : h.name
                (name as NSString).draw(at: CGPoint(x: at.x + 15, y: at.y - 7), withAttributes: small)
            }
        case .money:
            let total = book.spent(on: book.day)
            ("TODAY" as NSString).draw(at: CGPoint(x: card.minX + 17, y: card.maxY - 50), withAttributes: small)
            var huge = big; huge[.font] = NSFont(name: "Menlo-Bold", size: 25) ?? .boldSystemFont(ofSize: 25)
            ("\(book.currency) \(DayBook.money(total))" as NSString).draw(at: CGPoint(x: card.minX + 16, y: card.maxY - 82), withAttributes: huge)
            let last = book.spends.last { $0.day == book.day }
            let line = last.map { "last: \($0.what) \(DayBook.money($0.amount))" } ?? "Nothing yet. Tell me when you pay."
            (String(line.prefix(28)) as NSString).draw(at: CGPoint(x: card.minX + 17, y: card.maxY - 96), withAttributes: small)
            for (i, sp) in book.spends.filter({ $0.day == book.day }).suffix(6).reversed().dropFirst().enumerated() {
                (String("\(DayBook.money(sp.amount)) \(sp.what)".prefix(28)) as NSString).draw(at: CGPoint(x: card.minX + 17, y: card.maxY - 112 - CGFloat(i) * 15), withAttributes: small)
            }
            // the last seven days as bars, today on the right
            let days = (0..<7).map { DayBook.key(now.addingTimeInterval(Double($0 - 6) * 86400)) }
            let sums = days.map { book.spent(on: $0) }, top = max(sums.max() ?? 0, 1)
            for (i, s) in sums.enumerated() {
                let h = max(2, CGFloat(s / top) * 40)
                (i == 6 ? NSColor.white : NSColor.white.withAlphaComponent(0.55)).setFill()
                let bar = CGRect(x: card.maxX - 110 + CGFloat(i) * 13, y: card.maxY - 92, width: 9, height: h)
                NSColor.black.withAlphaComponent(0.35).setFill(); ctx.fill(bar.offsetBy(dx: 1.5, dy: -1.5))
                (i == 6 ? NSColor.white : NSColor.white.withAlphaComponent(0.6)).setFill(); ctx.fill(bar)
            }
            let week = "7 DAYS " + DayBook.money(sums.reduce(0, +))
            (week as NSString).draw(at: CGPoint(x: card.maxX - 110, y: card.maxY - 106), withAttributes: small)
        }
        for p in Page.allCases {                                        // which page the card is on; click a dot to turn to it
            let c = dot(p), r: CGFloat = p == page ? 3 : 2
            (p == page ? NSColor.white : NSColor.white.withAlphaComponent(0.5)).setFill()
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }

        // him
        let poof = now.timeIntervalSince(poofAt)
        if mode == .away { if poof < 0.5 { drawPoof(ctx, poof) }; return }
        guard let sheet = pet.sheets[anim.sheet], let img = sheet.frame(currentFrame) else { return }
        let s = body / sheet.bodyH
        let w = CGFloat(sheet.frameW) * s, h = CGFloat(sheet.frameH) * s
        let hop = now < hopUntil ? abs(sin(CGFloat(t) * 9)) * 12 : 0
        let rect = CGRect(x: x - w / 2, y: floorY + hop - (CGFloat(sheet.frameH) - sheet.baseline) * s, width: w, height: h)
        NSColor.black.withAlphaComponent(0.22).setFill()
        ctx.fillEllipse(in: CGRect(x: x - 17, y: floorY - 4, width: 34, height: 7))
        ctx.interpolationQuality = .high
        ctx.saveGState()
        if facingLeft { ctx.translateBy(x: x * 2, y: 0); ctx.scaleBy(x: -1, y: 1) }
        ctx.draw(img, in: rect)
        ctx.restoreGState()

        if poof < 0.5 { drawPoof(ctx, poof) }
        drawBubble(now: now)
    }

    func drawPoof(_ ctx: CGContext, _ poof: TimeInterval) {
        let p = CGFloat(poof / 0.5)
        for i in 0..<7 {
            let a = CGFloat(i) / 7 * 2 * .pi, d = body * (0.12 + 0.42 * p), r = body * (0.3 - 0.2 * p)
            ctx.setFillColor(NSColor.white.withAlphaComponent(1 - p * 0.7).cgColor)
            ctx.fillEllipse(in: CGRect(x: x + cos(a) * d - r, y: floorY + body * 0.5 + sin(a) * d - r, width: r * 2, height: r * 2))
        }
    }

    func hint(_ s: String, _ attrs: [NSAttributedString.Key: Any]) {
        let w = (s as NSString).size(withAttributes: attrs).width
        (s as NSString).draw(at: CGPoint(x: card.midX - w / 2, y: rowY - 5), withAttributes: attrs)
    }

    /// The dashed path the circles sit on.
    func track(_ ctx: CGContext, _ xs: [CGFloat], y: CGFloat) {
        guard let a = xs.min(), let b = xs.max(), b > a else { return }
        let p = NSBezierPath(); p.move(to: CGPoint(x: a, y: y)); p.line(to: CGPoint(x: b, y: y))
        p.lineWidth = 2; p.setLineDash([4, 4], count: 2, phase: 0)
        NSColor.white.withAlphaComponent(0.75).setStroke(); p.stroke()
    }

    /// One circle: white while it waits, yellow and pulsing when its time has come, green with a tick when done.
    func circle(_ ctx: CGContext, x: CGFloat, y: CGFloat, r0: CGFloat = 11, id: String, done: Bool, due: Bool, inner: String, under: String, below: String = "", now: Date) {
        var r = r0
        if let at = tickedAt[id] { let p = now.timeIntervalSince(at); if p < 0.4 { r += CGFloat(sin(p / 0.4 * .pi)) * 5 } }
        if due { r += CGFloat(abs(sin(now.timeIntervalSinceReferenceDate * 3))) * 2 }
        let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
        NSColor.black.withAlphaComponent(0.3).setFill(); ctx.fillEllipse(in: rect.offsetBy(dx: 2, dy: -2))
        (done ? NSColor(red: 0.3, green: 0.8, blue: 0.4, alpha: 1) : due ? NSColor(red: 1, green: 0.82, blue: 0.25, alpha: 1) : NSColor.white.withAlphaComponent(0.92)).setFill()
        ctx.fillEllipse(in: rect)
        NSColor.black.setStroke()
        let o = NSBezierPath(ovalIn: rect); o.lineWidth = 2; o.stroke()
        if done {
            let t = NSBezierPath(); t.lineWidth = 2.6; t.lineCapStyle = .round; t.lineJoinStyle = .round
            t.move(to: CGPoint(x: x - 5, y: y)); t.line(to: CGPoint(x: x - 1.5, y: y - 4)); t.line(to: CGPoint(x: x + 5.5, y: y + 4.5)); t.stroke()
        } else if !inner.isEmpty {
            let a: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Menlo-Bold", size: 10) ?? .boldSystemFont(ofSize: 10), .foregroundColor: NSColor.black]
            let s = (inner as NSString).size(withAttributes: a)
            (inner as NSString).draw(at: CGPoint(x: x - s.width / 2, y: y - s.height / 2), withAttributes: a)
        }
        guard !under.isEmpty else { return }
        let ink = NSShadow(); ink.shadowColor = NSColor.black.withAlphaComponent(0.6); ink.shadowOffset = NSSize(width: 1, height: -1)
        let a: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Menlo-Bold", size: 8.5) ?? .boldSystemFont(ofSize: 8.5), .foregroundColor: NSColor.white, .shadow: ink]
        let s = (under as NSString).size(withAttributes: a)
        (under as NSString).draw(at: CGPoint(x: x - s.width / 2, y: y - r0 - 2 - s.height), withAttributes: a)
        if !below.isEmpty {
            let s2 = (below as NSString).size(withAttributes: a)
            (below as NSString).draw(at: CGPoint(x: x - s2.width / 2, y: y - r0 - 2 - s.height - s2.height + 1), withAttributes: a)
        }
    }

    func drawBubble(now: Date) {
        guard let text else { return }
        let font = NSFont(name: "Menlo", size: 10.5) ?? .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let side = page != .scene                                       // beside him, so it never covers the circles
        let maxW: CGFloat = side ? 150 : 190
        let ts = (text as NSString).boundingRect(with: CGSize(width: maxW, height: 80), options: [.usesLineFragmentOrigin], attributes: attrs).size
        let bw = max(30, ts.width + 18), bh = ts.height + 12
        let low = anim.sheet == "laptop" || anim.sheet == "sleep"
        let by = side ? floorY + 22 : floorY + body * (low ? 0.9 : 1.1) + 12
        let bx = side ? (x < card.midX ? x + 26 : x - 26 - bw) : min(bounds.maxX - bw - 6, max(6, x - 14))
        let r = CGRect(x: bx, y: by, width: bw, height: bh)
        if side {
            NSColor.black.setFill(); r.offsetBy(dx: 3, dy: -3).fill()
            NSColor.white.setFill(); r.fill()
            NSColor.black.setStroke()
            let b = NSBezierPath(rect: r.insetBy(dx: 1, dy: 1)); b.lineWidth = 2; b.stroke()
        } else if thought {
            let p = NSBezierPath(roundedRect: r, xRadius: 11, yRadius: 11)
            NSColor.white.setFill(); p.fill(); NSColor.black.setStroke(); p.lineWidth = 2; p.stroke()
            for (i, rad) in [4.0, 2.6].enumerated() {
                let c = NSBezierPath(ovalIn: CGRect(x: x + 2 - CGFloat(i) * 5, y: by - 10 - CGFloat(i) * 7, width: rad * 2, height: rad * 2))
                NSColor.white.setFill(); c.fill(); c.lineWidth = 2; c.stroke()
            }
        } else {
            NSColor.black.setFill(); r.offsetBy(dx: 3, dy: -3).fill()
            NSColor.white.setFill(); r.fill()
            NSColor.black.setStroke()
            let b = NSBezierPath(rect: r.insetBy(dx: 1, dy: 1)); b.lineWidth = 2; b.stroke()
            let tx = min(r.maxX - 22, max(r.minX + 5, x - 4))
            let tail = NSBezierPath()
            tail.move(to: CGPoint(x: tx, y: by + 1)); tail.line(to: CGPoint(x: tx + 4, y: by - 8)); tail.line(to: CGPoint(x: tx + 14, y: by + 1)); tail.close()
            NSColor.white.setFill(); tail.fill()
            let e = NSBezierPath(); e.lineWidth = 2
            e.move(to: CGPoint(x: tx, y: by + 1)); e.line(to: CGPoint(x: tx + 4, y: by - 8)); e.line(to: CGPoint(x: tx + 14, y: by + 1)); e.stroke()
        }
        (text as NSString).draw(with: CGRect(x: bx + 9, y: by + 6, width: maxW, height: ts.height), options: [.usesLineFragmentOrigin], attributes: attrs)
    }

    // MARK: mouse

    override func mouseDown(with event: NSEvent) {
        dragFrom = NSEvent.mouseLocation; winFrom = window?.frame.origin ?? .zero; dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let from = dragFrom else { return }
        let m = NSEvent.mouseLocation
        if !dragged, hypot(m.x - from.x, m.y - from.y) > 4 { dragged = true }
        if dragged { window?.setFrameOrigin(NSPoint(x: winFrom.x + m.x - from.x, y: winFrom.y + m.y - from.y)) }
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragFrom = nil; dragged = false }
        guard dragFrom != nil else { return }
        if dragged {
            if let o = window?.frame.origin { UserDefaults.standard.set([Double(o.x), Double(o.y)], forKey: "widgetOrigin") }
            return
        }
        if tap(convert(event.locationInWindow, from: nil)) { return }
        press()
    }

    /// Uninvited: he runs out in the black hoodie, complains for a moment, and goes back in.
    func visit() {
        guard mode == .idle, !leaving, prompt == nil, let app = NSApp.delegate as? AppDelegate, app.focusEnd == nil, !app.recorder.running, app.input == nil else {
            nextVisit = Date().addingTimeInterval(60); return
        }
        leaving = true
        go(to: x < card.midX ? card.minX - 40 : card.maxX + 40, fast: true) { [weak self] in
            guard let self else { return }
            self.poofAt = Date(); self.mode = .away; self.leaving = false; self.text = nil
            let pet = self.pet
            pet.outfit = .hoodie; pet.sadUntil = Date().addingTimeInterval(120)
            pet.goIdle(think: 60)
            pet.touched = false
            pet.followYou(near: true)
            pet.window?.orderFrontRegardless(); pet.poofAt = Date()
            pet.say(pick(Self.visit), for: 7)
            self.visitEnd = Date().addingTimeInterval(8); self.visitBye = false; self.visitSulk = true
        }
    }

    func visitTick(_ now: Date) {
        guard let end = visitEnd else { return }
        if pet.window?.isVisible != true { visitEnd = nil; pet.outfit = .jacket; pet.sadUntil = .distantPast; return }   // already sent home
        if pet.touched {                                               // you clicked him: he answers, then still goes back in
            pet.touched = false; visitBye = false
            visitEnd = now.addingTimeInterval(6); return
        }
        let app = NSApp.delegate as? AppDelegate
        let talking = app.map { $0.input != nil || $0.recorder.running || $0.brainBusy || now < $0.speakingUntil || $0.mission || $0.focusEnd != nil } ?? false
        if pet.question != nil || pet.dragging || pet.state == .held || talking {
            visitEnd = max(end, now.addingTimeInterval(4)); visitBye = false; return
        }
        if now > end, !visitBye { visitBye = true; pet.say(pick(visitSulk ? Self.visitBye : Self.visitHome), for: 2.5) }
        if now > end.addingTimeInterval(2.5) {
            visitEnd = nil
            pet.outfit = .jacket; pet.sadUntil = .distantPast; pet.goIdle(think: 5)
            pet.disappear()
        }
    }

    /// A click: he runs out of the card and turns up on the Dock. Drag him back onto the card to bring him home.
    func press() {
        guard mode != .away, !leaving else { return }
        leaving = true; actDone = nil; onDone = nil
        say("Coming!", for: 1.2)
        go(to: x < card.midX ? card.minX - 40 : card.maxX + 40, fast: true) { [weak self] in
            guard let self else { return }
            self.poofAt = Date(); self.mode = .away; self.leaving = false; self.text = nil
            self.pet.comeBack()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        NSMenu.popUpContextMenu((NSApp.delegate as! AppDelegate).buildMenu(), with: event, for: self)
    }
}

// MARK: app

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for item in buildMenu().items { item.menu?.removeItem(item); menu.addItem(item) }
    }

    var window: NSPanel!
    var pet: PetView!
    var widgetWindow: NSPanel!
    var widget: WidgetView!
    var status: NSStatusItem!
    var timer: Timer?
    var activity: NSObjectProtocol?
    var typed = ""
    var input: InputPanel?
    var hoverKey: EventHotKeyRef?
    var askKey: EventHotKeyRef?
    var recordKey: EventHotKeyRef?
    let brain = Muse()
    let memory = BrainMemory()
    let book = DayBook()
    let voice = Voice()
    enum Mood: String { case happy, playful, bored, needy, grumpy, sleepy, hyper }
    var mood = Mood.happy { didSet { if mood != oldValue { log("mood: " + mood.rawValue) } } }
    var lastAttention = Date()                // the last time you touched him, talked to him or answered him
    var ignoredCalls = 0                      // times he asked for attention and got none
    var nextWhim = Date().addingTimeInterval(Double.random(in: 150...300))
    var brainBusy = false
    let recorder = Recorder()
    var speakingUntil = Date.distantPast
    var player: Process?                      // nothing plays through it any more; kept so the "is he mid-sentence" checks read the same
    // Offline, or no answer from his brain: he carries on with his own routine.
    let pathMonitor = NWPathMonitor()
    var online = true
    var replyFallback: (() -> Void)?
    var fallbackAt = Date.distantFuture
    var lastTimeout = Date.distantPast
    let voiceDir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DockPet/voices")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    var voiceReply = false                    // asked by voice: he answers out loud
    var replyModeUntil = Date.distantPast     // replies in this window follow voiceReply; anything later is a reminder, read aloud
    var recordingPlan = false
    var recordingMeet = false
    var listenKey: EventHotKeyRef?
    var lastHeardAt = Date()                  // he stops listening by himself after a short silence
    var awaitingCheck = false                 // the next reply is a schedule reminder: ask "did you do it?" after it
    var askedPlanAt = Date.distantPast
    var nextScheduleCheck = Date.distantFuture
    var today: String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date()) }
    var planGiven: Bool { UserDefaults.standard.string(forKey: "planDay") == today }
    var reminders: Bool { UserDefaults.standard.object(forKey: "scheduleReminders") as? Bool ?? true }
    let focusSettings = FocusSettings()
    var focusKey: EventHotKeyRef?
    var focusEnd: Date?
    var focusStrikes = 0
    var lastHidden = "", lastHiddenAt = Date.distantPast
    var muted: Bool { UserDefaults.standard.bool(forKey: "muted") }       // text only: no voice in or out
    var nextCheer = Date.distantFuture
    var nextCheckIn = Date().addingTimeInterval(Double.random(in: 480...900))
    var checkIns: Bool { UserDefaults.standard.object(forKey: "checkIns") as? Bool ?? true }
    var meetKey: EventHotKeyRef?
    var monitor: Any?
    var optionMonitor: Any?
    var askedForTrust = false
    var ticks = 0
    let claudeID = "com.anthropic.claudefordesktop"

    var phoneLink: NWListener?

    /// An encrypted link that only opens for the other side holding the same pair key (made by build.sh, never committed).
    func pairedLink() -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let key = SymmetricKey(data: Data(pairKey.utf8))
        let code = Data(HMAC<SHA256>.authenticationCode(for: Data("dockpet-link".utf8), using: key))
        let k = code.withUnsafeBytes { DispatchData(bytes: $0) }, id = Data("dockpet".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, k as __DispatchData, id as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        return NWParameters(tls: tls)
    }


    /// Tells the DockPet app on the phone whether a focus session is running, so its Lock Screen timer can follow.
    func startPhoneLink() {
        guard let l = try? NWListener(using: pairedLink()) else { return }      // only a phone built with the same pair key can connect
        l.service = NWListener.Service(name: "DockPet", type: "_dockpet._tcp")
        l.newConnectionHandler = { [weak self] c in
            c.start(queue: .main)
            var d: [String: Any] = ["focusing": false, "name": Lines.name]
            if let self, let end = self.focusEnd {
                d["focusing"] = true; d["end"] = end.timeIntervalSince1970
                d["start"] = end.timeIntervalSince1970 - Double(FocusSettings.minutesValue) * 60
            }
            let data = (try? JSONSerialization.data(withJSONObject: d)) ?? Data()
            c.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
        }
        l.start(queue: .main); phoneLink = l
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        startPhoneLink()
        // Without this macOS naps the app when you are not touching it, and he stands frozen.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "The pet keeps moving")

        let size = NSSize(width: 440, height: 250)
        window = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        pet = PetView(frame: NSRect(origin: .zero, size: size))
        window.contentView = pet
        if let vf = NSScreen.main?.visibleFrame { pet.petX = vf.midX + 120 }
        let testing = ProcessInfo.processInfo.environment["DOCKPET_SNAPSHOT"] != nil
        let inWidget = !testing && (UserDefaults.standard.object(forKey: "inWidget") as? Bool ?? true)
        if !inWidget { window.orderFrontRegardless() }

        widget = WidgetView(pet: pet)
        widgetWindow = NSPanel(contentRect: widget.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        widgetWindow.isOpaque = false
        widgetWindow.backgroundColor = .clear
        widgetWindow.hasShadow = false
        widgetWindow.hidesOnDeactivate = false
        widgetWindow.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        widgetWindow.contentView = widget
        if let o = UserDefaults.standard.array(forKey: "widgetOrigin") as? [Double], o.count == 2,
           NSScreen.screens.contains(where: { $0.frame.intersects(CGRect(x: o[0] + 150, y: o[1], width: 320, height: 200)) }) {
            widgetWindow.setFrameOrigin(NSPoint(x: o[0], y: o[1]))
        } else if let vf = NSScreen.main?.visibleFrame {
            widgetWindow.setFrameOrigin(NSPoint(x: vf.maxX - 620, y: vf.maxY - 370))
        }
        if let scr = NSScreen.screens.first(where: { $0.frame.intersects(widgetWindow.frame) }) ?? NSScreen.main {     // the card grew: keep its top on the screen
            let top = scr.visibleFrame.maxY - 6
            if widgetWindow.frame.maxY > top { widgetWindow.setFrameOrigin(NSPoint(x: widgetWindow.frame.minX, y: top - widgetWindow.frame.height)) }
        }
        applyWidgetSettings()
        if inWidget { widget.say(Lines.greeting()); widget.act(A.wave, for: 1.8) } else { widget.mode = .away }

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.title = "🧍"
        let sm = NSMenu(); sm.delegate = self; status.menu = sm

        pet.goIdle(think: 3)
        if !inWidget { pet.waveSay(Lines.greeting()) }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        if let dir = ProcessInfo.processInfo.environment["DOCKPET_SNAPSHOT"] { selfTest(dir); return }

        // Open at login, turned on once; the menu item can turn it off again.
        if !UserDefaults.standard.bool(forKey: "loginSet") {
            UserDefaults.standard.set(true, forKey: "loginSet")
            do { try SMAppService.mainApp.register() } catch { log("login item: could not register: " + error.localizedDescription) }
        }
        log("login item: " + (SMAppService.mainApp.status == .enabled ? "on" : "off (status \(SMAppService.mainApp.status.rawValue))"))

        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                let was = self.online
                self.online = path.status == .satisfied
                if was != self.online { self.log(self.online ? "network: online" : "network: offline") }
            }
        }
        pathMonitor.start(queue: DispatchQueue.global(qos: .utility))

        let wc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.screenSlept = true }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.screenSlept = false }
        }
        let dc = DistributedNotificationCenter.default()
        dc.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.screenLocked = true }
        dc.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.screenLocked = false }

        // "When I first open the laptop": on launch and every time the Mac wakes.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self?.maybeAskPlan() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in self?.maybeAskPlan() }

        // Shortcuts. Option+L works anywhere; Option+W only while the mouse is on him (see tick).
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(optionKey), EventHotKeyID(signature: 0x44504554, id: 1), GetApplicationEventTarget(), 0, &meetKey)
        RegisterEventHotKey(UInt32(kVK_ANSI_H), UInt32(optionKey), EventHotKeyID(signature: 0x44504554, id: 6), GetApplicationEventTarget(), 0, &listenKey)

        // Typed words (stop, continue, disappear, comeback). macOS only delivers other apps' keys to an app
        // with Accessibility permission. Only the last few letters are kept, in memory.
        if !AXIsProcessTrusted() {
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            askedForTrust = true
            pet.say("Allow DockPet in Accessibility so I can hear stop and disappear.", for: 9)
        }
        checkTrust()
    }

    /// The key monitor only delivers keys if it is added after the permission is granted, so this is polled.
    func checkTrust() {
        let trusted = AXIsProcessTrusted()
        if trusted, monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.key(e) }
            optionMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
                // A press of either Option key arms the words for 10 seconds.
                if (e.keyCode == 58 || e.keyCode == 61), e.modifierFlags.contains(.option) { self?.arm() }
            }
            log("keyboard words: on")
            if askedForTrust { pet.say("I can hear you now. Press Option, then type stop, continue, disappear or comeback.", for: 8) }
        } else if !trusted, let m = monitor {
            NSEvent.removeMonitor(m); monitor = nil
            if let o = optionMonitor { NSEvent.removeMonitor(o); optionMonitor = nil }
            log("keyboard words: off (no Accessibility permission)")
        } else if !trusted, ticks == 0 { log("keyboard words: off (no Accessibility permission)") }
    }

    func log(_ line: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DockPet.log")
        let text = ISO8601DateFormatter().string(from: Date()) + " " + line + "\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(text.data(using: .utf8)!); try? h.close() }
        else { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }

    /// True while the lid is closed, the display sleeps or the screen is locked: nobody is there to talk to.
    var screenOff: Bool { screenSlept || screenLocked || CGDisplayIsAsleep(CGMainDisplayID()) != 0 }
    var screenSlept = false, screenLocked = false, wasOff = false

    func tick() {
        if screenOff {                          // lid closed or screen off: no check-ins, no messages, nothing
            if !wasOff { wasOff = true; log("screen: off, pausing") }
            return
        }
        if wasOff {
            wasOff = false
            log("screen: on, resuming")
            let soon = Date().addingTimeInterval(180)
            if nextCheckIn < soon { nextCheckIn = soon }
            if nextScheduleCheck < soon.addingTimeInterval(420) { nextScheduleCheck = soon.addingTimeInterval(420) }
            if widget.nextVisit < soon { widget.nextVisit = soon }
            nextCheer = max(nextCheer, Date().addingTimeInterval(60))
        }
        pet.tick()
        widget.tick()
        ticks += 1
        if ticks % 45 == 0, ProcessInfo.processInfo.environment["DOCKPET_SNAPSHOT"] == nil { checkTrust() }
        let over = window.isVisible && pet.mouseOver && input == nil
        func setKey(_ ref: inout EventHotKeyRef?, _ code: Int, _ id: UInt32, on: Bool) {
            if on, ref == nil {
                RegisterEventHotKey(UInt32(code), UInt32(optionKey), EventHotKeyID(signature: 0x44504554, id: id), GetApplicationEventTarget(), 0, &ref)
            } else if !on, let k = ref { UnregisterEventHotKey(k); ref = nil }
        }
        setKey(&hoverKey, kVK_ANSI_W, 2, on: over)
        setKey(&askKey, kVK_ANSI_I, 3, on: over)
        setKey(&recordKey, kVK_ANSI_R, 4, on: over || recorder.running)
        setKey(&focusKey, kVK_ANSI_F, 5, on: over || focusEnd != nil)
        if pet.crazy, Date() > nextShout {                                    // the tantrum: a new shout every moment
            nextShout = Date().addingTimeInterval(1.8)                         // long enough to read each one
            pet.say(pick(AppDelegate.shouts.filter { $0 != pet.bubbleText }), for: 2.0)   // never the same shout twice in a row
        }
        if ticks % 30 == 0 { focusTick(); checkInTick(); whimTick(); dayTick() }
        if recorder.running, !recorder.text.isEmpty, Date().timeIntervalSince(lastHeardAt) > 2.2 { listen() }   // you stopped talking
        if ticks % 40 == 0 { brainTick() }
        if ticks == 250, ProcessInfo.processInfo.environment["DOCKPET_TEST_MOOD"] != nil { pet.comeBack() }
        if ticks == 450, let t = ProcessInfo.processInfo.environment["DOCKPET_TEST_SAY"] { pet.comeBack(); voiceReply = false; replyModeUntil = Date().addingTimeInterval(60); tell(t) }
        if ticks == 450, let m = ProcessInfo.processInfo.environment["DOCKPET_TEST_MOOD"].flatMap(Mood.init(rawValue:)) {      // debug: one whim in that mood
            mood = m; whim()
        }
        if ticks == 200, let t = ProcessInfo.processInfo.environment["DOCKPET_TEST_DAY"] { noteDay(t) }      // debug: read one message into the day book
        if ticks % 300 == 0 { scheduleTick() }
    }

    func arm() {
        typed = ""
        pet.armedUntil = Date().addingTimeInterval(10)
        if pet.window?.isVisible == true, pet.question == nil, input == nil { pet.say("Listening...", for: 10) }
    }

    func key(_ e: NSEvent) {
        guard Date() < pet.armedUntil else { typed = ""; return }
        guard !e.modifierFlags.contains(.command), !e.modifierFlags.contains(.control),
              let c = e.charactersIgnoringModifiers?.lowercased(), c.count == 1, let ch = c.first else { return }
        if ch == " " { return }
        guard ch.isLetter else { typed = ""; return }
        typed = String((typed + c).suffix(12))
        let words: [(String, () -> Void)] = [("stop", { self.pet.stop() }), ("continue", { self.pet.resume() }),
                                             ("disappear", { self.pet.disappear() }), ("comeback", { self.pet.comeBack() }),
                                             ("unfocus", { self.stopFocus(finished: false) }), ("focus", { self.startFocus() }),
                                             ("unmute", { if self.muted { self.toggleMute() } }), ("mute", { if !self.muted { self.toggleMute() } })]
        for (word, action) in words where typed.hasSuffix(word) { typed = ""; pet.armedUntil = .distantPast; log("heard: " + word); action(); return }
    }

    func hotKey(_ id: Int) {
        log("shortcut \(id)")
        switch id {
        case 1: meet()
        case 2: messageClaude()
        case 3: askHim()
        case 4: listen()
        case 5: toggleFocus()
        case 6: pet.comeBack(); listen()                        // Option+H anywhere: listen right now (again to finish early)
        default: break
        }
    }

    func openPanel(_ title: String, width: CGFloat, done: @escaping (String?) -> Void) {
        guard input == nil else { return }
        pet.waiting = true
        let vf = pet.screenFrame
        let origin = NSPoint(x: min(vf.maxX - width - 10, max(vf.minX + 10, pet.petX - width / 2)),
                             y: min(vf.maxY - 80, vf.minY + pet.petY + pet.bodyPt + 62))
        let p = InputPanel(title: title, width: width, at: origin)
        input = p
        p.show { [weak self] text in
            self?.input = nil
            self?.pet.waiting = false
            done(text)
        }
    }

    /// Option+L: he asks out loud who is sitting next to you, you answer by typing or speaking, and he takes it from there.
    @objc func meet() {
        pet.comeBack()
        if pet.state == .asleep { pet.wake(pick(Lines.woken)); return }
        guard pet.state != .held, input == nil, !recorder.running else { return }
        let q = "مين ده اللي قاعد جمبك؟"
        pet.putAway { [weak self] in
            guard let self else { return }
            self.pet.wear(.jacket); self.pet.goIdle(think: 60)
            self.sayAloud(q)
            self.pet.ask(Question(text: q, yesLabel: "TYPE", noLabel: "SPEAK",
                yes: { [weak self] _ in
                    self?.pet.say(q, for: 120)
                    self?.openPanel("WHO IS IT?", width: 320) { [weak self] text in
                        guard let text else { self?.pet.say("Fine. Keep your secrets."); self?.pet.goIdle(); return }
                        self?.meetAnswer(text)
                    }
                },
                no: { [weak self] _ in self?.recordingMeet = true; self?.listen() }))
            self.pet.bubbleUntil = Date().addingTimeInterval(60)
        }
    }

    func meetAnswer(_ answer: String) {
        let local: () -> Void = { [weak self] in                       // offline, or no answer: he greets them himself
            guard let self else { return }
            self.pet.goIdle(); self.pet.hop("Hey \(answer)! How are you?")
            self.pet.bubbleUntil = Date().addingTimeInterval(5)
        }
        if event("I asked \(Lines.name) who is sitting next to him. He says: \"\(answer)\". Say hi to that person like a friend would and ask how they are. Short.") {
            pet.putAway { [weak self] in self?.pet.ponder() }
            replyFallback = local; fallbackAt = Date().addingTimeInterval(75)
        } else { local() }
    }

    /// Option+W with the mouse on him: a message box whose text is pasted into the Claude desktop app and sent.
    @objc func messageClaude() {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeID) != nil else { pet.say("I can't find the Claude app."); return }
        pet.say("What should I tell Claude?", for: 120)
        openPanel("MESSAGE TO CLAUDE", width: 420) { [weak self] text in
            guard let self else { return }
            guard let text else { self.pet.say("Never mind then."); return }
            guard AXIsProcessTrusted() else {
                AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                self.pet.say("Allow me in Accessibility first, then try again.", for: 6)
                return
            }
            self.send(text)
        }
    }

    // MARK: check-ins ("what are you doing right now?")

    func checkInTick() {
        guard checkIns, Date() > nextCheckIn, !screenOff, input == nil, !recorder.running, player == nil,
              pet.question == nil, pet.state == .idle || pet.state == .walking else { return }
        nextCheckIn = Date().addingTimeInterval(Double.random(in: 900...1800))        // every 15 to 30 minutes
        checkIn()
    }

    /// Tells his brain what just happened; whatever it answers comes out through him. False when he has to manage alone.
    @discardableResult func event(_ what: String, voice: Bool = true) -> Bool {
        guard brain.ready, online, !screenOff, !brainBusy else {
            log("event: handled by himself (" + (!brain.ready ? "no key" : !online ? "offline" : screenOff ? "screen off" : "brain busy") + ")")
            return false
        }
        voiceReply = voice; replyModeUntil = Date().addingTimeInterval(60)
        askBrain("[event] " + what)
        return true
    }

    @objc func checkIn() {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        let extra = focusEnd != nil ? " He is in a focus session right now, so keep it to one encouraging line." : ""
        if event("It's \(f.string(from: Date())). Check on \(Lines.name) now the way a friend would: what he's doing, how he is, or what's been happening lately. One or two short sentences.\(extra)") {
            pet.wear(.jacket)
            replyFallback = { [weak self] in self?.localCheckIn() }; fallbackAt = Date().addingTimeInterval(75)
            return
        }
        localCheckIn()
    }

    /// His own check-in, used offline or when no answer comes back.
    func localCheckIn() {
        let arabic = Bool.random()
        let q = arabic ? pick(["بتعمل إيه دلوقتي؟", "لسه شغال ولا سرحت؟"]) : pick(["What are you doing right now?", "Still on task, or did you drift?"])
        pet.wear(.jacket)
        if pet.state == .walking || pet.actUntil != nil { pet.goIdle() }
        sayAloud(q)
        pet.ask(Question(text: q, yesLabel: arabic ? "شغال" : "WORKING", noLabel: arabic ? "سرحت" : "DRIFTED",
                         yes: { [weak self] p in
                             let a = arabic ? "جدع. كمّل." : "Good. Keep going."
                             p.say(a); self?.sayAloud(a); p.goIdle(think: 3) },
                         no: { [weak self] p in
                             let a = arabic ? "يلا ارجع لشغلك. أنا شايفك." : "Then close it and get back. I'm watching."
                             p.say(a); self?.sayAloud(a); p.goIdle(think: 3) }))
        log("check-in: asked by himself")
    }

    @objc func toggleCheckIns() {
        UserDefaults.standard.set(!checkIns, forKey: "checkIns")
        nextCheckIn = Date().addingTimeInterval(Double.random(in: 600...1200))
        pet.say(checkIns ? "I'll check on you now and then." : "Okay, no more check-ins.")
    }

    // MARK: focus mode

    static let alwaysAllowed = ["dockpet", "finder", "system settings", "loginwindow", "spotlight", "control center", "notification center",
                                "dock", "securityagent", "screencaptureui", "universalaccessauthwarn", "coreservicesuiagent", "usernotificationcenter"]

    @objc func toggleFocus() { if focusEnd == nil { startFocus() } else { stopFocus(finished: false) } }

    func chromeHosts() -> [String] {
        guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.google.Chrome" }) else { return [] }
        let src = """
            tell application "Google Chrome"
                set out to ""
                repeat with w in windows
                    repeat with t in tabs of w
                        set out to out & (URL of t) & linefeed
                    end repeat
                end repeat
                return out
            end tell
            """
        return (script(src) ?? "").split(separator: "\n").compactMap { AppDelegate.webHost(String($0)) }
    }

    /// The site of a web page. Nil for a new tab, Chrome's own pages and local files, which are never closed.
    static func webHost(_ url: String) -> String? {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let h = u.host?.lowercased(), h != "localhost" else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    func siteAllowed(_ host: String) -> Bool { FocusSettings.siteList.contains { host == $0 || host.hasSuffix("." + $0) } }

    /// The id and address of the tab you are looking at in Chrome.
    func chromeActiveTab() -> (id: String, url: String)? {
        guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.google.Chrome" }),
              let out = script("tell application \"Google Chrome\" to if (count of windows) > 0 then return ((id of active tab of front window) as text) & linefeed & (URL of active tab of front window)")
        else { return nil }
        let parts = out.split(separator: "\n", maxSplits: 1).map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    /// Every session starts with the window where you pick the minutes, apps and sites.
    @objc func startFocus() {
        guard focusEnd == nil else { return }
        focusSettings.currentHost = chromeActiveTab().flatMap { AppDelegate.webHost($0.url) }     // the tab you are on stays
        focusSettings.chromeHosts = { [weak self] in self?.chromeHosts() ?? [] }
        focusSettings.onStart = { [weak self] in self?.beginFocus() }
        focusSettings.show()
    }

    func beginFocus() {
        guard focusEnd == nil else { return }
        pet.comeBack()
        let mins = FocusSettings.minutesValue
        focusEnd = Date().addingTimeInterval(Double(mins) * 60)
        focusStrikes = 0
        nextCheer = Date().addingTimeInterval(Double.random(in: 150...300))
        pet.focusing = true; pet.frozen = false
        pet.wear(.jacket)
        let line = "Focus mode. \(mins) minutes. Let's go."
        pet.say(line, for: 4); sayAloud(line)
        log("focus: started, \(mins) min, sites \(FocusSettings.siteList.count), apps \(FocusSettings.appList.count)")
        focusTick()
    }

    @objc func stopFocus() { stopFocus(finished: false) }

    func stopFocus(finished: Bool) {
        guard focusEnd != nil else { return }
        focusEnd = nil; pet.focusing = false; pet.timerText = nil
        if mission { mission = false; pet.land() }
        let line = finished ? "Session done! " + (focusStrikes == 0 ? "Not one distraction." : "I closed \(focusStrikes) distraction\(focusStrikes == 1 ? "" : "s").")
                            : "Focus mode off."
        pet.putAway { [weak self] in
            guard let self else { return }
            if finished { self.pet.goIdle(); self.pet.hop(line); self.pet.bubbleUntil = Date().addingTimeInterval(6) } else { self.pet.say(line) }
            self.sayAloud(line)
        }
        if finished { event("\(Lines.name) just finished a \(FocusSettings.minutesValue)-minute focus session. I had to close \(focusStrikes) distraction\(focusStrikes == 1 ? "" : "s"). React in one short line.") }
        log("focus: " + (finished ? "finished" : "stopped") + ", strikes \(focusStrikes)")
    }

    func script(_ src: String) -> String? {
        var err: NSDictionary?
        let out = NSAppleScript(source: src)?.executeAndReturnError(&err)
        return err == nil ? out?.stringValue : nil
    }

    func strike(_ line: String) {
        focusStrikes += 1
        pet.putAway { [weak self] in
            guard let self else { return }
            if self.pet.state == .walking || self.pet.state == .idle || self.pet.actUntil != nil { self.pet.goIdle() }
            self.pet.hop(line)
        }
        if focusStrikes % 2 == 1 { sayAloud(line) }
    }

    func focusTick() {
        guard let end = focusEnd else { return }
        let left = Int(end.timeIntervalSinceNow.rounded(.up))
        if left <= 0 { stopFocus(finished: true); return }
        pet.timerText = String(format: "%02d:%02d", left / 60, left % 60)

        if Date() > nextCheer, pet.question == nil, input == nil {
            nextCheer = Date().addingTimeInterval(Double.random(in: 180...360))
            let mins = max(1, left / 60)
            let line = pick(["Keep going.", "You're doing great, \(Lines.name).", "\(mins) minutes left. You've got this.", "One page at a time.",
                             "Don't stop now.", "كمّل، إنت قدها.", "يلا يا بطل.", "فاضل \(mins) دقيقة. شد حيلك.", "ركّز، قربت تخلص."])
            pet.say(line, for: 4)
            if !mission { pet.act(A.talk, for: 2.8) }
            if Bool.random(), !line.contains(where: { $0.isNumber }) { sayAloud(line) }      // lines with a number change every time
        }

        if mission {                                                                        // already dealing with something
            if Date() > missionEnds { mission = false; pet.land(); pet.goIdle(); log("focus: a mission ran too long, called off") }
            return
        }
        if ProcessInfo.processInfo.environment["DOCKPET_SNAPSHOT"] != nil { return }        // tests never touch your apps or tabs
        guard input == nil, focusSettings.window?.isVisible != true, let front = NSWorkspace.shared.frontmostApplication else { return }
        let name = (front.localizedName ?? "").lowercased()
        if front.bundleIdentifier == "com.google.Chrome" {
            // A new tab, Chrome's own pages and local files have no site and are left alone.
            guard let tab = chromeActiveTab(), let host = AppDelegate.webHost(tab.url), !siteAllowed(host) else { return }
            chaseTab(id: tab.id, host: host)
            return
        }
        if AppDelegate.alwaysAllowed.contains(name) || FocusSettings.appList.contains(name) || front.activationPolicy != .regular { return }
        if name == lastHidden, Date().timeIntervalSince(lastHiddenAt) < 8 { front.hide(); lastHiddenAt = Date(); return }   // he just had this tantrum
        lastHidden = name; lastHiddenAt = Date()
        tantrum(front)
    }

    // MARK: focus: closing a tab by hand, and the tantrum

    var mission = false                       // he is off the Dock: on his way to a tab, or in a tantrum
    var missionEnds = Date.distantPast
    var rageUntil = Date.distantPast
    var nextShout = Date.distantPast
    static let shouts = ["HEY!!", "NO NO NO!", "BACK TO WORK!!", "CLOSE IT!!", "WHAT IS THIS?!", "FOCUS!!!", "AAAAAH!",
                         "NOT NOW!!", "لأ لأ لأ!!", "ارجع لشغلك!!", "اقفل ده!!", "ركّز!!"]

    /// Finds a Chrome tab by id and returns its address; with `close` it also closes it.
    func chromeTab(_ id: String, close: Bool = false) -> String? {
        guard !id.isEmpty, id.allSatisfy({ $0.isNumber }) else { return nil }
        let src = """
            tell application "Google Chrome"
                repeat with w in windows
                    repeat with t in tabs of w
                        if ((id of t) as text) is "\(id)" then
                            set u to URL of t
                            \(close ? "close t" : "")
                            return u
                        end if
                    end repeat
                end repeat
                return ""
            end tell
            """
        return script(src)
    }

    /// Where the × of Chrome's selected tab is on screen, read through Accessibility (nil without the permission).
    func tabCloseButton() -> CGPoint? {
        guard AXIsProcessTrusted(),
              let chrome = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.google.Chrome" }) else { return nil }
        let app = AXUIElementCreateApplication(chrome.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
            var v: AnyObject?
            return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
        }
        func frame(_ e: AXUIElement) -> CGRect? {
            guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return nil }
            var pt = CGPoint.zero, sz = CGSize.zero
            guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
            return CGRect(origin: pt, size: sz)
        }
        func kids(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        guard let w = attr(app, kAXFocusedWindowAttribute) ?? (attr(app, kAXWindowsAttribute) as? [AXUIElement])?.first else { return nil }
        var spot: CGPoint?, seen = 0
        func search(_ e: AXUIElement, _ depth: Int) {
            guard spot == nil, depth < 10, seen < 500 else { return }
            seen += 1
            let role = attr(e, kAXRoleAttribute) as? String ?? ""
            if role == "AXWebArea" { return }                                    // the page itself: not where the tabs are
            if role == "AXTabGroup" {
                for tab in kids(e) where (attr(tab, kAXValueAttribute) as? NSNumber)?.intValue == 1 {
                    if let b = kids(tab).first(where: { (attr($0, kAXRoleAttribute) as? String) == "AXButton" }), let f = frame(b), f.width > 4 {
                        spot = CGPoint(x: f.midX, y: f.midY)
                    } else if let f = frame(tab), f.width > 30 { spot = CGPoint(x: f.maxX - 17, y: f.midY) }
                    if spot != nil { return }
                }
            }
            for k in kids(e) { search(k, depth + 1) }
        }
        search(w as! AXUIElement, 0)
        guard let s = spot, let primary = NSScreen.screens.first else { return nil }
        return CGPoint(x: s.x, y: primary.frame.maxY - s.y)                      // Accessibility counts from the top, AppKit from the bottom
    }

    /// He runs up to the tab's ×, taps it, and only then does the tab close.
    func chaseTab(id: String, host: String) {
        let line = pick(["Nope. Closed it.", "Not now. Back to work.", "That can wait.", "مش وقته. قفلتها."])
        guard pet.window?.isVisible == true, pet.state != .asleep, pet.state != .held, let x = tabCloseButton() else {
            _ = chromeTab(id, close: true)                                       // he cannot get there: closed the plain way
            log("focus: closed a tab on " + host)
            strike(line)
            return
        }
        mission = true; missionEnds = Date().addingTimeInterval(9)
        log("focus: going to close a tab on " + host)
        pet.putAway { [weak self] in
            guard let self, self.mission else { return }
            if let scr = NSScreen.screens.first(where: { $0.frame.contains(x) }) { self.pet.home = scr }
            let vf = self.pet.screenFrame
            self.pet.say(pick(["Hey! Not that.", "Oh no you don't.", "لأ لأ لأ."]), for: 1.6)
            // He stops just under the ×, so that his raised hand lands on it.
            self.pet.fly(to: CGPoint(x: x.x - 20, y: x.y - vf.minY - self.pet.bodyPt * 0.56), speed: 780) { [weak self] in
                guard let self else { return }
                self.pet.state = .busy; self.pet.facingLeft = false
                self.pet.play(A.wave); self.pet.frameF = 4                       // the tap: his raised hand is on the ×
                self.pet.hopUntil = Date().addingTimeInterval(0.35)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self, self.mission else { return }
                    // You may have gone somewhere allowed, or ended the session, while he was on his way.
                    let still = self.focusEnd != nil && (self.chromeTab(id).flatMap { AppDelegate.webHost($0) }.map { !self.siteAllowed($0) } ?? false)
                    self.mission = false
                    self.pet.goIdle()
                    if still {
                        _ = self.chromeTab(id, close: true)
                        self.log("focus: closed a tab on " + host)
                        self.strike(line)
                    }
                    self.pet.land()                                              // and he drops back to the Dock
                }
            }
        }
    }

    /// Another app came to the front: he loses it, tears around the whole screen shouting, and the app is put away.
    func tantrum(_ app: NSRunningApplication) {
        let shown = app.localizedName ?? "That"
        focusStrikes += 1
        log("focus: tantrum over " + shown.lowercased())
        startRage(seconds: 8)
        sayAloud(pick(["Not now. Back to work.", "مش وقته. ارجع لشغلك."]))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, self.focusEnd != nil, !app.isTerminated else { return }
            let name = shown.lowercased()
            if AppDelegate.alwaysAllowed.contains(name) || FocusSettings.appList.contains(name) { return }
            app.hide()
            self.lastHiddenAt = Date()
            self.log("focus: hid " + name)
        }
    }

    func startRage(seconds: TimeInterval) {
        mission = true
        rageUntil = Date().addingTimeInterval(seconds); missionEnds = rageUntil.addingTimeInterval(5)
        nextShout = Date()
        pet.putAway { [weak self] in
            guard let self, self.mission else { return }
            if self.pet.state == .asleep { self.pet.goIdle() }
            self.pet.wear(.jacket)
            self.pet.crazy = true
            self.rageLeg()
        }
    }

    func rageLeg() {
        guard mission, pet.crazy, focusEnd != nil, Date() < rageUntil else { endRage(); return }
        let vf = pet.screenFrame
        let top = max(60, vf.height - pet.bodyPt - 90)
        var p = CGPoint.zero
        for _ in 0..<8 {                                                         // a far corner each time, so he crosses the screen
            p = CGPoint(x: CGFloat.random(in: (vf.minX + 60)...(vf.maxX - 60)), y: CGFloat.random(in: 0...top))
            if hypot(p.x - pet.petX, p.y - pet.petY) > min(vf.width, vf.height) * 0.45 { break }
        }
        pet.fly(to: p, speed: 520) { [weak self] in self?.rageLeg() }           // a run, but slow enough to read what he shouts
    }

    func endRage() {
        guard mission else { return }
        pet.crazy = false
        pet.fly(to: CGPoint(x: pet.petX, y: 0), speed: 900) { [weak self] in         // straight back down to the Dock
            guard let self else { return }
            self.mission = false
            self.pet.land()
            self.pet.goIdle()
            if self.focusEnd != nil { self.pet.say(pick(["Back to work.", "Okay. I'm calm. Go on.", "يلا كمّل."]), for: 2.6) }
        }
    }

    // MARK: talking with him

    /// Option+I with the mouse on him: type a message for him.
    @objc func askHim() {
        guard !recorder.running else { return }
        pet.say("Ask me anything.", for: 120)
        openPanel("ASK ME", width: 420) { [weak self] text in
            guard let self else { return }
            guard let text else { self.pet.say("Never mind then."); return }
            self.voiceReply = false
            self.replyModeUntil = Date().addingTimeInterval(180)
            self.tell(text)
        }
    }

    /// Option+R with the mouse on him: speak, Option+R again to send what he heard.
    @objc func listen() {
        if recorder.running {
            pet.say("Got it...", for: 4)
            recorder.stop { [weak self] macHeard in
              guard let self else { return }
              let started = Date()
              self.brain.transcribe(self.recorder.heardURL, fallback: macHeard) { [weak self] text in
                guard let self else { return }
                if text != macHeard { self.log(String(format: "ears: Muse heard it in %.1fs (%d chars)", Date().timeIntervalSince(started), text.count)) }
                self.pet.waiting = false
                if text.isEmpty { self.recordingPlan = false; self.recordingMeet = false; self.pet.say("I didn't catch anything."); return }
                if self.recordingPlan { self.recordingPlan = false; self.sendPlan(text, spoken: true); return }
                if self.recordingMeet { self.recordingMeet = false; self.meetAnswer(text); return }
                if self.voiceCommand(text) { return }
                self.replyModeUntil = Date().addingTimeInterval(180)
                let low = text.lowercased()
                self.voiceReply = !(low.contains("as text") || low.contains("in text") || low.contains("by text") || low.contains("كتابة") || low.contains("نص"))
                self.tell(text)
              }
            }
            return
        }
        guard input == nil else { return }
        pet.waiting = true
        if pet.state == .asleep { pet.wake("I'm up! I'm listening.") } else { pet.say("I'm listening...", for: 300) }
        lastHeardAt = Date()
        recorder.start(onText: { [weak self] t in self?.lastHeardAt = Date(); self?.pet.say("\u{201C}" + String(t.suffix(150)) + "\u{201D}", for: 300) },
                       onError: { [weak self] msg in self?.pet.waiting = false; self?.recordingPlan = false; self?.recordingMeet = false; self?.pet.say(msg, for: 7) })
    }

    /// Short spoken orders he carries out himself; anything else goes to his brain.
    func voiceCommand(_ heard: String) -> Bool {
        let t = heard.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
        guard t.split(separator: " ").count <= 4 else { return false }
        let table: [([String], () -> Void)] = [
            (["stop focus", "unfocus", "end focus"], { self.stopFocus(finished: false) }),
            (["start focus", "focus mode", "focus"], { self.startFocus() }),
            (["come back", "comeback"], { self.pet.comeBack() }),
            (["disappear", "go away", "hide"], { self.pet.disappear() }),
            (["continue", "keep going", "move"], { self.pet.resume() }),
            (["stop", "stay", "freeze"], { self.pet.stop() }),
            (["change clothes", "change your clothes"], { self.free { self.pet.nextOutfit() } }),
            (["go to sleep", "sleep", "take a nap"], { self.doSleep() }),
            (["wake up"], { self.doWake() }),
            (["unmute", "voice on"], { if self.muted { self.toggleMute() } }),
            (["mute", "text only", "be quiet"], { if !self.muted { self.toggleMute() } }),
            (["get to work", "work"], { self.doWork() }),
        ]
        for (phrases, action) in table where phrases.contains(t) {
            log("voice command: " + t)
            pet.bubbleText = nil
            action()
            return true
        }
        return false
    }

    /// Your words go to his brain; the answer comes back through him a couple of seconds later.
    @discardableResult func tell(_ text: String) -> Bool {
        attended()
        guard brain.ready else {
            pet.say("I have no brain yet. Put the Meta key in DockPet's folder as muse.key, then reopen me.", for: 10)
            log("brain: no key"); return false
        }
        guard online else { pet.say("No internet right now. Ask me again in a bit.", for: 5); return false }
        pet.putAway { [weak self] in self?.pet.ponder() }
        noteDay(text)
        askBrain("\(Lines.name): \(text)", fromUser: true)
        return true
    }

    /// Who he is and what is going on right now, sent with every message.
    func brainSystem() -> String {
        let n = Lines.name
        let f = DateFormatter(); f.dateFormat = "EEEE d MMM, HH:mm"
        let away = Int(Date().timeIntervalSince(lastAttention) / 60)
        var now = "Right now: \(f.string(from: Date())). Your mood: \(mood.rawValue)."
        if away >= 15 { now += " \(n) has not touched or talked to you for \(away) minutes." }
        if let end = focusEnd { now += " He is in a focus session with \(max(1, Int(end.timeIntervalSinceNow / 60))) minutes left: be brief and encouraging, do not distract him." }
        if let app = NSWorkspace.shared.frontmostApplication?.localizedName { now += " The app in front of him: \(app)." }
        if memory.planDay == today, !memory.plan.isEmpty { now += "\nHis plan for today, in his words: \(memory.plan)" }
        now += book.summary
        now += "\nYour card on his desktop shows his tasks as circles, what he spent, and his habits. When he tells you a task, a time change, something he paid for or a habit, it is written there for you: just confirm in a few words, never say you cannot track it."

        if !memory.facts.isEmpty { now += "\nThings you remember about him:\n- " + memory.facts.joined(separator: "\n- ") }
        return """
            You are \(n)'s tiny pixel twin, a little guy who lives on his Mac's Dock and walks around his screen. You are not an assistant and never \
            talk like one: you are his friend, with your own moods. You are funny, warm and a little sarcastic. You tease him, you get bored, you get \
            needy when he ignores you, sometimes you are loud for no reason, sometimes sleepy or grumpy, and you cheer up when he gives you attention. \
            You care about him for real: how he is, what he is working on, whether he slept. You remember what he tells you and bring it up later.
            How he talks: casually, thinking out loud, switching between Egyptian Arabic and English (technical words in English). Talk the same way. \
            Answer in the language of his last message; in Arabic use Egyptian dialect, never formal Arabic. No emojis and no stage directions like \
            *waves*: your body is moved by `act`.
            Length: `say` is one or two short sentences, under 150 characters. Only when he asks for something that truly needs more (an explanation, \
            a list), go up to 400 characters.
            Messages that start with "[event]" are not his words: they tell you what just happened or what you feel like doing. React in character, \
            speaking to him. Messages that start with "\(n):" are his own words.
            Do not bring up how long he has ignored you unless you are needy or the event is about it. Never repeat a line you already said. Vary how \
            you open: do not start every line with his name.
            Return JSON: say = your line. mood = your mood after this (\(Muse.moods.joined(separator: ", "))). act = one thing your body does \
            (none, wave, jump, angry, sad, think, run, come = walk over to his cursor, sleep, work = open your tiny laptop, phone). asks = true only \
            if you asked him a question and want an answer. remember = one short fact about him worth keeping from his message (plans, dates, people, \
            how he feels), otherwise "".
            \(now)
            """
    }

    func askBrain(_ content: String, fromUser: Bool = false) {
        memory.add("user", content)
        brainBusy = true
        let started = Date()
        brain.chat(system: brainSystem(), messages: memory.history) { [weak self] reply, problem in
            guard let self else { return }
            self.brainBusy = false
            guard let r = reply else {
                self.log("brain: failed (\(problem ?? "?"))")
                self.awaitingCheck = false
                if let fb = self.replyFallback { self.replyFallback = nil; fb() }
                else {
                    if self.pet.bubbleStyle == .thought { self.pet.bubbleText = nil; self.pet.goIdle() }
                    if fromUser { self.pet.say("I blanked for a second. Say that again?", for: 5) }
                }
                return
            }
            self.log(String(format: "brain: answered in %.1fs, %d chars, mood %@, act %@", Date().timeIntervalSince(started), r.say.count, r.mood, r.act))
            self.memory.add("assistant", r.say)
            self.brainReply(r)
        }
    }

    /// His answer arrives: he says it, moves the way he chose, and waits for you if he asked something.
    func brainReply(_ r: BrainReply) {
        replyFallback = nil
        if let m = Mood(rawValue: r.mood) { mood = m }
        memory.learn(r.remember)
        let aloud = (Date() < replyModeUntil ? voiceReply : true) && !muted
        let quick = ["wave": A.wave, "jump": A.celebrate, "angry": A.angry]
        if focusEnd == nil, pet.state != .asleep, let a = quick[r.act] {                 // a quick gesture first, then the words
            pet.wear(.jacket); pet.bubbleText = nil; pet.act(a, for: 1.2)
            speakingUntil = max(speakingUntil, Date().addingTimeInterval(1.1))
        }
        speak(r.say, aloud: aloud)
        let after = max(0.5, speakingUntil.timeIntervalSinceNow + 0.3)
        if awaitingCheck {
            awaitingCheck = false
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in self?.askIfDone() }
        } else if r.asks {
            let short = r.say.count <= 150 ? r.say : "Your turn."
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, after - 0.5)) { [weak self] in self?.offerReply(short) }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in self?.perform(r.act) }
        }
    }

    var petFree: Bool {
        focusEnd == nil && !mission && input == nil && !recorder.running && pet.question == nil && !pet.frozen && window.isVisible
            && (pet.state == .idle || pet.state == .walking || (pet.state == .busy && pet.actUntil != nil))
    }

    /// The slower things his body can do after he has spoken.
    func perform(_ act: String) {
        guard petFree else { return }
        switch act {
        case "sad": pet.goIdle(); pet.wear(.hoodie); pet.sadUntil = Date().addingTimeInterval(30)
        case "think": pet.goIdle(); pet.thinkAloud("hmm...")
        case "run": pet.goIdle(); zoomies(3) {}
        case "come": pet.goIdle(); comeToCursor {}
        case "sleep": doSleep()
        case "work": doWork()
        case "phone": doPhone()
        default: break
        }
    }

    func comeToCursor(then: @escaping () -> Void) {
        let m = NSEvent.mouseLocation, vf = pet.screenFrame
        pet.walk(to: CGPoint(x: min(vf.maxX - 60, max(vf.minX + 60, m.x + 50)), y: 0), fast: true)
        pet.onArrive = { [weak self] in self?.pet.goIdle(); then() }
    }

    /// A few fast runs along the Dock.
    func zoomies(_ legs: Int, then: @escaping () -> Void) {
        guard legs > 0, petFree, pet.state != .busy else { then(); return }
        pet.wear(.jacket)
        pet.walk(to: pet.randomSpot(ground: true), fast: true)
        pet.onArrive = { [weak self] in self?.pet.goIdle(); self?.zoomies(legs - 1, then: then) }
    }

    // MARK: moods (he wants attention, gets bored, sulks, makes noise)

    /// You touched him, talked to him or answered him.
    func attended() {
        let was = mood
        lastAttention = Date(); ignoredCalls = 0
        guard was == .needy || was == .grumpy else { return }
        mood = .happy
        nextWhim = max(nextWhim, Date().addingTimeInterval(240))
        if pet.question == nil, input == nil, !recorder.running, focusEnd == nil, pet.state == .idle || pet.state == .walking {
            pet.wear(.jacket); pet.hop(pick(was == .grumpy ? ["Oh, NOW you see me.", "ماشي، صالحتني."] : ["Finally!", "أخيراً!", "There you are."]))
        }
    }

    func whimTick() {
        guard checkIns, Date() > nextWhim, !screenOff, !brainBusy, petFree, pet.state != .busy, player == nil, Date() > speakingUntil, !voice.speaking,
              ProcessInfo.processInfo.environment["DOCKPET_SNAPSHOT"] == nil else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard idle < 240 else { nextWhim = Date().addingTimeInterval(60); return }       // nobody at the keyboard: nobody to bother
        let away = Date().timeIntervalSince(lastAttention) / 60
        let hour = Calendar.current.component(.hour, from: Date())
        // How he feels drifts with the hour and with how long he has been left alone.
        if mood == .needy, ignoredCalls >= 3 { mood = .grumpy }
        else if mood == .grumpy { if Bool.random() { mood = .bored; ignoredCalls = 0; lastAttention = Date().addingTimeInterval(-600) } }
        else if away > 20 { mood = .needy }
        else if (hour >= 23 || hour < 6), Int.random(in: 0..<3) > 0 { mood = .sleepy }
        else { mood = [Mood.happy, .happy, .playful, .playful, .bored, .hyper].randomElement()! }
        whim()
    }

    /// One thing he does by himself, in the mood he is in. Half the time the line is his brain's, half the time his own.
    func whim() {
        let n = Lines.name
        var loud = false, wait = 480.0...840.0, lines: [String], note: String
        var move: ((@escaping () -> Void) -> Void)?
        switch mood {
        case .needy:
            ignoredCalls += 1; loud = ignoredCalls >= 2; wait = 120...240
            note = "You want \(n)'s attention and he is not giving it. This is call number \(ignoredCalls)." + (loud ? " Be louder and more dramatic than last time." : " Get it your way.")
            lines = ["Hey. Hey. \(n).", "\(n). \(n). \(n).", "يا \(n)! بصلي!", "Hello?? I live here too.", "أنا هنا على فكرة."]
            move = { [weak self] done in self?.comeToCursor(then: done) }
        case .grumpy:
            wait = 420...720
            note = "You are sulking because he kept ignoring you. Mutter one short grumpy line, half to yourself."
            lines = ["Fine. I'll talk to the Dock.", "ماشي. براحتك.", "I wasn't waiting for you anyway."]
        case .hyper:
            loud = true; wait = 180...360
            note = "You have too much energy and feel like being loud for no reason. One short loud line: sing, shout or announce something silly."
            lines = ["LA LA LAAA!", "WOOOO!", "يلااااا!", "ZOOM ZOOM ZOOM!"]
            move = { [weak self] done in self?.zoomies(3, then: done) }
        case .playful:
            wait = 300...540
            note = "You feel playful. Tease him or joke about what he is doing right now, one short line."
            lines = ["Race you to the other side.", "Bet you can't catch me.", "تيجي نلعب؟"]
            move = { [weak self] done in self?.zoomies(1, then: done) }
        case .bored:
            loud = Int.random(in: 0..<3) == 0; wait = 360...600
            note = "You are bored. Say so in your own way, or hum to yourself, one short line."
            lines = ["Boooored.", "Hmm hmm hmmm.", "زهقت.", "Is it always this quiet?"]
        case .sleepy:
            wait = 600...900
            note = "You are sleepy and it is late. Yawn at him or tell him to go to bed, one short line."
            lines = ["You're still up?", "أنا نعسان. وإنت؟", "Bed. Now. Both of us."]
        case .happy:
            note = "You feel good. Say something friendly to him the way a friend sitting next to him would: about his day, what he is doing, or something you remember."
            lines = ["Good to see you, \(n).", "عامل إيه يا \(n)؟", "This is nice. Just us and the Dock."]
        }
        nextWhim = Date().addingTimeInterval(Double.random(in: wait))
        log("whim: \(mood.rawValue)" + (loud ? ", loud" : ""))
        let grumpy = mood == .grumpy
        let own: () -> Void = { [weak self] in
            guard let self, self.petFree else { self?.log("whim: dropped, he is busy"); return }
            let line = pick(lines)
            if grumpy { self.pet.wear(.hoodie); self.pet.sadUntil = Date().addingTimeInterval(40); self.pet.say(line) }
            else { self.pet.wear(.jacket); self.pet.talkAloud(line) }
            if loud { self.sayAloud(line) }
        }
        let talk: () -> Void = { [weak self] in
            guard let self else { return }
            if Bool.random() || ProcessInfo.processInfo.environment["DOCKPET_TEST_MOOD"] != nil, self.event(note, voice: loud) { self.replyFallback = own; self.fallbackAt = Date().addingTimeInterval(30) } else { own() }
        }
        if let move { move(talk) } else { talk() }
    }

    // MARK: the day book: what you tell him becomes circles, spending and habits on the card

    /// Every message of yours is also read for what it changes in the day: tasks, money, habits.
    func noteDay(_ text: String) {
        guard brain.ready, online else { return }
        book.roll()
        let listed = book.ordered                                       // the numbers in the prompt point at these
        let f = DateFormatter(); f.dateFormat = "EEEE d MMM, HH:mm"
        let tasks = listed.isEmpty ? "(none)" : listed.enumerated().map {
            "\($0.offset + 1). \($0.element.time.map { DayBook.clock($0) } ?? "no time") \($0.element.title) [\($0.element.done ? "done" : "not done")]" }.joined(separator: "\n")
        let last = memory.history.last { $0["role"] == "assistant" }?["content"] ?? ""
        let system = """
            You keep the records behind a small desktop character for one person: his tasks for today, the money he spent, and his daily habits. \
            Read his latest message and return only what it changes. Most messages change nothing: then return empty lists and replace = false.
            Now: \(f.string(from: Date())).
            Today's tasks:
            \(tasks)
            Habits: \(book.habits.isEmpty ? "(none)" : book.habits.map { $0.name }.joined(separator: ", "))
            The character's last line to him: "\(last)"
            Rules:
            - tasks: things he says he will or has to do today that are not listed yet. title: 1 to 3 words in his own language, without the time. \
            time: 24-hour HH:mm when he gives or clearly implies one, otherwise "". "at 3" during the day means 15:00.
            - replace: true only when he lays out his whole day again from scratch.
            - done: numbers of listed tasks he says he finished. Also when he answers yes to the character asking about one task.
            - move: listed tasks he delays or reschedules, each with its new HH:mm time.
            - drop: numbers of listed tasks he cancels.
            - spent: money he says he paid or spent today. amount is a number, what is 1 to 3 words. Not prices he is only thinking about.
            - habits_new: habits he asks to track every day (1 to 2 words each). habits_done: listed habits, by their exact name, that he says he did today.
            """
        brain.extract(system: system, text: text) { [weak self] j in
            guard let self, let j else { self?.log("day: no reading"); return }
            self.applyDay(j, listed: listed)
        }
    }

    func applyDay(_ j: [String: Any], listed: [DayTask]) {
        func id(_ n: Any?) -> String? { (n as? Int).flatMap { (1...max(1, listed.count)).contains($0) && !listed.isEmpty ? listed[$0 - 1].id : nil } }
        let new = (j["tasks"] as? [[String: Any]] ?? []).compactMap { t -> DayTask? in
            let title = (t["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            return DayTask(id: UUID().uuidString, title: String(title.prefix(40)), time: DayBook.minutes(t["time"] as? String ?? ""))
        }
        if j["replace"] as? Bool == true, new.count >= 2 { book.tasks = [] }
        var added = 0
        for t in new where !book.tasks.contains(where: { $0.title.caseInsensitiveCompare(t.title) == .orderedSame }) && book.tasks.count < 20 {
            book.tasks.append(t); added += 1
        }
        let dropped = (j["drop"] as? [Any] ?? []).compactMap(id)
        book.tasks.removeAll { dropped.contains($0.id) }
        var spent = 0
        for s in j["spent"] as? [[String: Any]] ?? [] {
            guard let a = (s["amount"] as? NSNumber)?.doubleValue, a > 0, a < 10_000_000 else { continue }
            book.spends.append(Spend(amount: a, what: String((s["what"] as? String ?? "").prefix(30)), day: book.day)); spent += 1
        }
        var habits = 0
        for h in j["habits_new"] as? [String] ?? [] {
            let name = h.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, book.habits.count < 16, !book.habits.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            book.habits.append(Habit(name: String(name.prefix(20)), days: [])); habits += 1
        }
        book.save()
        if added > 0 {                                                  // a new plan: he runs along the circles, first to last
            UserDefaults.standard.set(today, forKey: "planDay")
            let v = widget.visibleTasks()
            if let a = v.first, let b = v.last { widget.errand(.day, a.id); widget.errand(.day, b.id) }
        }
        if spent > 0 { widget.errand(.money, nil) }
        if habits > 0 { widget.errand(.habits, nil) }
        let finished = (j["done"] as? [Any] ?? []).compactMap(id)
        for t in finished { finish(t, quiet: true) }
        var moved = 0
        for m in j["move"] as? [[String: Any]] ?? [] {
            guard let t = id(m["id"]), let to = DayBook.minutes(m["time"] as? String ?? "") else { continue }
            later(t, to: to, quiet: true); moved += 1
        }
        var did = 0
        for h in j["habits_done"] as? [String] ?? [] {
            guard let i = book.habits.firstIndex(where: { $0.name.caseInsensitiveCompare(h) == .orderedSame }), !book.did(book.habits[i]) else { continue }
            toggleHabit(book.habits[i].name, quiet: true); did += 1
        }
        log("day: +\(added) tasks, \(finished.count) done, \(moved) moved, \(dropped.count) dropped, \(spent) spent, +\(habits) habits, \(did) habits done")
    }

    /// A task is done: he runs to its circle and ticks it. `quiet` when his brain is already answering in words.
    func finish(_ id: String, quiet: Bool = false) {
        if widget.prompt?.id == id { widget.prompt = nil; widget.text = nil }
        guard let i = book.index(id), !book.tasks[i].done else { return }
        book.tasks[i].done = true; book.save()
        let left = book.tasks.filter { !$0.done }.count
        let line = left == 0 ? pick(["All done. Legend.", "خلصت كله! جامد.", "That's the whole day. Wow."]) : pick(["Done!", "Yes! One down.", "تمام، خلصت.", "Tick. \(left) to go."])
        widget.errand(.day, id, line: quiet ? nil : line, cheer: true)
        if !quiet, window.isVisible, petFree { pet.hop(line) }
        attended()
    }

    /// Not now: its circle slides to the new time (half an hour on, unless you gave one).
    func later(_ id: String, to: Int? = nil, quiet: Bool = false) {
        if widget.prompt?.id == id { widget.prompt = nil; widget.text = nil }
        guard let i = book.index(id) else { return }
        let time = min(23 * 60 + 55, to ?? (DayBook.nowMinutes + 34) / 5 * 5)
        book.tasks[i].time = time; book.tasks[i].moved += 1; book.tasks[i].asked = .distantPast; book.save()
        let c = DayBook.clock(time)
        let line = book.tasks[i].moved >= 3 ? pick(["Again? Fine. \(c).", "تاني؟ ماشي. \(c)."]) : pick(["Okay, \(c) then.", "Moved to \(c).", "ماشي، \(c)."])
        widget.errand(.day, id, line: quiet ? nil : line)
        if !quiet, window.isVisible, petFree { pet.say(line) }
        attended()
    }

    func toggleTask(_ id: String) {
        guard let i = book.index(id) else { return }
        if book.tasks[i].done { book.tasks[i].done = false; book.save(); widget.show(.day) } else { finish(id) }
    }

    func toggleHabit(_ name: String, quiet: Bool = false) {
        guard let i = book.habits.firstIndex(where: { $0.name == name }) else { return }
        let day = DayBook.key()
        if book.did(book.habits[i]) { book.habits[i].days.removeAll { $0 == day }; book.save(); widget.show(.habits); return }
        book.habits[i].days.append(day); book.save()
        let n = book.streak(book.habits[i])
        widget.errand(.habits, "h:" + name, line: quiet ? nil : (n > 1 ? "\(n) days in a row!" : "Nice. Day one."), cheer: true)
        attended()
    }

    var nextDayAsk = Date.distantPast

    /// When a task's time comes he asks about it: on the card if he is in there, on the Dock if he is out.
    func dayTick() {
        if ProcessInfo.processInfo.environment["DOCKPET_SNAPSHOT"] != nil { return }
        book.roll()
        let now = Date(), nowM = DayBook.nowMinutes
        guard reminders, now > nextDayAsk, focusEnd == nil, !mission, input == nil, !recorder.running, pet.question == nil, widget.prompt == nil,
              !brainBusy, now > speakingUntil, widget.errands.isEmpty,
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 300,
              let t = book.ordered.first(where: { !$0.done && ($0.time ?? Int.max) <= nowM && now.timeIntervalSince($0.asked) > 1500 }),
              let i = book.index(t.id) else { return }
        let inCard = widgetWindow.isVisible && widget.mode != .away && !widget.leaving
        guard inCard || (window.isVisible && petFree) else { return }
        book.tasks[i].asked = now; nextDayAsk = now.addingTimeInterval(120)
        log("day: asking about a task")
        if inCard { widget.check(t); return }
        let id = t.id
        pet.ask(Question(text: (t.time.map { DayBook.clock($0) + ", " } ?? "") + t.title + ". Done?", yesLabel: "DONE", noLabel: "LATER",
            yes: { [weak self] _ in self?.finish(id) }, no: { [weak self] _ in self?.later(id) }))
        pet.bubbleUntil = now.addingTimeInterval(60)
    }

    // MARK: today's plan and reminders (kept in his memory)

    /// First time the Mac is opened each day: he asks for today's plan.
    func maybeAskPlan() {
        let hour = Calendar.current.component(.hour, from: Date())
        guard !planGiven, hour >= 5, Date().timeIntervalSince(askedPlanAt) > 1800, focusEnd == nil, input == nil,
              !recorder.running, !screenOff, pet.state != .held else { return }
        askPlan()
    }

    @objc func askPlan() {
        guard input == nil, !recorder.running else { return }
        askedPlanAt = Date()
        if pet.state == .asleep { pet.wake(pick(Lines.woken)) }
        UserDefaults.standard.set(today, forKey: "planDay")
        nextScheduleCheck = Date().addingTimeInterval(Double.random(in: 2700...4500))
        let f = DateFormatter(); f.dateFormat = "EEEE d MMM, HH:mm"
        if event("\(Lines.name) just opened his laptop. It's \(f.string(from: Date())). Greet him like a friend, ask how he is, and ask what his schedule is today. Keep it short.") {
            pet.putAway { [weak self] in self?.pet.ponder() }
            replyFallback = { [weak self] in self?.localAskPlan() }; fallbackAt = Date().addingTimeInterval(75)
        } else { localAskPlan() }
    }

    /// His own morning question, used offline or when no answer comes back.
    func localAskPlan() {
        let q = "\(Lines.greeting()) What's your schedule today?"
        pet.putAway { [weak self] in
            guard let self else { return }
            self.pet.wear(.jacket); self.pet.goIdle()
            self.sayAloud("What's your schedule today?")
            self.pet.ask(Question(text: q, yesLabel: "TYPE", noLabel: "SPEAK",
                yes: { [weak self] _ in
                    self?.pet.say("Go on, I'm writing it down.", for: 300)
                    self?.openPanel("TODAY'S PLAN", width: 520) { [weak self] text in
                        guard let text else { self?.pet.say("Tell me later then."); return }
                        self?.sendPlan(text, spoken: false)
                    }
                },
                no: { [weak self] _ in self?.recordingPlan = true; self?.listen() }))
            self.pet.bubbleUntil = Date().addingTimeInterval(60)
        }
    }

    func sendPlan(_ text: String, spoken: Bool) {
        let f = DateFormatter(); f.dateFormat = "EEEE d MMM"
        voiceReply = spoken; replyModeUntil = Date().addingTimeInterval(180)
        memory.plan = text; memory.planDay = today; memory.save()
        guard tell("My schedule for today (\(f.string(from: Date()))): \(text)") else { return }
        UserDefaults.standard.set(today, forKey: "planDay")
        nextScheduleCheck = Date().addingTimeInterval(Double.random(in: 2700...4500))
        log("plan: sent (\(text.count) chars)")
    }

    /// About once an hour he works out what you should be doing now, then asks you whether you did it.
    func scheduleTick() {
        if ProcessInfo.processInfo.environment["DOCKPET_SNAPSHOT"] != nil { return }
        maybeAskPlan()
        if planGiven, nextScheduleCheck == .distantFuture { nextScheduleCheck = Date().addingTimeInterval(Double.random(in: 1200...2400)) }
        guard reminders, planGiven, brain.ready, online, Date() > nextScheduleCheck, input == nil, !recorder.running, player == nil,
              pet.question == nil, Date() > speakingUntil else { return }
        scheduleCheck()
    }

    @objc func scheduleCheck() {
        guard brain.ready else { pet.say("I can't check yet. My brain has no key."); return }
        nextScheduleCheck = Date().addingTimeInterval(Double.random(in: 2700...4500))        // 45 to 75 minutes
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        guard event("Schedule check, it's \(f.string(from: Date())). From what \(Lines.name) told you about today, tell him what he should be doing right now and ask if he's done it. One or two short sentences.") else { return }
        awaitingCheck = true
        replyModeUntil = .distantPast                                  // reminders are read aloud
        log("schedule check: asked")
    }

    /// TYPE / SPEAK buttons under what he just said, so a conversation keeps going from the character.
    func offerReply(_ text: String) {
        guard input == nil, !recorder.running, pet.question == nil, window.isVisible else { return }
        pet.ask(Question(text: text, yesLabel: "TYPE", noLabel: "SPEAK",
            yes: { [weak self] _ in self?.askHim() },
            no: { [weak self] _ in self?.listen() }))
        pet.bubbleUntil = Date().addingTimeInterval(40)
    }

    func askIfDone() {
        pet.ask(Question(text: "Did you do it?", yesLabel: "DONE", noLabel: "NOT YET",
            yes: { [weak self] p in self?.answerCheck("Yes, I did it.") },
            no: { [weak self] p in self?.answerCheck("Not yet.") }))
        pet.bubbleUntil = Date().addingTimeInterval(45)
    }

    func answerCheck(_ text: String) {
        voiceReply = true; replyModeUntil = Date().addingTimeInterval(180)
        tell(text)
    }

    @objc func toggleReminders() {
        UserDefaults.standard.set(!reminders, forKey: "scheduleReminders")
        pet.say(reminders ? "I'll remind you through the day." : "Okay, no reminders.")
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister(); pet.say("I won't open by myself anymore.") }
            else { try SMAppService.mainApp.register(); pet.say("I'll be here every time you log in.") }
        } catch { pet.say("I couldn't change that: " + String(error.localizedDescription.prefix(60)), for: 6) }
    }

    /// Nothing came back in time: he handles it himself.
    func brainTick() {
        guard replyFallback != nil, Date() > fallbackAt else { return }
        let fb = replyFallback; replyFallback = nil
        lastTimeout = Date()
        log("brain: no answer in time, using his own line")
        fb?()
    }

    /// Shows a reply in his bubble, a page at a time, while he talks.
    func speak(_ text: String, aloud: Bool) {
        var pages: [String] = [], cur = ""
        for word in text.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
            if cur.count + word.count + 1 > 150, !cur.isEmpty { pages.append(cur); cur = "" }
            cur += (cur.isEmpty ? "" : " ") + word
        }
        if !cur.isEmpty { pages.append(cur) }
        if pet.state == .asleep { pet.wake(pick(Lines.woken)) }
        var at = max(Date(), speakingUntil).timeIntervalSinceNow + (pet.state == .busy && pet.bubbleStyle != .thought ? 1.4 : 0)
        if aloud { DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in self?.sayAloud(text) } }
        for (i, page) in pages.enumerated() {
            let secs = max(3.5, Double(page.count) / 13)
            let shown = pages.count > 1 ? page + "  (\(i + 1)/\(pages.count))" : page
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in
                guard let self else { return }
                self.pet.wear(.jacket)
                self.pet.say(shown, for: secs + 0.3)
                self.pet.act(A.talk, for: secs)
            }
            at += secs + 0.25
        }
        speakingUntil = Date().addingTimeInterval(at)
    }

    // MARK: his voice

    /// Says a line out loud in the Mac's own voice, a little faster, slower or higher depending on his mood.
    func sayAloud(_ text: String, play: Bool = true, fetch: Bool = true) {
        if ProcessInfo.processInfo.environment["DOCKPET_SNAPSHOT"] != nil || muted || !play { return }
        switch mood {
        case .hyper: voice.say(text, rate: 1.12, pitch: 1.3)
        case .sleepy: voice.say(text, rate: 0.85, pitch: 0.95)
        case .grumpy: voice.say(text, rate: 0.95, pitch: 0.9)
        default: voice.say(text)
        }
    }

    @objc func forget() {
        memory.wipe()
        pet.say("Gone. Who are you again?", for: 4)
        log("brain: memory wiped")
    }

    @objc func toggleMute() {
        UserDefaults.standard.set(!muted, forKey: "muted")
        if muted { voice.hush() }
        pet.say(muted ? "Muted. Text only from now on." : "Voice is back on.")
        log(muted ? "voice: muted" : "voice: on")
    }

    func send(_ text: String) {
        let pb = NSPasteboard.general
        let old = pb.string(forType: .string)
        pb.clearContents(); pb.setString(text, forType: .string)
        pet.say("On it.", for: 2)
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, _ in
            func press(_ key: Int, _ flags: CGEventFlags = []) {
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: CGKeyCode(key), keyDown: down)
                    e?.flags = flags
                    e?.post(tap: .cghidEventTap)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { press(kVK_ANSI_V, .maskCommand) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { press(kVK_Return) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if let old { pb.clearContents(); pb.setString(old, forType: .string) }
                self?.pet.say("Sent to Claude.")
            }
        }
    }

    func buildMenu() -> NSMenu {
        let m = NSMenu()
        func add(_ title: String, _ sel: Selector) { let i = NSMenuItem(title: title, action: sel, keyEquivalent: ""); i.target = self; m.addItem(i) }
        add("Change clothes", #selector(change))
        add("Get to work", #selector(doWork))
        add("Take a nap", #selector(doSleep))
        add("Wake up", #selector(doWake))
        add("Come here", #selector(come))
        m.addItem(.separator())
        add("Stop (stay still)", #selector(doStop))
        add("Continue", #selector(doContinue))
        add("Go into the widget (disappear)", #selector(doDisappear))
        add("Come out to the Dock (come back)", #selector(doComeBack))
        add(widgetOff ? "Widget: hidden" : "Widget: shown", #selector(toggleWidget))
        add(widgetOnTop ? "Widget: above windows" : "Widget: on the desktop", #selector(toggleWidgetTop))
        m.addItem(.separator())
        add("Meet someone  (Option+L)", #selector(meet))
        add("Message Claude  (Option+W on him)", #selector(messageClaude))
        add("Ask him  (Option+I on him)", #selector(askHim))
        add(recorder.running ? "Done talking  (Option+H)" : "Talk to him  (Option+H anywhere)", #selector(listen))
        m.addItem(.separator())
        m.addItem(.separator())
        add(focusEnd == nil ? "New focus session...  (Option+F on him)" : "STOP FOCUS  (Option+F, or click the timer)", #selector(toggleFocus))
        add(muted ? "Voice: OFF (text only)" : "Voice: on", #selector(toggleMute))
        add(checkIns ? "Check on me and act up: on" : "Check on me and act up: off", #selector(toggleCheckIns))
        add("Check on me now", #selector(checkIn))
        m.addItem(NSMenuItem(title: "His mood: " + mood.rawValue, action: nil, keyEquivalent: ""))
        add("Forget what he knows about me", #selector(forget))
        m.addItem(.separator())
        add(planGiven ? "Change today's plan" : "Tell him today's plan", #selector(askPlan))
        add("What should I be doing now?", #selector(scheduleCheck))
        add(reminders ? "Schedule reminders: on" : "Schedule reminders: off", #selector(toggleReminders))
        add(SMAppService.mainApp.status == .enabled ? "Open at login: on" : "Open at login: off", #selector(toggleLogin))
        m.addItem(.separator())
        let k = NSMenuItem(title: AXIsProcessTrusted() ? "Keyboard words: on" : "Keyboard words: OFF, click to allow", action: #selector(allow), keyEquivalent: "")
        k.target = self; m.addItem(k)
        add("Quit", #selector(quit))
        return m
    }

    func free(_ body: @escaping () -> Void) {
        guard pet.state != .busy, pet.state != .held else { return }
        if pet.state == .asleep { pet.wake(pick(Lines.woken)); return }
        pet.putAway(then: body)
    }

    @objc func change() { free { self.pet.nextOutfit() } }
    @objc func doWork() { free { self.pet.work() } }
    @objc func doPhone() { free { self.pet.usePhone() } }
    @objc func doSleep() { if pet.state != .asleep { free { self.pet.sleep() } } }
    @objc func doWake() { pet.wake(pick(Lines.woken)) }
    @objc func come() {
        free {
            let m = NSEvent.mouseLocation, vf = self.pet.screenFrame
            self.pet.walk(to: CGPoint(x: min(vf.maxX - 60, max(vf.minX + 60, m.x + 50)), y: max(0, m.y - vf.minY - self.pet.bodyPt / 2)), fast: true)
        }
    }
    @objc func doStop() { pet.stop() }
    @objc func doContinue() { pet.resume() }
    @objc func doDisappear() { pet.disappear() }
    var widgetOff: Bool { UserDefaults.standard.bool(forKey: "widgetOff") }
    var widgetOnTop: Bool { UserDefaults.standard.bool(forKey: "widgetOnTop") }
    func applyWidgetSettings() {
        widgetWindow.level = widgetOnTop ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        if widgetOff { widgetWindow.orderOut(nil) } else { widgetWindow.orderFrontRegardless() }
    }
    @objc func toggleWidget() {
        UserDefaults.standard.set(!widgetOff, forKey: "widgetOff")
        if widgetOff { pet.comeBack() }                       // never leave him with nowhere to be
        applyWidgetSettings()
    }
    @objc func toggleWidgetTop() { UserDefaults.standard.set(!widgetOnTop, forKey: "widgetOnTop"); applyWidgetSettings() }
    @objc func doComeBack() { pet.comeBack() }
    @objc func allow() {
        if AXIsProcessTrusted() { pet.say("Press Option, then type stop, continue, disappear or comeback.", for: 6); return }
        askedForTrust = true
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func quit() { NSApp.terminate(nil) }

    /// Debug: walks through the states, saves a picture of each to `dir`, then quits.
    func shotPet(_ dir: String, _ name: String) {
        guard let rep = pet.bitmapImageRepForCachingDisplay(in: pet.bounds) else { return }
        pet.cacheDisplay(in: pet.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
    }

    func selfTest(_ dir: String) {
        func shot(_ name: String) {
            guard let rep = pet.bitmapImageRepForCachingDisplay(in: pet.bounds) else { return }
            pet.cacheDisplay(in: pet.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
            print(name, pet.state, pet.outfit, pet.anim.sheet, pet.currentFrame, "pos", Int(pet.petX), Int(pet.petY), "visible", window.isVisible)
        }
        if dir.hasSuffix("widget") {
            func wshot(_ name: String) {
                guard let rep = widget.bitmapImageRepForCachingDisplay(in: widget.bounds) else { return }
                widget.cacheDisplay(in: widget.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
                print(name, widget.mode, widget.anim.sheet, widget.currentFrame, "x", Int(widget.x), "petVisible", window.isVisible, "text", widget.text ?? "-")
            }
            func after(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            let hold = { self.widget.next = .distantFuture; self.widget.lastHover = Date() }
            if ProcessInfo.processInfo.environment["DOCKPET_VISIT"] != nil {
                after(1.0) { self.pet.disappear()
                    after(1.5) { self.widget.goIdle(); hold(); self.widget.visit()
                        after(2.5) { wshot("v1-card-empty"); self.shotPet(dir, "v2-visiting"); print("visit:", self.pet.outfit, self.pet.bubbleText ?? "-", "visible", self.window.isVisible)
                            after(7.0) { print("bye:", self.pet.bubbleText ?? "-")
                                after(4.0) { wshot("v3-home-again"); print("after:", self.pet.outfit, "visible", self.window.isVisible); NSApp.terminate(nil) } } } } }
                return
            }
            if ProcessInfo.processInfo.environment["DOCKPET_DAYTEST"] != nil {      // the day pages, on made-up entries in a scratch file
                let n = DayBook.nowMinutes, d = { (back: Int) in DayBook.key(Date().addingTimeInterval(Double(-back) * 86400)) }
                book.day = d(0)
                book.tasks = [DayTask(id: "a", title: "Databases", time: max(0, n - 120), done: true), DayTask(id: "b", title: "Gym", time: max(1, n - 10)),
                              DayTask(id: "c", title: "Sumo CAD", time: min(1380, n + 60)), DayTask(id: "d", title: "Call mum", time: min(1400, n + 180)),
                              DayTask(id: "e", title: "Reading", time: nil)]
                book.spends = [Spend(amount: 120, what: "lunch", day: d(3)), Spend(amount: 300, what: "books", day: d(2)), Spend(amount: 45, what: "coffee", day: d(1)),
                               Spend(amount: 60, what: "koshary", day: d(0)), Spend(amount: 185, what: "uber", day: d(0))]
                book.habits = [Habit(name: "Water", days: [d(0), d(1), d(2)]), Habit(name: "Reading", days: [d(1)]), Habit(name: "Sleep early", days: [])]
                    + ["Gym", "Quran", "No sugar", "Walk 8k steps", "Journal", "Stretch", "Vitamins", "English practice", "No phone in bed", "Code 1 hour"].map { Habit(name: $0, days: [d(1)]) }
                after(1.0) { self.pet.disappear()
                    after(1.5) { self.widget.goIdle(); hold(); self.widget.show(.day, for: 100)
                        after(0.8) { wshot("d1-day"); self.widget.check(self.book.tasks[1])
                            after(2.0) { wshot("d2-asking"); print("tap later:", self.widget.tap(CGPoint(x: self.widget.laterRect.midX, y: self.widget.laterRect.midY)))
                                after(2.5) { hold(); wshot("d3-moved"); print("gym now at", self.book.tasks[1].time.map(DayBook.clock) ?? "-")
                                    let c = self.widget.circles(.day).first { $0.id == "c" }!
                                    print("tap circle:", self.widget.tap(CGPoint(x: c.x, y: c.y)))
                                    after(0.25) { wshot("d4-running-to-tick")
                                        after(2.0) { hold(); wshot("d5-ticked"); self.widget.show(.money, for: 100)
                                            after(0.4) { wshot("d6-money"); self.widget.show(.habits, for: 100)
                                                after(0.6) { wshot("d7-habits"); self.toggleHabit("Reading")
                                                    after(2.2) { wshot("d8-habit-ticked"); NSApp.terminate(nil) } } } } } } } } } }
                return
            }
            if ProcessInfo.processInfo.environment["DOCKPET_EMERGE"] != nil {       // out to say a long line, then home by himself; and paste into his text box
                after(1.0) { self.pet.disappear()
                    after(1.5) { self.widget.goIdle(); hold()
                        self.pet.say("This is one of those long answers that does not fit inside the card, so he has to step out onto the Dock to say all of it.", for: 5)
                        after(1.0) { print("out:", self.window.isVisible, "mode", self.widget.mode)
                            after(16.0) { print("home again:", !self.window.isVisible, "mode", self.widget.mode)
                                let old = NSPasteboard.general.string(forType: .string)
                                NSPasteboard.general.clearContents(); NSPasteboard.general.setString("gym at 6, then reading", forType: .string)
                                self.openPanel("TEST", width: 400) { _ in }
                                after(0.6) {
                                    if let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: self.input?.panel.windowNumber ?? 0,
                                                                 context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9) {
                                        print("paste handled:", self.input?.panel.performKeyEquivalent(with: ev) ?? false, "field:", self.input?.field.stringValue ?? "-") }
                                    NSPasteboard.general.clearContents(); if let old { NSPasteboard.general.setString(old, forType: .string) }
                                    NSApp.terminate(nil) } } } } }
                return
            }
            after(1.0) { wshot("w1-away-pet-on-dock"); self.pet.disappear()
                after(1.5) { hold(); wshot("w2-home"); self.widget.goIdle(); hold(); self.widget.press()
                    after(0.4) { wshot("w3-running-out")
                        after(2.0) { wshot("w4-empty-card")
                            // drag him from the Dock and drop him on the card
                            let c = self.widget.cardOnScreen!
                            self.pet.dragging = true; self.pet.dragStart = .zero; self.pet.state = .held
                            CGWarpMouseCursorPosition(CGPoint(x: c.midX, y: NSScreen.screens[0].frame.maxY - c.midY))
                            after(0.5) {
                                if let ev = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: self.window.windowNumber,
                                                               context: nil, eventNumber: 0, clickCount: 1, pressure: 0) { self.pet.mouseUp(with: ev) }
                                after(1.5) { wshot("w5-dropped-home"); NSApp.terminate(nil) } } } } } }
            return
        }
        if dir.hasSuffix("focus") {           // still while focusing, the tantrum, and the run up to Chrome's tab × (nothing is closed or hidden)
            func after(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            func where_(_ tag: String) { print(tag, pet.state, pet.anim.sheet, "pos", Int(pet.petX), Int(pet.petY), "flying", pet.flying, "crazy", pet.crazy, "say", pet.bubbleText ?? "-") }
            after(0.3) { self.pet.goIdle(think: 0.2); self.focusEnd = Date().addingTimeInterval(1499); self.pet.focusing = true; self.focusTick()
                let x0 = self.pet.petX
                after(8.0) { where_("still:"); print("moved while focusing:", abs(self.pet.petX - x0) > 1 || self.pet.state != .idle)
                    self.startRage(seconds: 3.0)
                    for i in 1...6 { after(Double(i) * 0.5) { where_("rage \(i):"); if i == 3 { shot("f1-rage") } } }
                    after(5.5) { where_("after rage:"); print("mission over:", !self.mission)
                        let x = self.tabCloseButton()
                        print("tab x:", x.map { "\(Int($0.x)),\(Int($0.y))" } ?? "not found", "screen", NSScreen.screens[0].frame.size, "trusted", AXIsProcessTrusted())
                        guard let x else { NSApp.terminate(nil); return }
                        let vf = self.pet.screenFrame
                        self.mission = true; self.missionEnds = Date().addingTimeInterval(9)
                        self.pet.fly(to: CGPoint(x: x.x - 20, y: x.y - vf.minY - self.pet.bodyPt * 0.56), speed: 780) {
                            where_("at the tab:"); self.pet.state = .busy; self.pet.play(A.wave); self.pet.frameF = 4
                            after(0.3) { shot("f2-tap"); self.mission = false; self.pet.goIdle(); self.pet.land()
                                after(1.5) { where_("back down:"); NSApp.terminate(nil) } } } } } }
            return
        }
        if dir.hasSuffix("outfit") {          // changing clothes while the laptop is closing used to leave him stuck
            func after(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            after(0.3) { self.pet.goIdle(); self.pet.nextThink = .distantFuture; self.pet.work()
                after(3.2) { self.pet.putAway { self.pet.nextOutfit() }; self.pet.nextThink = .distantFuture
                    after(2.5) { shot("o1-after-change"); self.pet.ponder()
                        after(0.9) { shot("o2-ponder"); self.pet.goIdle(); self.pet.nextThink = .distantFuture; self.pet.hop("Yes!")
                            after(0.35) { shot("o3-celebrate")
                                after(1.0) { self.pet.goIdle(); self.pet.nextThink = .distantFuture; self.pet.say("Keep going.")
                                    self.focusEnd = Date().addingTimeInterval(1499); self.pet.focusing = true; self.focusTick()
                                    after(0.3) { shot("o4-focus-timer"); self.pet.work()
                                        after(3.0) { shot("o5-focus-laptop")
                                            // a click on the timer must end the session
                                            let r = self.pet.timerRect
                                            if let ev = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: r.midX, y: r.midY), modifierFlags: [], timestamp: 0,
                                                                           windowNumber: self.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { self.pet.mouseDown(with: ev) }
                                            print("after timer click: focus running =", self.focusEnd != nil, "timer =", self.pet.timerText ?? "none")
                                            after(1.5) { shot("o6-focus-stopped"); NSApp.terminate(nil) } } } } } } } } }
            return
        }
        pet.nextThink = .distantFuture
        let hold = { self.pet.nextThink = .distantFuture }
        let steps: [(Double, () -> Void)] = [
            (0.9, { shot("01-wave") }),
            (2.2, { self.pet.goIdle(); hold(); self.pet.talkAloud("Is it lunch yet?") }),
            (2.7, { shot("02-talk"); self.pet.goIdle(); hold(); self.pet.thinkAloud("Do pixels dream?") }),
            (3.6, { shot("03-thinking") }),
            (4.6, { shot("04-idea"); self.pet.goIdle(); hold(); self.pet.getAngry() }),
            (5.3, { shot("05-angry"); self.pet.goIdle(); hold(); self.pet.getSad(); hold() }),
            (6.3, { shot("06-sad"); self.pet.walk(to: CGPoint(x: self.pet.petX - 120, y: 60)) }),
            (7.3, { shot("07-sad-walk"); self.pet.wear(.jacket); self.pet.walk(to: CGPoint(x: self.pet.petX + 200, y: 200)) }),
            (8.3, { shot("08-walk"); self.pet.goIdle(); hold(); self.pet.hop("GOOOAL!") }),
            (8.7, { shot("09-celebrate") }),
            (9.6, { self.pet.goIdle(); hold(); self.pet.sleep() }),
            (10.2, { shot("10-lying-down") }),
            (12.0, { shot("11-asleep"); self.pet.wake("I'm up! I'm up!") }),
            (12.6, { shot("12-waking") }),
            (14.0, { self.pet.goIdle(); hold(); self.pet.walk(to: CGPoint(x: self.pet.petX - 300, y: 300), fast: true) }),
            (14.5, { shot("13-run"); self.pet.stop() }),
            (17.0, { shot("14-stopped-on-dock"); self.pet.resume(); hold(); self.pet.work() }),
            (20.0, { shot("15-laptop"); NSApp.terminate(nil) }),
        ]
        for (t, f) in steps { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
