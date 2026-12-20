import SwiftUI

struct ContentView: View {
    @StateObject private var model = TestModel()
    @Environment(\.colorScheme) private var scheme

    private var ink: Color { scheme == .dark ? .white : .black }
    private var paper: Color { scheme == .dark ? .black : .white }

    private var title: String {
        switch model.step {
        case .choosing: return model.found.isEmpty ? "Looking for your glasses" : "Choose your glasses"
        case .confirmRestart: return "Turn the glasses off and on"
        case .ready: return "Ready to connect"
        case .connecting: return "Connecting"
        case .connected: return "Connected"
        }
    }

    private var detail: String {
        if let problem = model.problem { return problem }
        if !model.note.isEmpty { return model.note }
        switch model.step {
        case .choosing: return "Keep them on and close to your phone"
        case .confirmRestart: return "This makes sure the test starts fresh"
        default: return model.chosen?.name ?? ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Graphite").font(.headline)
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.system(.largeTitle, weight: .medium)).tracking(-0.8)
                    .accessibilityAddTraits(.isHeader)
                Text(detail).font(.body).foregroundStyle(ink.opacity(0.65))
            }
            if model.step == .choosing {
                VStack(spacing: 8) {
                    ForEach(model.found) { g in
                        Button { model.choose(g) } label: {
                            Text(g.name).font(.body.weight(.medium))
                                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                                .padding(.horizontal, 20)
                                .background(ink.opacity(0.08), in: .rect(cornerRadius: 22))
                        }
                    }
                }
                .padding(.top, 28)
            }
            if model.step == .connected {
                Text(model.replies == 1 ? "1 reply played" : "\(model.replies) replies played")
                    .font(.body.weight(.medium)).padding(.top, 28)
            }
            Spacer()
            actions
        }
        .buttonStyle(.plain)
        .foregroundStyle(ink)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(paper.ignoresSafeArea())
        .animation(.smooth, value: model.step)
        .task { model.start() }
    }

    @ViewBuilder private var actions: some View {
        VStack(spacing: 8) {
            switch model.step {
            case .choosing: EmptyView()
            case .confirmRestart: main("I just turned them on") { model.confirmRestarted() }
            case .ready: main("Connect") { model.connect() }
            case .connecting: ProgressView().tint(ink).frame(maxWidth: .infinity, minHeight: 60)
            case .connected: main("Disconnect") { model.disconnect() }
            }
            if model.step != .choosing {
                Button { model.chooseAgain() } label: {
                    Text("Choose other glasses").frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect)
                }
                .foregroundStyle(ink.opacity(0.65))
            }
        }
    }

    private func main(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.body.weight(.semibold)).foregroundStyle(paper)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(ink, in: .capsule)
        }
    }
}
