import SwiftUI

/// The window: the pretend glasses, and two modes for trying speech models.
struct ModesView: View {
    enum Mode: String, CaseIterable { case glasses = "Glasses", hear = "Speech to text", speak = "Text to speech" }
    @ObservedObject var model: GlassesModel
    @StateObject private var hear = HearLab()
    @StateObject private var speak = SpeakLab()
    @AppStorage("mode") private var mode = Mode.glasses
    @AppStorage("phoneSpeed") private var phoneSpeed = true
    @AppStorage("phone") private var phone = Phone.high

    var body: some View {
        VStack(spacing: 0) {
            Picker("Mode", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.top, 18)
            if mode == .glasses {
                GlassesView(model: model)
            } else {
                VStack(alignment: .leading, spacing: 24) {
                    if SpeechEngine.isHere {
                        HStack(spacing: 14) {
                            Toggle("Answer at phone speed", isOn: $phoneSpeed).toggleStyle(.checkbox)
                            Picker("Phone", selection: $phone) { ForEach(Phone.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize().disabled(!phoneSpeed)
                            Text(phoneSpeed ? phone.about : "As fast as this Mac can").foregroundStyle(.white.opacity(0.6))
                        }
                        if mode == .hear { HearView(lab: hear) } else { SpeakView(lab: speak) }
                    } else {
                        Text("The speech models aren't on this Mac.").frame(maxWidth: .infinity, minHeight: 200)
                    }
                }
                .padding(28)
                .frame(width: 800)
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(.white)
        .tint(.white.opacity(0.35))
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        .onChange(of: mode, initial: true) { old, new in
            if old == .hear, new != .hear { hear.close() }
            if old == .speak, new != .speak { speak.close() }
            if new == .hear { hear.open() }
            if new == .speak { speak.open() }
            model.watching = new == .glasses
        }
        .onChange(of: phone, initial: true) { setPhone() }
        .onChange(of: phoneSpeed) { setPhone() }
    }

    private func setPhone() {
        hear.phone = phoneSpeed ? phone : nil
        speak.phone = hear.phone
    }
}

/// A round button to hold while talking.
struct Talk: View {
    let down: Bool, size: CGFloat, label: String
    let press: () -> Void, release: () -> Void
    @State private var held = false
    var body: some View {
        Text(label)
            .font(.system(size: size > 150 ? 18 : 15, weight: .medium))
            .foregroundStyle(down ? .black : .white)
            .frame(width: size, height: size)
            .background(Circle().fill(down ? .white : .white.opacity(0.1)))
            .overlay(Circle().strokeBorder(.white.opacity(0.35)))
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !held { held = true; press() } }
                .onEnded { _ in held = false; release() })
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { down ? release() : press() }
    }
}

/// Checks both modes without the window or sound: PretendGlasses --speech <16 kHz wav> [high|mid|low|off]
func runSpeechCheck() -> Never {
    setbuf(stdout, nil)
    let a = CommandLine.arguments
    let phone: Phone? = ["high": .high, "mid": .mid, "low": .low][a.last ?? ""] ?? (a.last == "off" ? nil : .high)
    let hear = HearLab(), speak = SpeakLab()
    hear.phone = phone
    hear.reading = false
    speak.phone = phone
    speak.silent = true
    let data = (try? Data(contentsOf: URL(fileURLWithPath: a[a.firstIndex(of: "--speech")! + 1]))) ?? Data()
    let pcm = data.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
    print("WORDS", HearLab.wrong("Tell Adam I'll be there in 10 minutes", "tell adam i will be there in ten minutes."), HearLab.wrong("saving I be", "saying I will be"))
    hear.engineStart()
    func wait(_ done: @escaping () -> Bool, _ then: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { done() ? then() : wait(done, then) }
    }
    // Each twice: the second time the sentences are already made, so its timing is the phone's alone.
    var left = SpeakModel.all.flatMap { [$0, $0] }
    speak.text = "Mount Everest is the tallest mountain in the world. It grows by a few millimeters every single year, as the plates below it move."
    func next() {
        guard !left.isEmpty else { speak.close(); exit(0) }
        let m = left.removeFirst()
        speak.onDone = { print("SAID", m.name, speak.said[m.id].map { "first \($0.first ?? -1) ms, \($0.pauses) pauses, \($0.silence) ms silent, late \($0.late)" } ?? "nothing", speak.problem ?? ""); next() }
        speak.play(m)
    }
    wait({ hear.ready.count + hear.failed.count == HearModel.all.count }) {
        print("LOADED", hear.ready.count, "FAILED", hear.failed.sorted())
        hear.hear(pcm)
        wait({ hear.waiting.isEmpty }) {
            for m in HearModel.all { print("HEARD", m.name, hear.heard[m.id]?.ms ?? -1, "ms:", hear.heard[m.id]?.text ?? "nothing") }
            hear.close()
            speak.open()
            next()
        }
    }
    dispatchMain()
}
