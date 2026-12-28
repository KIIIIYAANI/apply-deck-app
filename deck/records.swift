// Saved answers and sent-application records. Both live only on this Mac, in resume_gen/data/.
// - data/answers.json: every answer you give in the question deck, reused on later applications.
// - data/submitted/<job>/: what was sent for each job (form answers, résumé and cover letter copies).
import SwiftUI
import AppKit

func writePrivate(_ data: Data, to url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: url, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)   // only your Mac account can read it
}

// MARK: - Answer bank

struct SavedAnswer: Codable {
    var q: String; var a: String; var company: String; var updated: Double
    var seen: [String]? = nil   // companies whose applications asked this (or a very similar) question
}

@MainActor
final class AnswerBank {
    static let shared = AnswerBank()
    private let url = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/answers.json")
    private(set) var items: [SavedAnswer] = []
    init() { if let d = try? Data(contentsOf: url) { items = (try? JSONDecoder().decode([SavedAnswer].self, from: d)) ?? [] } }

    static func norm(_ s: String) -> String {
        s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }.reduce(into: "") { $0.append($1) }
            .split(separator: " ").joined(separator: " ")
    }
    private static let stop: Set<String> = ["the", "and", "you", "your", "are", "for", "with", "this", "that", "have", "what", "please", "our", "will", "does", "any", "can"]
    static func words(_ s: String) -> Set<String> { Set(norm(s).split(separator: " ").map(String.init).filter { $0.count > 2 && !stop.contains($0) }) }

    /// The saved answer for a question like this one, if any. An answer that names another company is not reused.
    func lookup(_ q: String, company: String) -> String? {
        let n = AnswerBank.norm(q), w = AnswerBank.words(q)
        guard !n.isEmpty else { return nil }
        let usable = items.filter { s in
            let other = s.company.lowercased()
            return other == company.lowercased() || other.count < 3 || !s.a.lowercased().contains(other)
        }.sorted { $0.updated > $1.updated }
        if let exact = usable.first(where: { AnswerBank.norm($0.q) == n }) { return exact.a }
        guard w.count >= 2 else { return nil }
        return usable.first { s in
            let sw = AnswerBank.words(s.q)
            return Double(sw.intersection(w).count) / Double(sw.union(w).count) >= 0.75
        }?.a
    }
    static func similar(_ a: String, _ b: String) -> Bool {
        if norm(a) == norm(b) { return true }
        let x = words(a), y = words(b)
        guard x.count >= 2, y.count >= 2 else { return false }
        return Double(x.intersection(y).count) / Double(x.union(y).count) >= 0.75
    }
    func save(q: String, a: String, company: String) {
        var seen = Set([company])
        for old in items where AnswerBank.similar(old.q, q) { seen.formUnion(old.seen ?? [old.company]) }
        items.removeAll { AnswerBank.similar($0.q, q) }
        items.append(SavedAnswer(q: q, a: a, company: company, updated: Date().timeIntervalSince1970, seen: Array(seen).sorted()))
        if let d = try? JSONEncoder().encode(items) { writePrivate(d, to: url) }
    }
    /// Questions asked on two or more applications. These go into Your details.
    var repeated: [SavedAnswer] { items.filter { ($0.seen?.count ?? 1) >= 2 } }
}

// MARK: - What was sent

struct FieldValue: Codable, Hashable { let label: String; let value: String }
struct SentRecord: Codable {
    var id: String, company: String, title: String, applyUrl: String
    var pageUrl: String = ""
    var sentAt: Double?
    var fields: [FieldValue] = []
    var files: [String] = []
    var answers: [Answer] = []
    var resumeText = "", letterText = ""
}

enum Submissions {
    static func dir(_ id: String) -> URL {
        URL(fileURLWithPath: Paths.root).appendingPathComponent("data/submitted")
            .appendingPathComponent(id.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression))
    }
    static func docText(_ path: String) -> String {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return "" }
        return (try? NSAttributedString(url: URL(fileURLWithPath: path), options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil))?.string ?? ""
    }

    /// The form as it stands (saved after each fill and when you press the site's Submit).
    /// A near-empty page (like the "thanks for applying" page) doesn't replace a fuller copy.
    static func saveForm(_ c: Card, fields: [FieldValue], url: String) {
        guard !fields.isEmpty else { return }
        let f = dir(c.id).appendingPathComponent("form.json")
        if let d = try? Data(contentsOf: f), let old = try? JSONDecoder().decode([FieldValue].self, from: d),
           Double(fields.count) < Double(old.count) * 0.6 { return }
        if let d = try? JSONEncoder().encode(fields) { writePrivate(d, to: f) }
        if !url.isEmpty { writePrivate(Data(url.utf8), to: dir(c.id).appendingPathComponent("page.txt")) }
    }

    /// Called when a job is marked sent: keeps copies of the exact files and everything that was entered.
    static func record(_ c: Card) {
        let d = dir(c.id)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var names: [String] = []
        for p in [c.resume, c.letter] where !p.isEmpty && FileManager.default.fileExists(atPath: p) {
            let dest = d.appendingPathComponent((p as NSString).lastPathComponent)
            try? FileManager.default.removeItem(at: dest)
            try? FileManager.default.copyItem(at: URL(fileURLWithPath: p), to: dest)
            names.append(dest.lastPathComponent)
        }
        var r = build(c)
        r.sentAt = Date().timeIntervalSince1970
        r.files = names
        if let data = try? JSONEncoder().encode(r) { writePrivate(data, to: d.appendingPathComponent("record.json")) }
    }

    /// The saved record, or one put together from the job's files for jobs sent before records existed.
    static func load(_ c: Card) -> SentRecord {
        let f = dir(c.id).appendingPathComponent("record.json")
        if let d = try? Data(contentsOf: f), var r = try? JSONDecoder().decode(SentRecord.self, from: d) {
            if r.fields.isEmpty { r.fields = form(c) }   // pick up a form copy saved later
            return r
        }
        return build(c)
    }
    private static func form(_ c: Card) -> [FieldValue] {
        guard let d = try? Data(contentsOf: dir(c.id).appendingPathComponent("form.json")) else { return [] }
        return (try? JSONDecoder().decode([FieldValue].self, from: d)) ?? []
    }
    private static func build(_ c: Card) -> SentRecord {
        let d = dir(c.id)
        // Prefer the copies kept when it was sent; fall back to the job's current files.
        let copy = { (p: String) -> String in
            let k = d.appendingPathComponent((p as NSString).lastPathComponent).path
            return FileManager.default.fileExists(atPath: k) ? k : p
        }
        return SentRecord(id: c.id, company: c.company, title: c.title, applyUrl: c.applyUrl,
                          pageUrl: (try? String(contentsOf: d.appendingPathComponent("page.txt"), encoding: .utf8)) ?? "",
                          sentAt: nil, fields: form(c),
                          files: [c.resume, c.letter].filter { !$0.isEmpty }.map { ($0 as NSString).lastPathComponent },
                          answers: c.answers, resumeText: docText(copy(c.resume)), letterText: docText(copy(c.letter)))
    }
    static func fileURL(_ c: Card, name: String) -> URL? {
        let k = dir(c.id).appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: k.path) { return k }
        return [c.resume, c.letter].first { ($0 as NSString).lastPathComponent == name }.map { URL(fileURLWithPath: $0) }
    }
}

// MARK: - "What I sent" dropdown on Sent cards

struct SentDrop: View {
    let card: Card
    @State private var open = false
    @State private var rec: SentRecord?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
                Image(systemName: "tray.full").font(.system(size: 10))
                Text("What I sent").font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 0)
                Text(open ? "hide" : "show").font(.system(size: 10)).opacity(0.5)
            }
            .contentShape(Rectangle())
            .onTapGesture { toggle() }
            if open, let r = rec { details(r) }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(open ? 0.8 : 0.6)))
        .contentShape(Rectangle())
        .onTapGesture { if !open { toggle() } }   // closed: the whole box opens it; open: the top row closes it, so text can be selected
        .help(open ? "Click the top row to hide" : "Everything sent for this job")
    }
    private func toggle() {
        if !open { rec = Submissions.load(card) }
        withAnimation(.easeOut(duration: 0.15)) { open.toggle() }
    }
    @ViewBuilder private func details(_ r: SentRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let t = r.sentAt {
                Text("Sent \(Date(timeIntervalSince1970: t).formatted(date: .abbreviated, time: .shortened))").font(.system(size: 10)).opacity(0.7)
            }
            section("Form answers") {
                if r.fields.isEmpty {
                    Text("No copy of the form was kept for this one (it was sent before Apply Deck saved forms). Below is what Apply Deck prepared.")
                        .font(.system(size: 10)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(r.fields, id: \.self) { f in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.label.replacingOccurrences(of: "*", with: "")).font(.system(size: 10, weight: .semibold)).opacity(0.75)
                            Text(f.value).font(.system(size: 11)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !r.files.isEmpty {
                section("Files") {
                    HStack(spacing: 6) {
                        ForEach(r.files, id: \.self) { n in
                            Button { if let u = Submissions.fileURL(card, name: n) { NSWorkspace.shared.open(u) } } label: {
                                Label(n.contains("Cover") ? "Cover letter" : "Resume", systemImage: "doc.text")
                            }.controlSize(.small)
                        }
                    }
                }
            }
            if !r.answers.isEmpty && r.fields.isEmpty {
                section("Prepared answers") {
                    ForEach(r.answers, id: \.self) { a in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(a.q).font(.system(size: 10, weight: .semibold)).opacity(0.75)
                            Text(a.a.isEmpty ? "(you answered this yourself)" : a.a).font(.system(size: 11)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !r.letterText.isEmpty { section("Cover letter") { longText(r.letterText) } }
            if !r.resumeText.isEmpty { section("Resume") { longText(r.resumeText) } }
        }
    }
    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased()).font(.system(size: 9, weight: .bold)).opacity(0.55)
            c()
        }
    }
    private func longText(_ s: String) -> some View {
        Text(s).font(.system(size: 10.5)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Paper.sheet))
    }
}
