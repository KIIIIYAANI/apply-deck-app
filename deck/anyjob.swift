// Any job tab: for jobs you find anywhere, not only the ones in the deck.
// Top: your own resume files, as a tile you drag onto any website's upload box.
// Below: paste or drop a job link (or the job description). You get a resume fitted to that job and a cover letter, both as tiles.
// Resumes are kept in data/my-resumes, letters in exports/letters. Both stay on this Mac.
import SwiftUI
import AppKit
import PDFKit
import WebKit
import UniformTypeIdentifiers

struct SavedLetter: Codable, Identifiable, Hashable {
    var id = UUID()
    var at = Date()
    var company: String, title: String, url: String, text: String, file: String
    var check: [String] = []
    // The resume fitted to this job. Empty for letters made without one.
    var resume: String? = nil, resumeFile: String? = nil, changes: [String]? = nil
    var sentAt: Date? = nil   // you pressed "I submitted it" while browsing
    var hasResume: Bool { !(resume ?? "").isEmpty }
}
private struct LetterResult: Codable { let company: String, title: String, letter: String; let check: [String]; let resume: String?, changes: [String]? }

@MainActor
final class AnyJob: ObservableObject {
    static let shared = AnyJob()
    static let resumeDir = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/my-resumes")
    static let letterDir = URL(fileURLWithPath: Paths.root).appendingPathComponent("exports/letters")
    private static let index = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/letters.json")
    static let types = ["pdf", "docx", "doc", "rtf", "txt"]

    @Published private(set) var resumes: [URL] = []
    @Published var chosen: String = UserDefaults.standard.string(forKey: "anyJobResume") ?? "" {
        didSet { UserDefaults.standard.set(chosen, forKey: "anyJobResume") }
    }
    @Published var link = ""
    @Published var listing = ""
    @Published var showPaste = false
    @Published var progress: Progress?
    @Published var letters: [SavedLetter] = []
    @Published var current: SavedLetter?
    @Published var draft = ""
    @Published var resumeDraft = ""
    @Published var showing = 0   // 0 = resume, 1 = letter
    @Published var making = false
    @Published var fit: Bool = UserDefaults.standard.object(forKey: "anyJobFit") as? Bool ?? true { didSet { UserDefaults.standard.set(fit, forKey: "anyJobFit") } }
    @Published var note = ""
    @Published var makingFor = ""   // the job Browse asked for
    private var known: (company: String, title: String)?
    @Published var already: AppliedJob?   // the link you gave is a job you applied to
    var jump = false   // set by the web address bar: scroll to the job box, where the progress shows
    weak var store: Store?
    private var openAfter = false      // open the application when the files are ready
    private var openLetter: UUID?      // waiting for this one's resume PDF
    private var process: Process?
    var writing: Bool { process != nil }
    var resume: URL? { resumes.first { $0.lastPathComponent == chosen } ?? resumes.first }
    var edited: Bool { current != nil && (draft != current?.text || resumeDraft != (current?.resume ?? "")) }

    init() {
        loadResumes()
        if let d = try? Data(contentsOf: AnyJob.index), let l = try? JSONDecoder().decode([SavedLetter].self, from: d) { letters = l }
    }

    // MARK: Resumes
    func loadResumes() {
        let all = (try? FileManager.default.contentsOfDirectory(at: AnyJob.resumeDir, includingPropertiesForKeys: nil)) ?? []
        resumes = all.filter { AnyJob.types.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }
    /// Keeps a copy, so the tile still works if you move or delete the original.
    func add(_ files: [URL]) {
        let fm = FileManager.default
        note = ""
        try? fm.createDirectory(at: AnyJob.resumeDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for f in files {
            guard AnyJob.types.contains(f.pathExtension.lowercased()) else { note = "Use a PDF or Word file for your resume."; continue }
            if f.deletingLastPathComponent().standardizedFileURL == AnyJob.resumeDir.standardizedFileURL { continue }
            let base = f.deletingPathExtension().lastPathComponent
            var to = AnyJob.resumeDir.appendingPathComponent(f.lastPathComponent), n = 2
            while fm.fileExists(atPath: to.path) { to = AnyJob.resumeDir.appendingPathComponent("\(base) \(n).\(f.pathExtension)"); n += 1 }
            do {
                try fm.copyItem(at: f, to: to)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: to.path)
                chosen = to.lastPathComponent
            } catch { note = "Could not add that file: \(error.localizedDescription)" }
        }
        loadResumes()
    }
    func pickFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = AnyJob.types.compactMap { UTType(filenameExtension: $0) }
        p.allowsMultipleSelection = true
        p.message = "Choose your resume. Apply Deck keeps its own copy."
        if p.runModal() == .OK { add(p.urls) }
    }
    func removeChosen() {
        guard let r = resume else { return }
        do { try FileManager.default.trashItem(at: r, resultingItemURL: nil) } catch { note = "Could not move it to the Trash: \(error.localizedDescription)" }
        loadResumes()
    }
    nonisolated static func plainText(_ u: URL) -> String {
        if u.pathExtension.lowercased() == "pdf" { return PDFDocument(url: u)?.string ?? "" }
        return (try? NSAttributedString(url: u, options: [:], documentAttributes: nil))?.string ?? ""
    }

    // MARK: Cover letter
    func pasteLink() {
        if let s = NSPasteboard.general.string(forType: .string) { link = s.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    /// The first web address in dropped or pasted text, or nil. Adds https:// when it is missing.
    nonisolated static func webAddress(in text: String) -> URL? {
        guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for m in d.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let u = m.url, let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme), let r = Range(m.range, in: text) else { continue }
            let typed = String(text[r])
            return typed.contains("://") ? u : URL(string: "https://" + typed)
        }
        return nil
    }
    /// Reads what was dropped: a link, or text with a link in it.
    nonisolated static func address(from items: [NSItemProvider], then: @escaping @MainActor (URL?) -> Void) {
        guard let i = items.first(where: { $0.canLoadObject(ofClass: URL.self) || $0.canLoadObject(ofClass: String.self) }) else { Task { @MainActor in then(nil) }; return }
        if i.canLoadObject(ofClass: URL.self) {
            _ = i.loadObject(ofClass: URL.self) { u, _ in
                let ok = u.flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
                Task { @MainActor in then(ok) }
            }
        } else {
            _ = i.loadObject(ofClass: String.self) { t, _ in
                let u = t.flatMap(webAddress)
                Task { @MainActor in then(u) }
            }
        }
    }
    /// A link dropped on the box starts right away.
    func drop(_ u: URL) {
        guard !writing else { return }
        link = u.absoluteString; showPaste = false
        DispatchQueue.main.async { self.write(apply: true) }   // after the drop ends, so a permission question can show
    }
    func openPage() {
        let s = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: s.contains("://") ? s : "https://" + s), ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return }
        NSWorkspace.shared.open(u)
    }
    var canWrite: Bool {
        !writing && !(showPaste ? listing : link).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    /// Browse: fits the resume and letter to the open job, from its description.
    func make(url: String, company: String, title: String, text: String) {
        guard !writing else { return }
        if edited { save() }
        link = url; listing = "\(title)\(company.isEmpty ? "" : " at \(company)")\n\n\(text)"; showPaste = true
        write(fitted: true)
        if writing { makingFor = company.isEmpty ? title : company; known = (company, title) }
    }
    func show(url: String) { if let l = letters.first(where: { Browse.bare($0.url) == Browse.bare(url) }) { open(l) } }
    func markSent(url: String) {
        guard let i = letters.firstIndex(where: { Browse.bare($0.url) == Browse.bare(url) }) else { return }
        letters[i].sentAt = Date(); saveIndex()
    }
    func unmarkSent(url: String) {
        guard let i = letters.firstIndex(where: { !url.isEmpty && Browse.bare($0.url) == Browse.bare(url) }), letters[i].sentAt != nil else { return }
        letters[i].sentAt = nil; saveIndex()
    }
    /// The job in the list of jobs you applied to, or nil.
    func appliedEntry(_ l: SavedLetter) -> AppliedJob? { ApplyLog.shared.match(url: l.url, company: l.company, title: l.title) }
    func setApplied(_ l: SavedLetter, _ on: Bool) {
        if on {
            let id = l.url.isEmpty ? "any-\(l.id.uuidString)" : "web-" + Browse.hash(l.url)
            ApplyLog.shared.add(id: id, company: l.company, title: l.title, urls: [l.url])
            Submissions.record(Card.web(url: l.url, company: l.company, title: l.title).with(id: id, resume: l.resumeFile ?? "", letter: l.file))
        } else if let e = appliedEntry(l) { ApplyLog.shared.remove(e.id) }
        if let i = letters.firstIndex(where: { $0.id == l.id }) { letters[i].sentAt = on ? Date() : nil; saveIndex(); if current?.id == l.id { current = letters[i] } }
    }
    /// The job's page, when the link can be opened in the Apply window. LinkedIn, Indeed and similar sites do not allow apps on their pages.
    var applyLink: URL? { AnyJob.webAddress(in: link).flatMap { Browse.mayRead($0) ? $0 : nil } }
    /// Opens the Apply window for a link, as the Apply button on a job card does: it fills the form and attaches the files. You press Submit.
    /// Without files made for this job, it uses the resume you already have.
    func openApplication(_ url: String, company: String = "", title: String = "") {
        guard let store else { return }
        let here = Browse.bare(url)
        let name = company.isEmpty ? (URL(string: url)?.host ?? "").replacingOccurrences(of: "www.", with: "") : company
        let c = store.cards.first { [$0.listingUrl ?? "", $0.applyUrl].contains { !$0.isEmpty && Browse.bare($0) == here } } ?? .web(url: url, company: name, title: title)
        let f = Browse.files(c, deck: store.cards)
        let ready = c.with(resume: f.resume, letter: f.letter, folder: f.folder)
        if let p = Portal.open[c.id], p.applied == nil, p.card.resume != ready.resume || p.card.letter != ready.letter {   // already open: swap in the new files
            p.card = ready
            if p.lastAttach.contains("attached") { p.lastAttach = "New files are ready. The form still has the old ones: remove them there, then drag these in." } else { p.fillAgain() }
        }
        Portal.show(ready, store: store)
    }
    func openApplication(_ l: SavedLetter) { openApplication(l.url, company: l.company, title: l.title) }

    /// apply: also open the application when the files are ready.
    func write(fitted: Bool? = nil, anyway: Bool = false, apply: Bool = false) {
        guard canWrite else { return }
        openAfter = false; openLetter = nil
        already = anyway ? nil : ApplyLog.shared.match(url: link)
        if already != nil { progress = nil; return }   // no AI is used until you say so
        guard ProfileFile.exists else { NotificationCenter.default.post(name: .openSetup, object: nil); return }
        makingFor = ""; known = nil
        let fit = fitted ?? self.fit
        if edited { save() }   // keep changes to the letter on screen before a new one replaces it
        let usePaste = showPaste
        if !usePaste, !Privacy.shared.allow(.jobBoards, for: "read the job page you pasted") {
            showPaste = true; progress = Progress(pct: 0, text: "The app is not allowed to read job pages now. Paste the job description in the box above, or press the hand button to change this.", failed: true); return
        }
        // Asked now, not when the files are ready: you may be doing something else by then.
        let open = apply && applyLink != nil && Privacy.shared.allow(.applySites, for: "open the application when your files are ready")
        guard Privacy.shared.allow(.ai, for: fit ? "fit your resume and write a cover letter for the job you pasted" : "write a cover letter for the job you pasted") else {
            progress = Progress(pct: 0, text: "Your AI is off or not allowed, so nothing was written. Change this with the hand button." + (open ? " The application opens with the resume you already have." : ""), failed: true)
            if open, let u = applyLink { openApplication(u.absoluteString) }
            return
        }
        current = nil; draft = ""; resumeDraft = ""
        progress = Progress(pct: 3, text: "Starting")
        let sentLink = link.trimmingCharacters(in: .whitespacesAndNewlines)
        struct Input: Encodable { let url, text, resume: String; let fit: Bool }
        let input = Input(url: usePaste ? "" : sentLink, text: usePaste ? listing : "", resume: resume.map(AnyJob.plainText) ?? "", fit: fit)
        let p = Process()
        p.environment = NodeEnv.make()
        p.executableURL = URL(fileURLWithPath: Paths.node)
        p.arguments = ["deck/letter.mjs"]
        p.currentDirectoryURL = URL(fileURLWithPath: Paths.root)
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = inp
        do { try p.run() } catch { progress = Progress(pct: 0, text: "Could not start: \(error.localizedDescription)", failed: true); return }
        process = p; openAfter = open
        Privacy.shared.track(p, uses: usePaste ? [.ai] : [.ai, .jobBoards])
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
            let last = end
            await MainActor.run { self.finish(last, url: sentLink) }
        }
    }
    func stop() { process?.terminate() }

    private func finish(_ line: String, url: String) {
        process = nil
        let open = openAfter; openAfter = false
        if line.hasPrefix("RESULT "), let r = try? JSONDecoder().decode(LetterResult.self, from: Data(line.dropFirst(7).utf8)) {
            progress = nil
            let name = r.company.isEmpty ? known?.company ?? "" : r.company
            var l = SavedLetter(company: name, title: r.title, url: url, text: r.letter, file: "", check: r.check)
            l.resume = r.resume; l.changes = r.changes
            l.file = makeFile(l)
            letters.insert(l, at: 0); saveIndex()
            show(l)
            if open { openLetter = l.id }
            makeResume(l)
            if open, !l.hasResume { openLetter = nil; openApplication(l) }   // letter only: nothing to wait for
            listing = ""; showPaste = false
        } else if line.hasPrefix("ERROR ") {
            let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
            if parts.count > 1, parts[1] == "paste" { showPaste = true }
            progress = Progress(pct: 0, text: parts.count > 2 ? parts[2] : "Something went wrong. Try again.", failed: true)
            if open, let u = AnyJob.webAddress(in: url) {
                progress?.text += " The application is open with the resume you already have."
                openApplication(u.absoluteString)
            }
        } else {
            progress = Progress(pct: 0, text: "Stopped before the letter was finished.", failed: true)
        }
    }
    func open(_ l: SavedLetter) {
        if edited { save() }
        show(l); link = l.url; progress = nil; showPaste = false
    }
    func show(_ l: SavedLetter) {
        current = l; draft = l.text; resumeDraft = l.resume ?? ""; showing = l.hasResume ? 0 : 1
    }
    /// Saves your changes and makes the PDFs again.
    func save() {
        guard var l = current else { return }
        let resumeChanged = resumeDraft != (l.resume ?? "")
        l.text = draft; l.resume = resumeDraft
        l.file = makeFile(l)
        if resumeChanged { l.resumeFile = nil }
        store(l)
        if resumeChanged { makeResume(l) }
    }
    private func store(_ l: SavedLetter) {
        if current?.id == l.id { current = l }
        if let i = letters.firstIndex(where: { $0.id == l.id }) { letters[i] = l }
        saveIndex()
    }
    /// Draws the fitted resume as a one-page PDF in the letter's folder.
    func makeResume(_ l: SavedLetter) {
        guard let text = l.resume, !text.isEmpty else { return }
        making = true
        let to = folder(l).appendingPathComponent(fileName("Resume", l.company))
        ResumePDF.make(name: detail("name"), contact: contact, text: text, to: to) { result in
            self.making = false
            defer { if self.openLetter == l.id, let now = self.letters.first(where: { $0.id == l.id }), now.resume == text { self.openLetter = nil; self.openApplication(now) } }
            guard var now = self.letters.first(where: { $0.id == l.id }), now.resume == text else { return }   // changed or deleted meanwhile
            if result == .failed { self.note = "Could not make the resume PDF. Copy the text instead."; return }
            self.note = result == .tooLong ? "The resume does not fit on one page. Shorten it and save again." : ""
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: to.path)
            now.resumeFile = result == .tooLong ? nil : to.path
            self.store(now)
        }
    }
    func delete(_ l: SavedLetter) {
        try? FileManager.default.trashItem(at: folder(l), resultingItemURL: nil)
        letters.removeAll { $0.id == l.id }; saveIndex()
        if current?.id == l.id { current = nil; draft = ""; resumeDraft = "" }
    }
    private func saveIndex() { if let d = try? JSONEncoder().encode(letters) { writePrivate(d, to: AnyJob.index) } }

    // MARK: PDF
    private func detail(_ key: String) -> String {
        Details.shared.pairs.first { $0.first?.lowercased() == key }.flatMap { $0.count > 1 ? $0[1] : nil } ?? ""
    }
    private var contact: String { [detail("city"), detail("phone"), detail("email")].filter { !$0.isEmpty }.joined(separator: " · ") }
    /// Each job has its own folder, so the file names an employer sees stay clean.
    private func folder(_ l: SavedLetter) -> URL {
        let dir = AnyJob.letterDir.appendingPathComponent(l.id.uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }
    private func fileName(_ kind: String, _ company: String) -> String {
        let clean = { (s: String) in String(s.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|\n")).joined(separator: "-").prefix(50)).trimmingCharacters(in: CharacterSet(charactersIn: " .")) }
        // "Example Health (Parent Corporation)" -> "Example Health"
        let short = company.components(separatedBy: " (").first ?? company
        return [clean(detail("name")), kind, clean(short)].filter { !$0.isEmpty }.joined(separator: " - ") + ".pdf"
    }
    private func makeFile(_ l: SavedLetter) -> String {
        let file = l.file.isEmpty ? folder(l).appendingPathComponent(fileName("Cover Letter", l.company)) : URL(fileURLWithPath: l.file)
        guard LetterPDF.write(name: detail("name"), contact: contact,
                              date: l.at, body: l.text, to: file) else { note = "Could not make the PDF. Use Copy instead."; return "" }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return file.path
    }
}

/// A plain one-column letter on US Letter paper, with real text that hiring systems can read.
enum LetterPDF {
    static func write(name: String, contact: String, date: Date, body: String, to url: URL) -> Bool {
        let ink = NSColor(calibratedWhite: 0.12, alpha: 1), blue = NSColor(calibratedRed: 0.12, green: 0.23, blue: 0.30, alpha: 1)
        func style(_ after: CGFloat, _ line: CGFloat = 0) -> NSParagraphStyle { let p = NSMutableParagraphStyle(); p.paragraphSpacing = after; p.lineSpacing = line; return p }
        let f = { (size: CGFloat, bold: Bool) in NSFont(name: bold ? "HelveticaNeue-Bold" : "HelveticaNeue", size: size) ?? NSFont.systemFont(ofSize: size) }
        let s = NSMutableAttributedString()
        if !name.isEmpty { s.append(NSAttributedString(string: name + "\n", attributes: [.font: f(20, true), .foregroundColor: blue, .paragraphStyle: style(3)])) }
        if !contact.isEmpty { s.append(NSAttributedString(string: contact + "\n", attributes: [.font: f(10, false), .foregroundColor: NSColor.darkGray, .paragraphStyle: style(20)])) }
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US"); df.dateFormat = "MMMM d, yyyy"
        s.append(NSAttributedString(string: df.string(from: date) + "\n", attributes: [.font: f(11, false), .foregroundColor: ink, .paragraphStyle: style(14)]))
        // Blank lines split paragraphs; a single line break (after "Sincerely,") stays a line break.
        let paras = body.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        s.append(NSAttributedString(string: paras.map { $0.replacingOccurrences(of: "\n", with: "\u{2028}") }.joined(separator: "\n"),
                                    attributes: [.font: f(11, false), .foregroundColor: ink, .paragraphStyle: style(11, 3)]))
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let c = CGContext(url as CFURL, mediaBox: &page, nil) else { return false }
        let setter = CTFramesetterCreateWithAttributedString(s)
        let box = CGPath(rect: page.insetBy(dx: 72, dy: 64), transform: nil)
        var at = 0
        repeat {
            c.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: at, length: 0), box, nil)
            CTFrameDraw(frame, c)
            c.endPDFPage()
            let shown = CTFrameGetVisibleStringRange(frame).length
            if shown == 0 { break }
            at += shown
        } while at < s.length
        c.closePDF()
        return true
    }
}

/// The fitted resume: the same clean one-page look as your own PDF. Real text, one column of jobs, so hiring systems can read it.
/// Text format: "## Section", "### Title | Employer | Dates", "- bullet", plain lines.
@MainActor
final class ResumePDF: NSObject, WKNavigationDelegate {
    enum Result { case ok, tooLong, failed }
    private static var working: Set<ResumePDF> = []
    private let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 612, height: 792))
    private let to: URL, done: (Result) -> Void
    private init(to: URL, done: @escaping (Result) -> Void) { self.to = to; self.done = done }

    static func make(name: String, contact: String, text: String, to: URL, done: @escaping (Result) -> Void) {
        let r = ResumePDF(to: to, done: done)
        working.insert(r)
        r.web.navigationDelegate = r
        r.web.loadHTMLString(html(name: name, contact: contact, text: text), baseURL: nil)
    }
    private func finish(_ r: Result) { ResumePDF.working.remove(self); done(r) }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        // Start at a comfortable size and step down until it fits one page (not below 8.4 points).
        let js = "(()=>{const b=document.body;for(let s=10.6;s>=8.4;s-=0.1){b.style.fontSize=s+'px';if(document.getElementById('all').getBoundingClientRect().bottom<=760)return true}return false})()"
        w.evaluateJavaScript(js) { fits, _ in
            guard (fits as? Bool) == true else { self.finish(fits == nil ? .failed : .tooLong); return }
            let c = WKPDFConfiguration(); c.rect = CGRect(x: 0, y: 0, width: 612, height: 792)
            w.createPDF(configuration: c) { r in
                guard let d = try? r.get(), (try? d.write(to: self.to, options: .atomic)) != nil else { self.finish(.failed); return }
                self.finish(.ok)
            }
        }
    }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { finish(.failed) }

    static func html(name: String, contact: String, text: String) -> String {
        let esc = { (s: String) in s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        var h = "", list = false, section = ""
        for raw in text.components(separatedBy: .newlines) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            let bullet = l.hasPrefix("- ") || l.hasPrefix("• ")
            if !bullet, list { h += "</ul>"; list = false }
            if l.isEmpty { continue }
            if bullet {
                if !list { h += section.contains("skill") ? "<ul class=s>" : "<ul>"; list = true }
                h += "<li>\(esc(String(l.dropFirst(2))))</li>"
            } else if l.hasPrefix("### ") {
                let p = l.dropFirst(4).components(separatedBy: "|").map { esc($0.trimmingCharacters(in: .whitespaces)) }
                h += "<div class=j><b>\(p[0])</b><span>\(p.count > 2 ? p[2] : "")</span></div>"
                if p.count > 1, !p[1].isEmpty { h += "<div class=o>\(p[1])</div>" }
            } else if l.hasPrefix("## ") { section = l.lowercased(); h += "<h2>\(esc(String(l.dropFirst(3))))</h2>" }
            else { h += "<p>\(esc(l))</p>" }
        }
        if list { h += "</ul>" }
        let css = """
        *{box-sizing:border-box}html,body{margin:0;background:#fff}body{padding:36px 46px;font:10px/1.42 'Helvetica Neue',Arial;color:#222}
        h1{font-size:25px;margin:0;color:#1f3a4d}.c{font-size:9.7px;color:#555;margin:3px 0 0;padding-bottom:8px;border-bottom:1.5px solid #1f3a4d}
        h2{font-size:1.06em;text-transform:uppercase;letter-spacing:1.2px;color:#1f3a4d;margin:1.2em 0 .4em;border-bottom:.6px solid #c9d3da;padding-bottom:2px}
        p{margin:0}.j{display:flex;justify-content:space-between;margin-top:.7em}.j b{font-size:1.06em}.j span{color:#555;white-space:nowrap}.o{color:#555;font-style:italic}
        ul{margin:2px 0 0;padding-left:14px}li{margin:1px 0;break-inside:avoid}.s{columns:2;column-gap:24px}
        """
        return "<!doctype html><meta charset=utf-8><style>\(css)</style><div id=all><h1>\(esc(name))</h1><p class=c>\(esc(contact))</p>\(h)</div>"
    }
}

struct AnyJobView: View {
    @ObservedObject var job = AnyJob.shared
    @ObservedObject private var log = ApplyLog.shared
    @State private var dropping = false
    @State private var linkOver = false

    var body: some View {
        ScrollViewReader { reader in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                resumeBox
                letterBox.id("job")
                if job.current != nil { resultBox }
                if !job.letters.isEmpty { historyBox }
            }
            .padding(.leading, 30).padding(.vertical, 4)
        }
        .foregroundStyle(Paper.ink)
        .onAppear {
            job.loadResumes()
            if job.jump { job.jump = false; DispatchQueue.main.async { reader.scrollTo("job", anchor: .top) } }
        }
        }
    }

    private var resumeBox: some View {
        box {
            HStack {
                Text("1. Your resume").font(.system(size: 14, weight: .bold))
                Spacer()
                Button("Add resume…") { job.pickFile() }.controlSize(.small)
            }
            if let r = job.resume {
                if job.resumes.count > 1 {
                    Picker("Resume", selection: Binding(get: { r.lastPathComponent }, set: { job.chosen = $0 })) {
                        ForEach(job.resumes, id: \.self) { Text($0.deletingPathExtension().lastPathComponent).tag($0.lastPathComponent) }
                    }.labelsHidden().help("Which resume to use")
                }
                FileTile(label: r.deletingPathExtension().lastPathComponent, path: r.path, symbol: "doc.text", big: true)
                HStack {
                    CopyPathButton(label: "Copy file path", path: r.path)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([r]) }
                    Spacer()
                    Button("Remove") { job.removeChosen() }.help("Moves this copy to the Trash. Your original file is not touched.")
                }.controlSize(.small)
            } else {
                Text("Drop your resume here, or press Add resume. PDF or Word.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 90)
            }
            if !job.note.isEmpty { Text(job.note).font(.system(size: 11)).foregroundStyle(.red) }
        }
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, lineWidth: dropping ? 2 : 0))
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            if !files.isEmpty { job.add(files) }
            return !files.isEmpty
        } isTargeted: { dropping = $0 }
    }

    private var letterBox: some View {
        box {
            Text("2. The job").font(.system(size: 14, weight: .bold))
            HStack {
                TextField("Paste or drop the job link here", text: $job.link).textFieldStyle(.roundedBorder).onSubmit { job.write(apply: true) }
                Button("Paste") { job.pasteLink() }.help("Puts the link you copied into the box")
                Button { job.openPage() } label: { Image(systemName: "safari") }.help("Open the job page in your browser").disabled(job.link.isEmpty)
            }
            if job.showPaste {
                Text("Job description").font(.system(size: 11, weight: .semibold))
                TextEditor(text: $job.listing).font(.system(size: 12)).frame(height: 120)
                    .scrollContentBackground(.hidden).padding(4).background(RoundedRectangle(cornerRadius: 8).fill(.white))
            }
            HStack {
                Toggle("Fit my resume to this job", isOn: $job.fit).toggleStyle(.checkbox).font(.system(size: 12)).disabled(job.writing)
                .help("Makes a new resume for this job from your own facts. Your resume above does not change.")
                Spacer()
                Button(job.showPaste ? "Use the link instead" : "Paste the description instead") { job.showPaste.toggle(); job.progress = nil }
                    .buttonStyle(.link).font(.system(size: 11)).disabled(job.writing)
            }
            if let a = job.already {
                VStack(alignment: .leading, spacing: 6) {
                    Label("You already applied to this job on \(a.date).", systemImage: "checkmark.circle.fill").font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    HStack { Button("Make files anyway") { job.write(anyway: true) }; Button("Close") { job.already = nil } }.controlSize(.small)
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.86)))
            }
            HStack {
                if job.applyLink != nil {
                    Button { job.write(apply: true) } label: { Label("Apply", systemImage: "paperplane.fill").fixedSize() }
                        .buttonStyle(.borderedProminent).tint(Color(red: 0.25, green: 0.50, blue: 0.05)).disabled(!job.canWrite)
                        .help("Makes your files, then opens the application and fills it. You check it and press Submit.")
                    Button("Only make the files") { job.write() }.disabled(!job.canWrite)
                } else {
                    Button { job.write() } label: { Label(job.fit ? "Make resume and letter" : "Write cover letter", systemImage: "pencil.and.scribble").fixedSize() }
                        .buttonStyle(.borderedProminent).tint(Color(red: 0.25, green: 0.50, blue: 0.05)).disabled(!job.canWrite)
                }
                if job.writing { Button("Stop") { job.stop() } }
                Spacer()
            }
            if let p = job.progress {
                if p.failed { Label(p.text, systemImage: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                else { ProgressRow(p: p) }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, lineWidth: linkOver ? 2 : 0))
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first(where: { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }) else { return false }
            job.drop(u); return true
        } isTargeted: { linkOver = $0 }
    }

    private var resultBox: some View {
        box {
            if let l = job.current {
                HStack {
                    if let a = job.appliedEntry(l) {
                        Label("You applied to this job on \(a.date)", systemImage: "checkmark.circle.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(white: 0.36))
                        Spacer(); Button("I did not apply") { job.setApplied(l, false) }
                    } else { Spacer(); Button("I applied to this job ✓") { job.setApplied(l, true) }.help("Keeps a copy in Sent, and greys the job out everywhere") }
                }.controlSize(.small)
                Text([l.title, l.company].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 13, weight: .bold))
                if !l.check.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Check before you apply").font(.system(size: 11, weight: .semibold))
                        ForEach(l.check, id: \.self) { Text("• " + $0).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true) }
                    }.foregroundStyle(Color(red: 0.65, green: 0.30, blue: 0))
                }
                if l.hasResume {
                    Picker("", selection: $job.showing) { Text("Resume for this job").tag(0); Text("Cover letter").tag(1) }.pickerStyle(.segmented).labelsHidden()
                }
                if job.showing == 0, l.hasResume, let ch = l.changes, !ch.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("What changed").font(.system(size: 11, weight: .semibold))
                        ForEach(ch, id: \.self) { Text("• " + $0).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                TextEditor(text: job.showing == 0 && l.hasResume ? $job.resumeDraft : $job.draft).font(.system(size: 12)).frame(height: 230)
                    .scrollContentBackground(.hidden).padding(4).background(RoundedRectangle(cornerRadius: 8).fill(.white))
                HStack {
                    CopyButton(text: job.showing == 0 && l.hasResume ? job.resumeDraft : job.draft)
                    Button("Save changes") { job.save() }.disabled(!job.edited || job.making)
                    Spacer()
                    if job.edited { Text("Save to update the files below").foregroundStyle(.secondary) }
                    else if job.making { ProgressView().controlSize(.small); Text("Making the PDF").foregroundStyle(.secondary) }
                }.controlSize(.small).font(.system(size: 11))
                HStack(spacing: 8) {
                    if l.hasResume { FileTile(label: "Resume for this job", path: job.edited || job.making ? "" : l.resumeFile ?? "", symbol: "doc.text") }
                    FileTile(label: "Cover letter", path: job.edited ? "" : l.file, symbol: "envelope")
                }
                if job.appliedEntry(l) == nil, Browse.mayRead(URL(string: l.url)) {
                    Button { job.openApplication(l) } label: { Label("Open and fill the application", systemImage: "paperplane.fill") }
                        .buttonStyle(.borderedProminent).tint(Color(red: 0.25, green: 0.50, blue: 0.05)).disabled(job.edited || job.making)
                        .help("Opens the job in Apply Deck, fills the form and attaches these files. You press Submit.")
                }
                Button { Answers.shared.job = l.id; NotificationCenter.default.post(name: .openAnswers, object: nil) } label: { Label("Answer this job's questions", systemImage: "text.bubble") }
                    .controlSize(.small).help("Opens Answers and uses this resume and letter")
            }
        }
    }

    private var historyBox: some View {
        box {
            Text("Jobs you made files for").font(.system(size: 12, weight: .bold))
            ForEach(job.letters) { l in
                HStack {
                    Button { job.open(l) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(l.company.isEmpty ? l.title : l.company).font(.system(size: 12, weight: .semibold))
                            Text("\(l.title) · \(l.at.formatted(date: .abbreviated, time: .omitted))" + (job.appliedEntry(l) == nil ? "" : " · Applied")).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if job.appliedEntry(l) == nil { Button("I applied") { job.setApplied(l, true) }.controlSize(.small) }
                    Button { job.delete(l) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Move these files to the Trash")
                }.disabled(job.writing).opacity(job.appliedEntry(l) == nil ? 1 : 0.5)
            }
        }
    }

    private func box<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(red: 0.90, green: 0.98, blue: 0.75)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Paper.limeEdge.opacity(0.7)))
    }
}

/// The web address bar at the top of the main window. Drop a job link on it (or paste one) from any tab:
/// it makes the resume and cover letter (Any job shows the progress), then opens the application and fills it.
struct LinkBar: View {
    let opened: () -> Void   // switches the window to the Any job tab
    @ObservedObject private var job = AnyJob.shared
    @State private var text = ""
    @State private var over = false
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "link").foregroundStyle(over ? Color.accentColor : .secondary)
                if job.writing {
                    Text("Working on your last link: \(Int(job.progress?.pct ?? 0))%").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Show") { job.jump = true; opened() }
                } else {
                    TextField(over ? "Let go to start" : "Drop or paste a job web address here", text: $text)
                        .textFieldStyle(.plain).font(.system(size: 12)).onSubmit { go(text) }
                    if text.isEmpty {
                        Button("Paste") { go(NSPasteboard.general.string(forType: .string) ?? "") }.help("Uses the web address you copied, and starts")
                    } else {
                        Button { text = ""; problem = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Clear")
                        Button("Start") { go(text) }
                    }
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 10).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 10).fill(over ? Color.accentColor.opacity(0.12) : .white))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(over ? Color.accentColor : Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: over ? 2 : 1, dash: over ? [] : [5, 3])))
            .contentShape(Rectangle())
            .onDrop(of: [.url, .plainText], isTargeted: $over) { items in
                guard !job.writing else { return false }
                AnyJob.address(from: items) { use($0) }
                return true
            }
            if !problem.isEmpty { Text(problem).font(.system(size: 11)).foregroundStyle(.red) }
        }
        .foregroundStyle(Paper.ink)
        .onChange(of: text) { _ in problem = "" }
    }
    private func go(_ s: String) { use(AnyJob.webAddress(in: s)) }
    private func use(_ u: URL?) {
        guard let u else { problem = "That is not a web address. Copy the link of the job page and try again."; return }
        guard !job.writing else { return }
        text = ""; problem = ""
        job.jump = true; opened(); job.drop(u)
    }
}
