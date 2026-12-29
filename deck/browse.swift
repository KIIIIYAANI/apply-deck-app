// Browse: look through job listings inside Apply Deck. The resume and cover letter beside the page change to fit the job that is open.
// - A job you made files for: those files. A prepared job: its files. Any other job: your ready resume for that kind of work, at once and without AI.
// - "Make resume and letter" fits both to the open job (uses your AI). It can also run by itself for each job.
// The page is read on this Mac. Its text goes to your AI only when files are made. Sites that do not allow apps to read their pages are not read.
import SwiftUI
import AppKit
import WebKit
import CryptoKit

extension Card {
    func with(resume: String, letter: String, folder: String) -> Card {
        Card(id: id, company: company, title: title, track: track, pay: pay, callback: callback, fit: fit, postedAt: postedAt, postedSource: postedSource, sharedResume: sharedResume,
             applyUrl: applyUrl, status: status, resume: resume, letter: letter, folder: folder, answers: answers, summary: summary, keywords: keywords, listingUrl: listingUrl,
             industry: industry, payHourly: payHourly, volunteer: volunteer, creative: creative, quick: quick, life: life)
    }
    func with(id: String, resume: String, letter: String) -> Card {
        Card(id: id, company: company, title: title, track: track, pay: pay, callback: callback, fit: fit, postedAt: postedAt, postedSource: postedSource, sharedResume: sharedResume,
             applyUrl: applyUrl, status: status, resume: resume, letter: letter, folder: folder, answers: answers, summary: summary, keywords: keywords, listingUrl: listingUrl,
             industry: industry, payHourly: payHourly, volunteer: volunteer, creative: creative, quick: quick, life: life)
    }
    /// A job found while browsing, not one from the deck.
    static func web(url: String, company: String, title: String) -> Card {
        Card(id: "web-" + Browse.hash(url), company: company, title: title, track: Browse.track(title), pay: "", callback: nil, fit: nil, postedAt: nil, postedSource: nil, sharedResume: true,
             applyUrl: url, status: "scored", resume: "", letter: "", folder: "", answers: [], summary: nil, keywords: nil, listingUrl: url,
             industry: nil, payHourly: nil, volunteer: nil, creative: nil, quick: nil, life: nil)
    }
    var isWeb: Bool { id.hasPrefix("web-") }
    var isNone: Bool { id == "browse" }
    static let none = Card(id: "browse", company: "", title: "", track: "", pay: "", callback: nil, fit: nil, postedAt: nil, postedSource: nil, sharedResume: nil, applyUrl: "", status: "scored",
                           resume: "", letter: "", folder: "", answers: [], summary: nil, keywords: nil, listingUrl: nil, industry: nil, payHourly: nil, volunteer: nil, creative: nil, quick: nil, life: nil)
}

enum FileFit { case fitted, prepared, general }

/// What the page engine reads from a job page.
struct PageJob: Decodable { let title: String, company: String, text: String, page: String }

@MainActor
enum Browse {
    static let sites = [("Himalayas", "https://himalayas.app/jobs"), ("Remotive", "https://remotive.com/remote-jobs"), ("We Work Remotely", "https://weworkremotely.com/"), ("Jobicy", "https://jobicy.com/jobs"), ("Remote OK", "https://remoteok.com/")]

    nonisolated static func hash(_ s: String) -> String { SHA256.hash(data: Data(bare(s).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }
    /// The same kinds of jobs as trackOf in lib/tracks.mjs.
    nonisolated static func track(_ title: String) -> String {
        let t = title.lowercased(), has = { (re: String) in t.range(of: re, options: .regularExpression) != nil }
        if has("product support|technical|tech support|it support|help desk|solutions") { return "Technical support" }
        if has("tutor|design|writ|creative|video|content|social media|\\bai\\b") { return "Creative & AI" }
        if has("receptionist|administ|coordinator|operations|case |assistant|people") { return "Admin & operations" }
        if has("support|customer|service|care|success|client|representative|associate|specialist|onboarding|moderator") || hasSupportResume { return "Customer support" }
        return "Other"
    }
    nonisolated private static var hasSupportResume: Bool {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: Paths.root + "/data/tracks.json")), let t = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
        return t["Customer support"] != nil
    }
    /// An address without the parts that change between visits. Job numbers in the query are kept.
    nonisolated static func bare(_ s: String) -> String {
        guard let c = URLComponents(string: s), let host = c.host?.lowercased() else { return s.lowercased() }
        var path = c.path; while path.hasSuffix("/") { path.removeLast() }
        for end in ["/apply", "/application"] where path.hasSuffix(end) { path.removeLast(end.count) }
        let ids = (c.queryItems ?? []).filter { ["gh_jid", "ashby_jid", "jobid", "job_id", "jid", "jk", "id", "job"].contains($0.name.lowercased()) }.map { "\($0.name.lowercased())=\($0.value ?? "")" }.sorted().joined(separator: "&")
        return host.replacingOccurrences(of: "www.", with: "") + path.lowercased() + (ids.isEmpty ? "" : "?" + ids)
    }
    /// These sites do not allow apps to read their pages.
    nonisolated static func mayRead(_ u: URL?) -> Bool {
        guard let h = u?.host?.lowercased(), ["http", "https"].contains(u?.scheme ?? "") else { return false }
        return h.range(of: #"(^|\.)(linkedin|indeed|glassdoor|ziprecruiter)\."#, options: .regularExpression) == nil
    }
    nonisolated static func norm(_ s: String) -> String { s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") }
    nonisolated static func sameJob(_ c: Card, title: String, company: String) -> Bool {
        let a = norm(c.title), b = norm(title)
        guard !a.isEmpty, !b.isEmpty, a == b || a.contains(b) || b.contains(a) else { return false }
        let x = norm(c.company).replacingOccurrences(of: " ", with: ""), y = norm(company).replacingOccurrences(of: " ", with: "")
        return x.isEmpty || y.isEmpty || x.contains(y) || y.contains(x)
    }

    /// The best files on this Mac for a job. No AI.
    static func files(_ c: Card, deck: [Card]) -> (resume: String, letter: String, folder: String, fit: FileFit) {
        let there = { (p: String?) in (p ?? "").isEmpty || !FileManager.default.fileExists(atPath: p!) ? "" : p! }
        let urls = Set([c.listingUrl ?? "", c.applyUrl].filter { !$0.isEmpty }.map(bare))
        if let l = AnyJob.shared.letters.first(where: { !$0.url.isEmpty && urls.contains(bare($0.url)) }), !there(l.file).isEmpty {
            let r = there(l.resumeFile)
            return (r.isEmpty ? general(c, deck) : r, l.file, (l.file as NSString).deletingLastPathComponent, .fitted)
        }
        if c.prepared, !c.isWeb, let o = deck.first(where: { $0.id == c.id }), !there(o.resume).isEmpty { return (o.resume, there(o.letter), o.folder, .prepared) }
        return (c.isNone ? there(AnyJob.shared.resume?.path) : general(c, deck), "", "", .general)
    }
    /// The ready resume for this kind of job; otherwise the one you chose in Any job.
    private static func general(_ c: Card, _ deck: [Card]) -> String {
        deck.first { $0.sharedResume == true && $0.prepared && $0.track == c.track && FileManager.default.fileExists(atPath: $0.resume) }?.resume ?? AnyJob.shared.resume?.path ?? ""
    }
    /// The saved description of a job in the deck.
    static func savedListing(_ id: String) -> String {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: Paths.root + "/data/jobs.json")), let all = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let j = all[id] as? [String: Any] else { return "" }
        return (j["listing"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? j["text"] as? String ?? ""
    }
    /// Newest first, without sent and volunteer jobs.
    static func queue(_ cards: [Card]) -> [Card] {
        cards.filter { !$0.sent && ApplyLog.shared.match($0) == nil && !($0.volunteer ?? false) && !($0.listingUrl ?? $0.applyUrl).isEmpty }.sorted { ($0.postedAt ?? 0) > ($1.postedAt ?? 0) }
    }
}

// MARK: - The browser side of the Apply window

extension Portal {
    static func browse(store: Store) {
        if let p = open["browse"], let w = p.window { w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        guard Privacy.shared.allow(.applySites, for: "browse job listings in Apply Deck") else {
            store.message = "Browsing in Apply Deck is not allowed now. Use the Browser button on a job card instead."; return
        }
        let p = Portal(card: .none, basics: Details.shared.pairs, browse: true)
        p.store = store
        p.queue = Browse.queue(store.cards)
        open["browse"] = p
        p.makeWindow()
        if p.queue.isEmpty { p.go("https://himalayas.app/jobs") } else { p.step(to: 0) }
    }
    func step(to i: Int) {
        guard queue.indices.contains(i) else { return }
        at = i
        setJob(queue[i], text: Browse.savedListing(queue[i].id))
        go(queue[i].listingUrl.flatMap { $0.isEmpty ? nil : $0 } ?? queue[i].applyUrl)
    }
    func go(_ s: String) {
        guard let u = AnyJob.webAddress(in: s) else { browseNote = "That is not a web address."; return }
        browseNote = ""; address = u.absoluteString
        web.load(URLRequest(url: u))
    }

    /// Shows a job and its best files. text = the job description, for making files.
    func setJob(_ c: Card, text: String) {
        let changed = c.id != card.id
        if changed { questions = []; showDeck = false; lastAttach = ""; fill = nil; browseNote = "" }
        jobText = text; unsure = false
        apply(files: c)
        applied = ApplyLog.shared.match(card); if changed { justMarked = false }
        if changed { autoMakeSoon() }
    }
    private func apply(files c: Card) {
        let f = Browse.files(c, deck: store?.cards ?? [])
        fileFit = f.fit
        card = c.with(resume: f.resume, letter: f.letter, folder: f.folder)
    }
    /// New files were made or edited in Any job.
    func filesChanged() {
        guard browse else { return }
        let before = card.resume + card.letter
        apply(files: card)
        if before != card.resume + card.letter, fileFit == .fitted, !card.resume.isEmpty { fillAgain() }   // a form may be waiting for the files
    }

    /// Works out which job the open page is about. Waits for the page to settle, and looks again once for slow pages.
    func identifySoon() {
        guard browse else { return }
        identifyTask?.cancel()
        identifyTask = Task { [weak self] in
            for wait in [1.5, 3.0] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                if await self.identify() { return }
            }
        }
    }
    /// true = settled, no need to look again.
    func identify() async -> Bool {
        guard let u = web.url, !Portal.isPersonCheck(web.title) else { return false }
        let here = Browse.bare(u.absoluteString)
        // 1. A job in the deck, or one you made files for.
        if let c = store?.cards.first(where: { [$0.listingUrl ?? "", $0.applyUrl].contains { !$0.isEmpty && Browse.bare($0) == here } }) {
            if c.id != card.id { at = queue.firstIndex { $0.id == c.id } ?? at; setJob(c, text: Browse.savedListing(c.id)) }
            unsure = false; return true
        }
        if let l = AnyJob.shared.letters.first(where: { !$0.url.isEmpty && Browse.bare($0.url) == here }) {
            if !Browse.sameJob(card, title: l.title, company: l.company) { setJob(.web(url: l.url, company: l.company, title: l.title), text: "") }
            unsure = false
            if !jobText.isEmpty { return true }
        }
        // 2. Read the page, where the site allows it.
        guard Browse.mayRead(u) else {
            setJob(.none, text: ""); browseNote = "This site does not let apps read its pages. Copy the job description, then press Use copied description."; return true
        }
        guard let raw = try? await web.callAsyncJavaScript("return window.__deck ? JSON.stringify(window.__deck.readJob()) : null;", arguments: [:], in: nil, contentWorld: world) as? String,
              let j = try? JSONDecoder().decode(PageJob.self, from: Data(raw.utf8)), web.url == u else { return false }
        if !j.title.isEmpty {
            if !card.isNone, Browse.sameJob(card, title: j.title, company: j.company) {   // the same job on the employer's own site
                if jobText.count < 300 { jobText = j.text }
                unsure = false
            } else { setJob(.web(url: u.absoluteString, company: j.company, title: j.title), text: j.text) }
            return true
        }
        // 3. No job named here: an application step, a search page, a home page.
        if !card.isNone { unsure = !Browse.norm(j.page).contains(Browse.norm(card.title)) }
        return !unsure && !card.isNone
    }
    func forgetJob() { setJob(.none, text: "") }

    // MARK: Files for this job

    var canMake: Bool { !card.isNone && jobText.count >= 150 && fileFit != .fitted && applied == nil && !AnyJob.shared.writing }
    func makeFiles() {
        guard canMake else { return }
        browseNote = ""
        AnyJob.shared.make(url: card.listingUrl ?? card.applyUrl, company: card.company, title: card.title, text: jobText)
    }
    /// For sites that do not let apps read their pages: you copy the description yourself.
    func useCopied() {
        let t = (NSPasteboard.general.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 150 else { browseNote = "Copy the whole job description first, then press this button."; return }
        if card.isNone { setJob(.web(url: web.url?.absoluteString ?? "", company: "", title: "Job on this page"), text: t) } else { jobText = t }
        makeFiles()
    }
    /// With the switch on: makes files for a job after you have looked at it for a few seconds, so quick looks cost nothing.
    func autoMakeSoon() {
        makeTask?.cancel()
        guard browse, UserDefaults.standard.bool(forKey: "browseAuto"), !card.isNone, applied == nil, fileFit == .general else { return }
        let id = card.id
        makeTask = Task { [weak self] in
            for _ in 0..<60 {   // also waits while files for another job are being made
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled, let self, self.card.id == id, self.fileFit == .general else { return }
                if self.canMake && !self.unsure { self.makeFiles(); return }
            }
        }
    }
}

/// The top row of the browser: previous and next job, the address, and job sites.
struct BrowseBar: View {
    @ObservedObject var portal: Portal
    @State private var typed = ""
    var body: some View {
        HStack(spacing: 6) {
            Button { portal.step(to: portal.at - 1) } label: { Label("Previous job", systemImage: "arrow.left") }.disabled(portal.at < 1)
            Text(portal.queue.isEmpty ? "No jobs in the deck" : "Job \(portal.at + 1) of \(portal.queue.count)").font(.system(size: 11, weight: .medium)).monospacedDigit().fixedSize()
            Button { portal.step(to: portal.at + 1) } label: { Label("Next job", systemImage: "arrow.right") }.disabled(portal.at + 1 >= portal.queue.count)
                .keyboardShortcut("]", modifiers: .command).help("The next listing, newest first (⌘])")
            TextField("Web address", text: $typed).textFieldStyle(.roundedBorder).font(.system(size: 11)).onSubmit { portal.go(typed) }
            Menu("Job sites") { ForEach(Browse.sites, id: \.0) { s in Button(s.0) { portal.go(s.1) } } }.fixedSize()
        }
        .controlSize(.small)
        .onAppear { typed = portal.address }
        .onChange(of: portal.address) { typed = $0 }
    }
}

/// Beside the page: the files that fit the open job.
struct BrowseFiles: View {
    @ObservedObject var portal: Portal
    @ObservedObject private var any = AnyJob.shared
    @AppStorage("browseAuto") private var auto = false
    @State private var reading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if portal.card.isNone {
                Text("Open a job listing. The files here change to fit it.").font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            } else if portal.unsure {
                VStack(alignment: .leading, spacing: 4) {
                    Text("This page does not name the job. These files are for \(name).").font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                    Button("This is a different job") { portal.forgetJob() }.controlSize(.small)
                }.foregroundStyle(orange)
            }
            if portal.jobText.count >= 150 {
                Button { reading = true } label: { Label("Read the description", systemImage: "text.alignleft") }.controlSize(.small)
                    .help("The saved text of this job. Useful when the site shows a security check.")
                    .popover(isPresented: $reading, arrowEdge: .leading) {
                        ScrollView { Text(portal.jobText).font(.system(size: 13)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
                            .frame(width: 480, height: 560).environment(\.colorScheme, .light)
                    }
            }
            Label(status, systemImage: portal.fileFit == .general ? "doc" : "checkmark.seal.fill").font(.system(size: 11, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            FileTile(label: "Resume", path: portal.card.resume, symbol: "doc.text")
            FileTile(label: "Cover letter", path: portal.card.letter, symbol: "envelope")
            if portal.fileFit != .fitted {
                Button { portal.makeFiles() } label: { Label("Make resume and letter for this job", systemImage: "sparkles").fixedSize(horizontal: false, vertical: true) }
                    .buttonStyle(.borderedProminent).tint(Paper.limeEdge).controlSize(.small).disabled(!portal.canMake)
                    .help("Fits both to this job. Uses your AI.")
                if !any.writing, portal.jobText.count < 150 { Button("Use copied description") { portal.useCopied() }.controlSize(.small).help("Copy the job description on the page first") }
            }
            if any.writing {
                if let p = any.progress { ProgressRow(p: p) }
                Text(any.makingFor.isEmpty ? "Working on a job in Any job." : "For \(any.makingFor). You can keep browsing.").font(.system(size: 10)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
                Button("Stop") { any.stop() }.controlSize(.small)
            } else if let p = any.progress, p.failed, !any.makingFor.isEmpty {
                Text(p.text).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if portal.fileFit == .fitted {
                Button("Read and edit in Any job") { any.show(url: portal.card.listingUrl ?? portal.card.applyUrl); NotificationCenter.default.post(name: .openAnyJob, object: nil) }.controlSize(.small)
            }
            if !portal.browseNote.isEmpty { Text(portal.browseNote).font(.system(size: 11)).foregroundStyle(orange).fixedSize(horizontal: false, vertical: true) }
            Toggle("Make them for each job I open", isOn: $auto).toggleStyle(.checkbox).font(.system(size: 11))
                .help("Starts after you look at a job for 8 seconds. Uses your AI for every job, so it uses your limit faster.")
                .onChange(of: auto) { _ in portal.autoMakeSoon() }
        }
        .onReceive(any.$letters) { _ in DispatchQueue.main.async { portal.filesChanged() } }
    }
    private var orange: Color { Color(red: 0.65, green: 0.30, blue: 0) }
    private var name: String { [portal.card.title, portal.card.company].filter { !$0.isEmpty }.joined(separator: " at ") }
    private var status: String {
        switch portal.fileFit {
        case .fitted: return portal.card.resume.isEmpty ? "Letter ready, making the resume" : "Fitted to this job"
        case .prepared: return "Prepared for this job"
        case .general: return portal.card.isNone || portal.card.resume == any.resume?.path ? "Your main resume (no ready one for this kind of job)".replacingOccurrences(of: portal.card.isNone ? " (no ready one for this kind of job)" : "", with: "") : "Your ready resume for \(portal.card.track.lowercased()) jobs"
        }
    }
}
