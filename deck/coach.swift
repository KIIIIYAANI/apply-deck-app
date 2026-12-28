// Coach tab: talk with the AI about how to get more callbacks.
// The coach sees your profile facts and real counts from your saved listings (deck/coach.mjs market).
// Talks are saved only on this Mac, in data/coach.json.
import SwiftUI
import AppKit

struct CoachMessage: Codable, Hashable, Identifiable {
    var id = UUID()
    var role: String   // "user" or "coach"
    var text: String
}
struct SkillRow: Codable, Hashable { let skill: String; let listings: Int; let share: Int; let avgPay: Double?; let avgCallback: Double? }
struct Market: Codable { let total: Int; let avgPay: Double?; let rows: [SkillRow] }
private struct CoachAnswer: Codable { let reply: String; let follow_ups: [String] }

@MainActor
final class Coach: ObservableObject {
    static let shared = Coach()
    private let url = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/coach.json")
    @Published var messages: [CoachMessage] = []
    @Published var followUps: [String] = []
    @Published var market: Market?
    @Published var thinking = false

    static let starters = [
        "Which skills or tools would raise my callback odds the fastest?",
        "Which tool should I learn first for higher pay?",
        "What quick jobs fit my lifestyle needs right now?",
        "What long-term career moves match my goals?",
        "Which markets or industries are hiring people with my skills?",
        "How can I show my own projects to recruiters honestly?",
    ]

    init() { if let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode([CoachMessage].self, from: d) { messages = m } }

    func loadMarket() {
        Task.detached {
            let out = Coach.runNode(["deck/coach.mjs", "market"], input: nil)
            let m = try? JSONDecoder().decode(Market.self, from: Data(out.utf8))
            await MainActor.run { self.market = m }
        }
    }
    func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !thinking else { return }
        guard Privacy.shared.allow(.ai, for: "answer your Coach question") else {
            messages.append(CoachMessage(role: "coach", text: "The Coach needs the \"Use your AI\" permission. It is off or not allowed now. You can change this with the hand button (Privacy).")); return
        }
        messages.append(CoachMessage(role: "user", text: t))
        followUps = []; thinking = true; save()
        let history = (try? JSONEncoder().encode(messages.map { ["role": $0.role, "text": $0.text] })) ?? Data("[]".utf8)
        Task.detached {
            let out = Coach.runNode(["deck/coach.mjs", "ask"], input: history)
            let a = (try? JSONDecoder().decode(CoachAnswer.self, from: Data((out.split(separator: "\n").last.map(String.init) ?? "").utf8)))
            await MainActor.run {
                self.messages.append(CoachMessage(role: "coach", text: a?.reply ?? "The coach did not answer. Try again."))
                self.followUps = a?.follow_ups ?? []
                self.thinking = false; self.save()
            }
        }
    }
    func newTalk() { messages = []; followUps = []; save() }
    private func save() { if let d = try? JSONEncoder().encode(messages) { writePrivate(d, to: url) } }

    nonisolated static func runNode(_ args: [String], input: Data?) -> String {
        let p = Process()
        p.environment = NodeEnv.make()
        p.executableURL = URL(fileURLWithPath: Paths.node)
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: Paths.root)
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        let inp = Pipe(); p.standardInput = inp
        do { try p.run() } catch { return "" }
        if let input { inp.fileHandleForWriting.write(input) }
        try? inp.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}

struct CoachView: View {
    @ObservedObject var coach = Coach.shared
    @State private var text = ""
    @State private var showMarket = true

    var body: some View {
        VStack(spacing: 8) {
            marketPanel
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if coach.messages.isEmpty {
                            Text("Ask how to get more callbacks. The coach looks for two things in each answer: work you can get soon, and moves that fit your life and career goals.")
                                .font(.system(size: 11)).opacity(0.75).fixedSize(horizontal: false, vertical: true)
                            Button { NotificationCenter.default.post(name: .openIntro, object: nil) } label: {
                                Label("New here? Talk with a recruiter first", systemImage: "person.crop.circle.badge.questionmark")
                            }.buttonStyle(.link).font(.system(size: 11))
                            chips(Coach.starters)
                        }
                        ForEach(coach.messages) { m in bubble(m).id(m.id) }
                        if coach.thinking { HStack { ProgressView().controlSize(.small); Text("The coach is thinking…").font(.system(size: 11)).opacity(0.7) }.id("thinking") }
                        if !coach.followUps.isEmpty && !coach.thinking { chips(coach.followUps) }
                    }
                    .padding(.leading, 30).padding(.vertical, 4)
                }
                .onChange(of: coach.messages.count) { _ in withAnimation { proxy.scrollTo(coach.messages.last?.id, anchor: .bottom) } }
            }
            HStack(spacing: 6) {
                TextField("Ask the coach", text: $text, onCommit: send).textFieldStyle(.roundedBorder).font(.system(size: 12))
                Button(action: send) { Image(systemName: "paperplane.fill") }.disabled(coach.thinking || text.isEmpty)
                Menu {
                    Button("Start a new talk") { coach.newTalk() }
                    Button("Talk with a recruiter (intro)") { NotificationCenter.default.post(name: .openIntro, object: nil) }
                } label: { Image(systemName: "ellipsis.circle") }.menuIndicator(.hidden).fixedSize()
            }
        }
        .onAppear { if coach.market == nil { coach.loadMarket() } }
    }

    private func send() { coach.send(text); text = "" }

    private var marketPanel: some View {
        DisclosureGroup(isExpanded: $showMarket) {
            if let m = coach.market {
                VStack(alignment: .leading, spacing: 3) {
                    Text("From your \(m.total) saved listings. Pay is the average top of the range, per hour.")
                        .font(.system(size: 9)).opacity(0.6)
                    ForEach(m.rows.prefix(10), id: \.skill) { r in
                        HStack(spacing: 6) {
                            Text(r.skill).font(.system(size: 10, weight: .semibold)).frame(width: 140, alignment: .leading).lineLimit(1)
                            GeometryReader { g in
                                RoundedRectangle(cornerRadius: 2).fill(Paper.limeEdge.opacity(0.7))
                                    .frame(width: max(2, g.size.width * CGFloat(r.share) / CGFloat(max(1, m.rows.first?.share ?? 1))))
                            }.frame(height: 8)
                            Text("\(r.listings)").font(.system(size: 10)).frame(width: 22, alignment: .trailing)
                            Text(r.avgPay.map { "$\(Int($0.rounded()))" } ?? "–").font(.system(size: 10)).frame(width: 34, alignment: .trailing)
                        }
                        .help("\(r.skill): \(r.listings) listings (\(r.share)%). Average pay $\(r.avgPay.map { String(format: "%.0f", $0) } ?? "?")/hr. Your average callback odds there: \(r.avgCallback.map { String(Int($0)) } ?? "?")/99.")
                        .onTapGesture { coach.send("Tell me about \(r.skill): is it worth it for me, and how fast can I get it?") }
                    }
                    Text("Click a skill to ask the coach about it.").font(.system(size: 9)).opacity(0.6)
                }.padding(.top, 4)
            } else {
                ProgressView().controlSize(.small)
            }
        } label: { Text("What employers ask for").font(.system(size: 12, weight: .semibold)) }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Paper.rule.opacity(0.8)))
    }

    private func bubble(_ m: CoachMessage) -> some View {
        HStack {
            if m.role == "user" { Spacer(minLength: 40) }
            Text((try? AttributedString(markdown: m.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(m.text)).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(m.role == "user" ? Paper.lime.opacity(0.6) : Color.white))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.black.opacity(0.08)))
            if m.role != "user" { Spacer(minLength: 20) }
        }
    }

    private func chips(_ list: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(list, id: \.self) { s in
                Button { coach.send(s) } label: {
                    Text(s).font(.system(size: 11)).multilineTextAlignment(.leading)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Paper.sheet))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Paper.limeEdge.opacity(0.5)))
                }.buttonStyle(.plain).disabled(coach.thinking)
            }
        }
    }
}
