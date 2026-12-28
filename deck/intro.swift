// Recruiter intro: a short talk with an AI recruiter. Its industry and tone change with your answers.
// Each fact you state goes into Your details. Skip at any time, also before the first answer.
// The talk is saved only on this Mac, in data/intro.json.
import SwiftUI
import AppKit

private struct RecruiterReply: Decodable {
    struct Who: Decodable { let industry: String; let tone: String }
    struct Fact: Decodable { let label: String; let value: String }
    let recruiter: Who?; let message: String?; let details: [Fact]?; let done: Bool?; let error: String?
}

@MainActor
final class Intro: ObservableObject {
    static let shared = Intro()
    static let url = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/intro.json")
    @Published var messages: [CoachMessage] = []
    @Published var industry = "General"
    @Published var tone = ""
    @Published var thinking = false
    @Published var done = false
    @Published var saved: [String] = []   // details recorded in this talk

    /// True when the intro was never started or skipped: show it at first run.
    static var neverSeen: Bool { !FileManager.default.fileExists(atPath: url.path) }

    func start() {
        if let d = try? Data(contentsOf: Intro.url), let m = try? JSONDecoder().decode([CoachMessage].self, from: d), !m.isEmpty, !done {
            messages = m
        }
        if messages.isEmpty { turn() }
    }
    func answer(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !thinking else { return }
        messages.append(CoachMessage(role: "user", text: t)); save(); turn()
    }
    func skip() { save(force: true) }
    func restart() { messages = []; done = false; saved = []; industry = "General"; tone = ""; turn() }

    private func turn() {
        guard Privacy.shared.allow(.ai, for: "run the recruiter intro") else {
            messages.append(CoachMessage(role: "coach", text: "The recruiter intro needs the \"Use your AI\" permission. Press Skip to go to the jobs, or allow it with the hand button (Privacy).")); return
        }
        thinking = true
        let known = Details.shared.items.map { $0.label }   // labels only: the values stay on this Mac
        let payload: [String: Any] = ["history": messages.map { ["role": $0.role == "coach" ? "recruiter" : $0.role, "text": $0.text] }, "known": known]
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        Task.detached {
            let out = Coach.runNode(["deck/intro.mjs"], input: data)
            let r = try? JSONDecoder().decode(RecruiterReply.self, from: Data((out.split(separator: "\n").last.map(String.init) ?? "").utf8))
            await MainActor.run {
                self.thinking = false
                if let w = r?.recruiter { self.industry = w.industry; self.tone = w.tone }
                for f in r?.details ?? [] where !f.label.isEmpty && !f.value.isEmpty {
                    Details.shared.set(Detail(label: f.label, value: f.value, source: "you"))
                    self.saved.append("\(f.label): \(f.value)")
                }
                self.messages.append(CoachMessage(role: "coach", text: r?.message ?? "Sorry, I could not answer: \(r?.error ?? "no reply"). Press Try again, or skip."))
                self.done = r?.done ?? false
                self.save()
            }
        }
    }
    private func save(force: Bool = false) {
        if let d = try? JSONEncoder().encode(messages) { writePrivate(d, to: Intro.url) }
    }
}

struct IntroView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var intro = Intro.shared
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Recruiter intro", systemImage: "person.crop.circle.badge.questionmark").font(.system(size: 15, weight: .semibold))
                    Text("Recruiting for: \(intro.industry)\(intro.tone.isEmpty ? "" : " · \(intro.tone)")").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Skip") { intro.skip(); dismiss() }.help("Skip the intro. You can open it again from the Coach tab.")
            }
            Text("Answer in your own words. Each fact you give goes into Your details. Skip at any time.")
                .font(.system(size: 10)).opacity(0.65)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(intro.messages) { m in
                            HStack {
                                if m.role == "user" { Spacer(minLength: 50) }
                                Text(m.text).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    .padding(9)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(m.role == "user" ? Paper.lime.opacity(0.6) : Paper.sheet))
                                if m.role != "user" { Spacer(minLength: 30) }
                            }.id(m.id)
                        }
                        if intro.thinking { HStack { ProgressView().controlSize(.small); Text("The recruiter is typing…").font(.system(size: 11)).opacity(0.6) }.id("typing") }
                    }
                }
                .onChange(of: intro.messages.count) { _ in withAnimation { proxy.scrollTo(intro.messages.last?.id, anchor: .bottom) } }
            }
            .frame(minHeight: 280)
            if !intro.saved.isEmpty {
                Text("Saved to Your details: " + intro.saved.suffix(4).joined(separator: " · "))
                    .font(.system(size: 9)).foregroundStyle(Paper.limeEdge).lineLimit(2)
            }
            if intro.done {
                HStack {
                    Label("Thanks! The intro is complete.", systemImage: "checkmark.seal.fill").foregroundStyle(Paper.limeEdge).font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button("Start again") { intro.restart() }
                    Button("Go to the jobs") { dismiss() }.buttonStyle(.borderedProminent).tint(Paper.limeEdge)
                }
            } else {
                HStack {
                    TextField("Your answer", text: $text, onCommit: send).textFieldStyle(.roundedBorder)
                    Button("Send", action: send).buttonStyle(.borderedProminent).tint(Paper.limeEdge).disabled(intro.thinking || text.isEmpty)
                }
            }
        }
        .padding(16)
        .frame(width: 460, height: 520)
        .foregroundStyle(Paper.ink)
        .environment(\.colorScheme, .light)
        .onAppear { intro.start() }
    }
    private func send() { intro.answer(text); text = "" }
}
