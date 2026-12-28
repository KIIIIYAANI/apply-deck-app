// Answers tab: for applications you fill in by hand on any website.
// Paste the questions, add the materials (a saved job's resume and letter, files, a job description), and get a draft for each question.
// Drafts are kept in data/drafts.json on this Mac.
import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct DraftAnswer: Codable, Identifiable, Hashable {
    var id = UUID()
    var question: String, answer: String, note: String
    var needsYou: Bool
    var warn: [String]
    var limitWords: Int, limitCharacters: Int
    var meaning: String? = nil   // what the employer wants to know (question cards only)
}
struct DraftSet: Codable, Identifiable, Hashable {
    var id = UUID()
    var at = Date()
    var name: String        // the job, or the first question
    var company: String
    var letter: UUID?       // the job in Any job whose resume and letter were used
    var materials: String
    var answers: [DraftAnswer]
}
struct MaterialFile: Identifiable, Hashable { let id = UUID(); let name: String, text: String }

private struct DraftResult: Decodable {
    struct A: Decodable { let question, answer, note: String; let needsYou: Bool; let warn: [String]; let limitWords, limitCharacters: Int; let meaning: String? }
    let answers: [A]; let notes: [String]
}
private struct DraftInput: Encodable {
    struct Redo: Encodable { let question, answer, change: String }
    var questions = "", materials = "", resume = "", letter = "", job = "", length = ""
    var redo: Redo? = nil
    var jobId = "", explain = false
}

@MainActor
final class Answers: ObservableObject {
    static let shared = Answers()
    private static let index = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/drafts.json")
    static let types = ["pdf", "docx", "doc", "rtf", "txt", "md"]

    @Published var questions = ""
    @Published var materials = ""
    @Published var files: [MaterialFile] = []
    @Published var job: UUID?            // nil = no saved job
    @Published var useResume = true
    @Published var length = ""           // "" = fit the question
    @Published var progress: Progress?
    @Published var note = ""
    @Published var sets: [DraftSet] = []
    @Published var current: UUID?
    @Published private(set) var redoing: UUID?
    private var process: Process?
    private var saving: DispatchWorkItem?
    var busy: Bool { process != nil }

    /// A helper only drafts for a question card. It never reads or changes your saved drafts.
    private let helper: Bool
    init(helper: Bool = false) {
        self.helper = helper
        if !helper, let d = try? Data(contentsOf: Answers.index), let s = try? JSONDecoder().decode([DraftSet].self, from: d) { sets = s }
    }

    var set: DraftSet? { sets.first { $0.id == current } }
    func savedJob(_ id: UUID?) -> SavedLetter? { id.flatMap { i in AnyJob.shared.letters.first { $0.id == i } } }
    var canDraft: Bool { !busy && questions.trimmingCharacters(in: .whitespacesAndNewlines).count > 3 }

    // MARK: Materials
    func add(_ urls: [URL]) {
        note = ""
        for u in urls {
            guard Answers.types.contains(u.pathExtension.lowercased()) else { note = "Use a PDF, Word or text file."; continue }
            let t = AnyJob.plainText(u).trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { note = "\(u.lastPathComponent) has no text the app can read. Paste the text instead."; continue }
            if !files.contains(where: { $0.name == u.lastPathComponent && $0.text == t }) { files.append(MaterialFile(name: u.lastPathComponent, text: t)) }
        }
    }
    func pickFiles() {
        let p = NSOpenPanel()
        p.allowedContentTypes = Answers.types.compactMap { UTType(filenameExtension: $0) }
        p.allowsMultipleSelection = true
        p.message = "Choose files that help answer the questions."
        if p.runModal() == .OK { add(p.urls) }
    }

    // MARK: Drafting
    /// The resume and letter of the chosen job. Without a job: the resume chosen in Any job.
    private func input(job l: SavedLetter?, materials: String) -> DraftInput {
        var i = DraftInput(materials: materials, length: length)
        if useResume { i.resume = l?.resume.flatMap { $0.isEmpty ? nil : $0 } ?? AnyJob.shared.resume.map(AnyJob.plainText) ?? "" }
        if let l { i.letter = l.text; i.job = [l.title, l.company].filter { !$0.isEmpty }.joined(separator: " at ") }
        return i
    }
    func draft() {
        guard canDraft else { return }
        let l = savedJob(job)
        let all = ([materials] + files.map { "FILE \($0.name):\n\($0.text)" }).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
        var i = input(job: l, materials: all)
        i.questions = questions
        run(i, purpose: "draft answers to the application questions you pasted") { r in
            let answers = r.answers.map { DraftAnswer(question: $0.question, answer: $0.answer, note: $0.note, needsYou: $0.needsYou, warn: $0.warn, limitWords: $0.limitWords, limitCharacters: $0.limitCharacters) }
            let name = l.map { $0.company.isEmpty ? $0.title : $0.company } ?? answers.first?.question ?? "Application"
            let s = DraftSet(name: name, company: l?.company ?? "", letter: l?.id, materials: all, answers: answers)
            self.sets.insert(s, at: 0); self.current = s.id
            self.note = r.notes.joined(separator: " ")
            self.questions = ""; self.save()
        }
    }
    /// Writes one answer again, the way you ask for.
    func redo(_ a: DraftAnswer, change: String) {
        guard !busy, let s = set else { return }
        var i = input(job: savedJob(s.letter), materials: s.materials)
        i.redo = .init(question: a.question, answer: a.answer, change: change)
        redoing = a.id
        run(i, purpose: "rewrite one answer") { r in
            guard let n = r.answers.first else { return }
            self.edit(a.id, in: s.id) {
                if n.answer.isEmpty { $0.note = n.note.isEmpty ? "The app could not write this one. Add a fact and try again." : n.note; return }   // keep what was there
                $0.answer = n.answer; $0.note = n.note; $0.needsYou = n.needsYou; $0.warn = n.warn
            }
        }
        if !busy { redoing = nil }
    }
    /// One question from a card in the Apply window: what it means, and a draft from this job's own resume and letter.
    func suggest(question: String, hint: String, card: Card, done: @escaping @MainActor (DraftAnswer) -> Void) {
        guard !busy else { return }
        let text = { (p: String) in p.isEmpty ? "" : AnyJob.plainText(URL(fileURLWithPath: p)) }
        var i = DraftInput(questions: question, resume: text(card.resume), letter: text(card.letter), job: "\(card.title) at \(card.company)")
        i.materials = [hint.isEmpty ? "" : "The form says: \(hint)", card.pay.isEmpty ? "" : "Pay in the listing: \(card.pay)",
                       (card.postedSource ?? "").isEmpty ? "" : "I found this job on \(card.postedSource!), an online job board."].filter { !$0.isEmpty }.joined(separator: "\n")
        i.jobId = card.id; i.explain = true
        run(i, purpose: "explain a question on the \(card.company) form and draft an answer") { r in
            guard let a = r.answers.first else { return }
            done(DraftAnswer(question: a.question, answer: a.answer, note: a.note, needsYou: a.needsYou, warn: a.warn, limitWords: a.limitWords, limitCharacters: a.limitCharacters, meaning: a.meaning))
        }
    }
    func edit(_ id: UUID, in setID: UUID, _ change: (inout DraftAnswer) -> Void) {
        guard let s = sets.firstIndex(where: { $0.id == setID }), let a = sets[s].answers.firstIndex(where: { $0.id == id }) else { return }
        change(&sets[s].answers[a]); save()
    }
    func delete(_ s: DraftSet) { sets.removeAll { $0.id == s.id }; if current == s.id { current = nil }; save() }
    func stop() { process?.terminate() }

    /// Saves a moment after the last change, so typing stays quick.
    private func save() {
        saving?.cancel()
        let w = DispatchWorkItem { MainActor.assumeIsolated { self.saveNow() } }
        saving = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }
    func saveNow() {
        saving?.cancel(); saving = nil
        guard !helper else { return }
        if let d = try? JSONEncoder().encode(sets) { writePrivate(d, to: Answers.index) }
    }

    private func run(_ input: DraftInput, purpose: String, done: @escaping @MainActor (DraftResult) -> Void) {
        note = ""
        guard Privacy.shared.allow(.ai, for: purpose) else {
            progress = Progress(pct: 0, text: "Your AI is off or not allowed, so nothing was written. Change this with the hand button.", failed: true); return
        }
        let p = Process(), out = Pipe(), inp = Pipe()
        p.environment = NodeEnv.make()
        p.executableURL = URL(fileURLWithPath: Paths.node)
        p.arguments = ["deck/answers.mjs"]
        p.currentDirectoryURL = URL(fileURLWithPath: Paths.root)
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = inp
        do { try p.run() } catch { progress = Progress(pct: 0, text: "Could not start: \(error.localizedDescription)", failed: true); return }
        process = p; progress = Progress(pct: 3, text: "Starting")
        Privacy.shared.track(p, uses: [.ai])
        let data = (try? JSONEncoder().encode(input)) ?? Data()
        Task.detached {
            try? inp.fileHandleForWriting.write(contentsOf: data)
            try? inp.fileHandleForWriting.close()
            let buf = LineBuffer()
            var end = ""
            while true {
                let d = out.fileHandleForReading.availableData
                if d.isEmpty { break }
                for line in buf.add(d) {
                    if line.hasPrefix("RESULT ") || line.hasPrefix("ERROR ") { end = line; continue }
                    let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
                    if parts.count == 3, parts[0] == "PROGRESS", let n = Double(parts[1]) {
                        await MainActor.run { self.progress = Progress(pct: n, text: parts[2]); Privacy.shared.touch() }
                    }
                }
            }
            p.waitUntilExit()
            let line = end
            await MainActor.run {
                self.process = nil; self.redoing = nil
                if line.hasPrefix("RESULT "), let r = try? JSONDecoder().decode(DraftResult.self, from: Data(line.dropFirst(7).utf8)) {
                    self.progress = nil; done(r)
                } else {
                    let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
                    self.progress = Progress(pct: 0, text: parts.count > 2 ? parts[2] : "Stopped before the answers were finished.", failed: true)
                }
            }
        }
    }
}

struct AnswersView: View {
    @ObservedObject var store = Answers.shared
    @ObservedObject private var anyJob = AnyJob.shared
    @State private var over = false

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    questionBox
                    materialBox
                    if let s = store.set { draftBox(s).id("drafts") }
                    if !store.sets.isEmpty { historyBox }
                }
                .padding(.leading, 30).padding(.vertical, 4)
            }
            .onChange(of: store.current) { c in if c != nil { DispatchQueue.main.async { withAnimation { reader.scrollTo("drafts", anchor: .top) } } } }
        }
        .foregroundStyle(Paper.ink)
        .onDisappear { store.saveNow() }
    }

    private var questionBox: some View {
        box {
            Text("1. The questions").font(.system(size: 14, weight: .bold))
            Text("Copy the questions from the application and paste them here. One, or the whole form.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            editor($store.questions, height: 110)
            Picker("Length", selection: $store.length) {
                Text("Fit the question").tag(""); Text("Short").tag("short"); Text("Medium").tag("medium"); Text("Long").tag("long")
            }.font(.system(size: 12)).fixedSize().help("A limit written on the form always wins")
        }
    }

    private var materialBox: some View {
        box {
            Text("2. Your materials").font(.system(size: 14, weight: .bold))
            Text("Your profile is always used. Add what else can help.").font(.system(size: 11)).foregroundStyle(.secondary)
            if !anyJob.letters.isEmpty {
                Picker("Job", selection: $store.job) {
                    Text("Not one of my saved jobs").tag(UUID?.none)
                    ForEach(anyJob.letters) { l in Text([l.company, l.title].filter { !$0.isEmpty }.joined(separator: " · ")).tag(UUID?.some(l.id)) }
                }.font(.system(size: 12)).help("Uses the resume and cover letter you made for this job in Any job")
            }
            Toggle(resumeLabel, isOn: $store.useResume).toggleStyle(.checkbox).font(.system(size: 12))
            Text("Paste a job description, a cover letter or notes (optional)").font(.system(size: 11, weight: .semibold))
            editor($store.materials, height: 90)
            HStack {
                Image(systemName: "doc.badge.plus")
                Text(over ? "Let go to add" : "Drop PDF, Word or text files here").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Button("Choose…") { store.pickFiles() }.controlSize(.small)
            }
            .padding(.horizontal, 10).frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 10).fill(over ? Color.accentColor.opacity(0.12) : Color.white.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(over ? Color.accentColor : Paper.limeEdge, style: StrokeStyle(lineWidth: over ? 2 : 1, dash: over ? [] : [5, 3])))
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in
                let f = urls.filter(\.isFileURL); store.add(f); return !f.isEmpty
            } isTargeted: { over = $0 }
            ForEach(store.files) { f in
                HStack {
                    Image(systemName: "doc.text"); Text(f.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { store.files.removeAll { $0.id == f.id } } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Do not use this file")
                }.font(.system(size: 11))
            }
            HStack {
                Button { store.draft() } label: { Label("Draft answers", systemImage: "pencil.and.scribble").fixedSize() }
                    .buttonStyle(.borderedProminent).tint(Color(red: 0.25, green: 0.50, blue: 0.05)).disabled(!store.canDraft)
                if store.busy { Button("Stop") { store.stop() } }
                Spacer()
            }
            if store.redoing == nil { status }
            if !store.note.isEmpty { Text(store.note).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
    }
    private var resumeLabel: String {
        if store.savedJob(store.job)?.hasResume == true { return "Use the resume for this job" }
        return anyJob.resume.map { "Use my resume (\($0.deletingPathExtension().lastPathComponent))" } ?? "Use my resume (add one in Any job)"
    }
    @ViewBuilder private var status: some View {
        if let p = store.progress {
            if p.failed { Label(p.text, systemImage: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            else { ProgressRow(p: p) }
        }
    }

    private func draftBox(_ s: DraftSet) -> some View {
        box {
            HStack {
                Text("3. Your answers").font(.system(size: 14, weight: .bold))
                Spacer()
                CopyAllButton(text: s.answers.filter { !$0.answer.isEmpty }.map { $0.question + "\n" + $0.answer }.joined(separator: "\n\n"))
            }
            Text("Read each answer before you use it. You can change the text here.").font(.system(size: 11)).foregroundStyle(.secondary)
            ForEach(s.answers) { a in AnswerRow(answer: a, set: s).id(a.id) }
        }
    }

    private var historyBox: some View {
        box {
            Text("Applications you drafted answers for").font(.system(size: 12, weight: .bold))
            ForEach(store.sets) { s in
                HStack {
                    Button { store.current = s.id } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            Text("\(s.answers.count) answer\(s.answers.count == 1 ? "" : "s") · \(s.at.formatted(date: .abbreviated, time: .omitted))").font(.system(size: 10)).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button { store.delete(s) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Delete these drafts")
                }.disabled(store.busy)
            }
        }
    }

    private func editor(_ t: Binding<String>, height: CGFloat) -> some View {
        TextEditor(text: t).font(.system(size: 12)).frame(height: height)
            .scrollContentBackground(.hidden).padding(4).background(RoundedRectangle(cornerRadius: 8).fill(.white))
    }
    private func box<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(red: 0.90, green: 0.98, blue: 0.75)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Paper.limeEdge.opacity(0.7)))
    }
}

private struct CopyAllButton: View {
    let text: String
    @State private var done = false
    var body: some View {
        Button(done ? "Copied" : "Copy all") { copy(text); done = true; DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { done = false } }
            .controlSize(.small).disabled(text.isEmpty).help("Copies every question with its answer")
    }
}

/// One question: the draft, its length, Copy, and a line to ask for a change.
private struct AnswerRow: View {
    let answer: DraftAnswer, set: DraftSet
    @ObservedObject private var store = Answers.shared
    @State private var change = ""
    @State private var saved = false

    private var text: Binding<String> {
        Binding(get: { answer.answer }, set: { t in
            guard t != answer.answer else { return }
            store.edit(answer.id, in: set.id) { $0.answer = t; $0.warn = []; $0.needsYou = false }
        })
    }
    private var words: Int { answer.answer.split(whereSeparator: \.isWhitespace).count }
    private var tooLong: Bool {
        (answer.limitWords > 0 && words > answer.limitWords) || (answer.limitCharacters > 0 && answer.answer.count > answer.limitCharacters)
    }
    private var count: String {
        if answer.limitCharacters > 0 { return "\(answer.answer.count) of \(answer.limitCharacters) characters" }
        return answer.limitWords > 0 ? "\(words) of \(answer.limitWords) words" : "\(words) words, \(answer.answer.count) characters"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(answer.question).font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if answer.needsYou {
                Label(answer.note.isEmpty ? "Only you can answer this one." : answer.note, systemImage: "person.fill.questionmark")
                    .font(.system(size: 11)).foregroundStyle(orange).fixedSize(horizontal: false, vertical: true)
            } else if !answer.note.isEmpty {
                Text(answer.note).font(.system(size: 11)).foregroundStyle(orange).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(answer.warn, id: \.self) { Text("• " + $0).font(.system(size: 11)).foregroundStyle(orange).fixedSize(horizontal: false, vertical: true) }
            // The hidden text gives the box the height of the answer.
            Text(answer.answer.isEmpty ? " " : answer.answer + " ").font(.system(size: 12)).padding(.horizontal, 9).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading).fixedSize(horizontal: false, vertical: true).hidden()
                .overlay(TextEditor(text: text).font(.system(size: 12)).scrollContentBackground(.hidden).padding(4))
                .background(RoundedRectangle(cornerRadius: 8).fill(.white))
            HStack {
                CopyButton(text: answer.answer).disabled(answer.answer.isEmpty)
                Button(saved ? "Saved" : "Remember") {
                    guard Privacy.shared.allow(.remember, for: "save your answer to \"\(answer.question.prefix(40))\"") else { return }
                    AnswerBank.shared.save(q: answer.question, a: answer.answer, company: set.company); saved = true
                }.disabled(answer.answer.isEmpty || saved).help("The Apply window can fill this answer when another form asks the same question")
                Spacer()
                Text(count).foregroundStyle(tooLong ? .red : .secondary)
            }.controlSize(.small).font(.system(size: 10))
            HStack {
                TextField(answer.needsYou ? "Type the facts, then press Write" : "Ask for a change or add a fact", text: $change).textFieldStyle(.roundedBorder).onSubmit(redo)
                Button(answer.needsYou ? "Write" : "Rewrite", action: redo).disabled(store.busy)
            }.controlSize(.small).font(.system(size: 11))
            if store.redoing == answer.id, let p = store.progress { ProgressRow(p: p) }
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.55)))
        .onChange(of: answer.answer) { _ in saved = false }
    }
    private var orange: Color { Color(red: 0.65, green: 0.30, blue: 0) }
    private func redo() { store.redo(answer, change: change); change = "" }
}
