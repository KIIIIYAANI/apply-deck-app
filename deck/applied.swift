// Which jobs you already applied to, so you do not apply twice.
// data/applied.json lists every job you marked as sent: from the deck, from Browse and from Any job. It stays on this Mac.
// A listing counts as the same job when its web address matches, or when the company AND the job title match (a repost under a new link).
// Another job at the same company is only mentioned, never greyed out.
import SwiftUI
import AppKit

struct AppliedJob: Codable, Identifiable, Hashable {
    var id: String, company: String, title: String, urls: [String], at: Double
    var date: String { Date(timeIntervalSince1970: at / 1000).formatted(date: .abbreviated, time: .omitted) }
}

@MainActor
final class ApplyLog: ObservableObject {
    static let shared = ApplyLog()
    private struct Saved: Codable { var jobs: [AppliedJob] = []; var ask: [String] = []; var different: [String] = [] }
    nonisolated static var file: URL { URL(fileURLWithPath: Paths.root).appendingPathComponent("data/applied.json") }
    @Published private(set) var jobs: [AppliedJob] = []
    @Published private(set) var ask: [String] = []         // Submit was pressed, or the page was opened outside the app: ask what happened
    private var different: [String] = []                    // listings you said are not the same job

    init() {
        guard let d = try? Data(contentsOf: ApplyLog.file), let s = try? JSONDecoder().decode(Saved.self, from: d) else { return }
        jobs = s.jobs; ask = s.ask; different = s.different
    }
    private func save() {
        let e = JSONEncoder(); e.outputFormatting = .prettyPrinted
        if let d = try? e.encode(Saved(jobs: jobs, ask: ask, different: different)) { writePrivate(d, to: ApplyLog.file) }
    }

    /// Names without punctuation, and companies without "Inc", "LLC" and similar.
    nonisolated static func company(_ s: String) -> String {
        let drop: Set<String> = ["inc", "llc", "ltd", "corp", "corporation", "co", "company"]
        return Browse.norm(s).split(separator: " ").filter { !drop.contains(String($0)) }.joined()
    }
    /// An address that names one job. A bare home page does not.
    nonisolated static func address(_ s: String) -> String? {
        guard let u = URLComponents(string: s), u.host != nil, u.path.count > 1 || !(u.queryItems ?? []).isEmpty else { return nil }
        return Browse.bare(s)
    }
    nonisolated static func find(_ list: [AppliedJob], company c: String, title t: String, urls: [String]) -> AppliedJob? {
        let mine = Set(urls.compactMap(address)), co = company(c), ti = Browse.norm(t)
        return list.first { j in
            !mine.isDisjoint(with: j.urls.compactMap(address)) || (!co.isEmpty && !ti.isEmpty && company(j.company) == co && Browse.norm(j.title) == ti)
        }
    }
    func match(_ c: Card) -> AppliedJob? {
        guard !c.isNone, !different.contains(c.id) else { return nil }
        return jobs.first { $0.id == c.id } ?? ApplyLog.find(jobs, company: c.company, title: c.title, urls: [c.listingUrl ?? "", c.applyUrl])
    }
    func match(url: String, company: String = "", title: String = "") -> AppliedJob? { ApplyLog.find(jobs, company: company, title: title, urls: [url]) }
    /// Another job you applied to at the same company.
    func sameCompany(_ c: Card) -> AppliedJob? {
        let co = ApplyLog.company(c.company); guard !co.isEmpty else { return nil }
        return jobs.first { $0.id != c.id && ApplyLog.company($0.company) == co }
    }

    func add(_ c: Card, at: Double? = nil) { add(id: c.id, company: c.company, title: c.title, urls: [c.listingUrl ?? "", c.applyUrl], at: at) }
    func add(id: String, company: String, title: String, urls: [String], at: Double? = nil) {
        ask.removeAll { $0 == id }; different.removeAll { $0 == id }
        if !jobs.contains(where: { $0.id == id }) {
            jobs.insert(AppliedJob(id: id, company: company, title: title, urls: Array(Set(urls.filter { !$0.isEmpty })).sorted(), at: at ?? Date().timeIntervalSince1970 * 1000), at: 0)
        }
        save()
    }
    func remove(_ id: String) { jobs.removeAll { $0.id == id }; save() }
    func notSame(_ c: Card) { if !different.contains(c.id) { different.append(c.id) }; save() }
    func askLater(_ c: Card) { if !c.isNone, match(c) == nil, !ask.contains(c.id) { ask.append(c.id); save() } }
    func stopAsking(_ id: String) { ask.removeAll { $0 == id }; save() }
    /// Jobs marked as sent before this list existed.
    func sync(_ cards: [Card]) {
        for c in cards where c.sent && !jobs.contains(where: { $0.id == c.id }) { add(c, at: c.appliedAt) }
        // The date saved with the job is the right one.
        var fixed = false
        for c in cards where c.sent { if let at = c.appliedAt, let i = jobs.firstIndex(where: { $0.id == c.id }), abs(jobs[i].at - at) > 60_000 { jobs[i].at = at; fixed = true } }
        if fixed { save() }
    }
}

extension AppliedJob {
    /// For the Sent tab: a job you sent that is not in the deck.
    var card: Card {
        Card(id: id, company: company.isEmpty ? "Company not named" : company, title: title, track: Browse.track(title), pay: "", callback: nil, fit: nil, postedAt: nil, postedSource: nil, sharedResume: nil,
             applyUrl: urls.first ?? "", status: "applied", resume: "", letter: "", folder: "", answers: [], summary: nil, keywords: nil, listingUrl: urls.first,
             industry: nil, payHourly: nil, volunteer: nil, creative: nil, quick: nil, life: nil)
    }
}

/// A job you already applied to, in the job list: grey, small and without an Apply button.
struct AppliedRow: View {
    let card: Card
    let entry: AppliedJob
    @ObservedObject var store: Store
    private var repeated: Bool { entry.id != card.id }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.company).font(.system(size: 13, weight: .bold))
                    Text(card.title).font(.system(size: 11)).lineLimit(2)
                }
                Spacer()
                Label("Applied \(entry.date)", systemImage: "checkmark.circle.fill").font(.system(size: 11, weight: .semibold)).fixedSize()
            }
            if repeated { Text("The same job, listed again.").font(.system(size: 10)) }
            HStack {
                Spacer()
                if repeated { Button("This is a different job") { ApplyLog.shared.notSame(card) }.help("Moves it back to the jobs you can apply to") }
                else { Button("I did not apply") { store.mark(card, sent: false) }.help("Moves it back to the jobs you can apply to") }
            }.controlSize(.small)
        }
        .foregroundStyle(Color(white: 0.36))
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.88)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(white: 0.72)))
    }
}

/// On a card: Submit was pressed or the page was opened elsewhere, and the app does not know if you finished.
struct AskSent: View {
    let card: Card
    @ObservedObject var store: Store
    var body: some View {
        HStack {
            Text("Did you send this application?").font(.system(size: 11, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Yes, I applied") { store.mark(card, sent: true) }.buttonStyle(.borderedProminent).tint(Color(red: 0.25, green: 0.50, blue: 0.05))
            Button("Not yet") { ApplyLog.shared.stopAsking(card.id) }
        }
        .controlSize(.small).padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.8)))
    }
}
