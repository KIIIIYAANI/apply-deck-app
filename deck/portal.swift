// Apply Portal — the job's application page opened inside Apply Deck.
// - As soon as a form appears (also inside frames, like iCIMS), Apply Deck fills everything it can:
//   your details, dropdowns and choices it knows the answer to, saved answers, résumé and cover letter.
// - Whatever is still empty goes into the question deck: swipe through, answer (or dictate), and each answer
//   goes straight onto the page and is saved for future applications.
// - It never ticks agreements for you, never touches bot checks, and never presses Submit.
// - The form is copied when you press the site's Submit, so the Sent tab can show what you sent.
import SwiftUI
import AppKit
import WebKit

/// One box or question on the form, as the page engine reports it.
struct FormField: Codable, Identifiable, Hashable {
    let key: String, frame: String, kind: String, label: String
    var required: Bool, filled: Bool
    var options: [String]?
    var consent: Bool?
    var section: String?, hint: String?, site: String?   // where the box sits, and the site's own help text
    var near: Bool? = nil   // the question was read from the text beside the box, not from a label
    var id: String { key }
    var isChoice: Bool { ["select", "radio", "check", "combo"].contains(kind) }
    var isConsent: Bool { consent ?? false }
    var title: String {
        let t = label.replacingOccurrences(of: "[*✱]", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "The site does not say what this box is for" : t
    }
    var isUnnamed: Bool { label.trimmingCharacters(in: CharacterSet(charactersIn: "*✱ \n")).isEmpty }
    /// A long question ("Tell us about a time you emailed…") is not a request for your email address.
    var isLong: Bool { title.count > 60 || (kind == "textarea" && title.count > 30) }
}

/// A plan for one box: type this, or pick the first option matching these patterns (typing first to search).
enum Decision { case text(String); case choice([String], type: String?) }

/// Passes page messages on without keeping the portal alive.
@MainActor
final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: Portal?
    init(_ t: Portal) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { target?.received(m) }
}

@MainActor
final class Portal: NSObject, ObservableObject, WKUIDelegate, WKNavigationDelegate, NSWindowDelegate {
    static var open: [String: Portal] = [:]

    @Published var card: Card        // in Browse, this changes with the job that is open
    let browse: Bool
    // Browse only (see browse.swift)
    @Published var queue: [Card] = []
    @Published var at = 0
    @Published var fileFit = FileFit.prepared
    @Published var jobText = ""
    @Published var unsure = false     // the page does not say which job it is for
    @Published var browseNote = ""
    var identifyTask: Task<Void, Never>?, makeTask: Task<Void, Never>?
    private var urlWatch: NSKeyValueObservation?
    let basics: [[String]]
    let web: WKWebView
    weak var store: Store?
    private(set) var window: NSWindow?
    @Published var address = ""
    @Published var loading = false
    @Published var fill: Progress?
    @Published var lastAttach = ""
    @Published var questions: [FormField] = []   // left for you: required first
    @Published var showDeck = false
    @Published var applied: AppliedJob?       // you already applied to this job: nothing is filled or made by itself
    @Published var justMarked = false         // the site confirmed it, so the app marked it: offer Undo
    private var watchTask: Task<Void, Never>?
    @Published var problem: String?           // why the page is blank, shown over the page
    private var slowTimer: Task<Void, Never>?

    let world = WKContentWorld.world(name: "deck")   // the engine's sealed-off script space
    private var frames: [String: WKFrameInfo] = [:]
    private var running = false, rerun = false
    private var autoTask: Task<Void, Never>?
    private var opened = Set<String>()        // dropdowns already opened to read their choices
    private var asked = Set<String>()         // questions already shown in the deck
    private var options: [String: [String]] = [:]

    static func show(_ c: Card, store: Store) {
        if let p = open[c.id], let w = p.window { w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        guard Privacy.shared.allow(.applySites, for: "open the \(c.company) application") else {
            if let u = URL(string: c.applyUrl) { NSWorkspace.shared.open(u) }   // work-around: your own browser
            store.message = "Opened in your own browser (Apply window is off in Privacy). Use Copy in Your details."
            return
        }
        let p = Portal(card: c, basics: Details.shared.pairs)
        p.store = store
        p.applied = ApplyLog.shared.match(c)
        open[c.id] = p
        p.makeWindow()
    }

    /// Goes straight to the application form where the site has one (not the job description).
    static func applyURL(_ s: String) -> URL? {
        guard var u = URLComponents(string: s), let host = u.host else { return URL(string: s) }
        if host.contains("icims.com"), u.path.hasSuffix("/job"), !(u.query ?? "").contains("mode=apply") {
            u.queryItems = (u.queryItems ?? []) + [URLQueryItem(name: "mode", value: "apply"), URLQueryItem(name: "apply", value: "yes")]
        } else if host == "jobs.lever.co", !u.path.hasSuffix("/apply") {
            u.path += "/apply"
        } else if host == "jobs.ashbyhq.com", !u.path.hasSuffix("/application"), u.path.split(separator: "/").count == 2 {
            u.path += "/application"
        }
        return u.url
    }

    private static var engine: String {
        let bundled = Bundle.main.path(forResource: "engine", ofType: "js")
        let path = bundled ?? "\(Paths.root)/deck/engine.js"
        return (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    init(card: Card, basics: [[String]], browse: Bool = false) {
        self.browse = browse
        self.card = card
        self.basics = basics
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()   // keeps sign-ins on this Mac only
        let scripts = WKUserContentController()
        scripts.addUserScript(WKUserScript(source: Portal.engine, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: WKContentWorld.world(name: "deck")))
        cfg.userContentController = scripts
        web = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        scripts.add(WeakHandler(self), contentWorld: world, name: "deck")
        web.uiDelegate = self
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        if browse {   // many job sites change the page without loading a new one
            urlWatch = web.observe(\.url) { [weak self] _, _ in Task { @MainActor [weak self] in self?.address = self?.web.url?.absoluteString ?? ""; self?.identifySoon() } }
        } else if let u = Portal.applyURL(card.applyUrl) { web.load(URLRequest(url: u)); address = u.absoluteString }
    }

    func makeWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 880),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = browse ? "Browse jobs" : "Apply: \(card.company) — \(card.title)"
        w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingController(rootView: PortalView(portal: self))
        host.sizingOptions = []
        w.contentViewController = host
        w.setContentSize(NSSize(width: 1240, height: 880))
        w.minSize = NSSize(width: 860, height: 520)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.collectionBehavior = [.managed, .participatesInCycle, .fullScreenPrimary]
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }
    /// The Apply window you used last. "Fill" in Your details puts values there.
    private(set) static weak var active: Portal?
    func windowDidBecomeKey(_ n: Notification) { Portal.active = self }

    /// Fill from Your details: the box you clicked last on the page; if none, the empty box whose label matches.
    /// Returns a short note for the status line.
    static func fill(label: String, value: String) async -> String {
        guard let p = active ?? open.values.first else { return "Open an Apply window first, then click the box to fill." }
        guard await MainActor.run(body: { Privacy.shared.allow(.autofill, for: "fill \(label)") }) else { return "Fill is off in Privacy. Use Copy, then paste." }
        var best: (String, Double)? = nil
        for key in Array(p.frames.keys) {
            if let t = await p.call(key, "return window.__deck ? window.__deck.focusedAt() : 0;") as? Double, t > 0, t > (best?.1 ?? 0) { best = (key, t) }
        }
        if let (key, _) = best, (await p.call(key, "return window.__deck.fillFocused(v);", ["v": value]) as? Bool) == true {
            return "Filled \(label) into the box you clicked last."
        }
        for key in Array(p.frames.keys) {
            if (await p.call(key, "return window.__deck ? window.__deck.fillLabel(l, v) : false;", ["l": label, "v": value]) as? Bool) == true {
                return "Filled the \(label) box."
            }
        }
        return "No box to fill. Click the box on the page first, then press Fill."
    }

    func windowWillClose(_ n: Notification) {
        autoTask?.cancel(); slowTimer?.cancel(); watchTask?.cancel()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "deck", contentWorld: world)
        identifyTask?.cancel(); makeTask?.cancel(); urlWatch = nil
        Portal.open[browse ? "browse" : card.id] = nil
    }

    // MARK: Page events

    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) {
        loading = true; problem = nil
        slowTimer?.cancel()
        slowTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, !Task.isCancelled, self.loading else { return }
            self.problem = "The job site is slow to answer. Wait a little more, or open the page in your browser."
        }
    }
    func webView(_ w: WKWebView, didCommit n: WKNavigation!) { frames.removeAll(); opened.removeAll() }   // a new page: its frames will say hello again
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        loading = false; slowTimer?.cancel(); address = w.url?.absoluteString ?? address
        problem = Portal.isPersonCheck(w.title) ? Portal.checkNote : nil
        identifySoon()
    }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { failed(e) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { failed(e) }
    private func failed(_ e: Error) {
        loading = false; slowTimer?.cancel()
        if (e as NSError).code == NSURLErrorCancelled { return }   // a new page replaced it: not a problem
        problem = "The page did not load (\(e.localizedDescription)). Press Try again, or open it in your browser."
    }
    /// Cloudflare and similar "are you a person" pages. Only you can complete these.
    static func isPersonCheck(_ title: String?) -> Bool {
        let t = (title ?? "").lowercased()
        return t.contains("just a moment") || t.contains("attention required") || t.contains("verify you are human") || t.contains("security check")
    }
    static let checkNote = "This job board checks for a person first. If you see a check box on the page, complete it yourself. If the page stays blank, open it in your browser."

    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if a.targetFrame == nil { w.load(a.request) }   // links that open a new tab load here instead
        return nil
    }

    /// The site's Attach / Upload button: offer this job's files.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let has = { (p: String) in !p.isEmpty && FileManager.default.fileExists(atPath: p) }
        let a = NSAlert()
        a.messageText = "Attach which file?"
        a.informativeText = "The site is asking for a file. Pick the one this box is for (check its label: Resume/CV or Cover letter)."
        let resume = a.addButton(withTitle: "Resume")
        let letter = a.addButton(withTitle: "Cover letter")
        a.addButton(withTitle: "Another file…")
        a.addButton(withTitle: "Cancel")
        resume.isEnabled = has(card.resume); letter.isEnabled = has(card.letter)
        guard let win = window else { completionHandler(nil); return }
        a.beginSheetModal(for: win) { [weak self] r in
            guard let self else { completionHandler(nil); return }
            switch r {
            case .alertFirstButtonReturn: self.lastAttach = "Resume attached"; completionHandler([URL(fileURLWithPath: self.card.resume)])
            case .alertSecondButtonReturn: self.lastAttach = "Cover letter attached"; completionHandler([URL(fileURLWithPath: self.card.letter)])
            case .alertThirdButtonReturn:
                let p = NSOpenPanel()
                p.allowsMultipleSelection = parameters.allowsMultipleSelection
                p.directoryURL = URL(fileURLWithPath: self.card.folder.isEmpty ? NSHomeDirectory() : self.card.folder)
                p.beginSheetModal(for: win) { completionHandler($0 == .OK ? p.urls : nil) }
            default: completionHandler(nil)
            }
        }
    }

    // MARK: Messages from the page engine

    func received(_ m: WKScriptMessage) {
        guard let body = m.body as? [String: Any], let type = body["type"] as? String, let frame = body["frame"] as? String else { return }
        frames[frame] = m.frameInfo
        switch type {
        case "hello", "grew":
            // While browsing, only a real application form is filled: not a search box, and never for an unknown job.
            let n = body["inputs"] as? Int ?? 0
            if browse ? (n >= 4 && !card.isNone && !unsure && Browse.mayRead(web.url)) : n > 0, applied == nil { scheduleAuto() }
        case "snap":
            if card.isNone { break }
            let list = (body["fields"] as? [[String: String]] ?? []).compactMap { d in d["label"].flatMap { l in d["value"].map { FieldValue(label: l, value: $0) } } }
            Submissions.saveForm(card, fields: list, url: body["url"] as? String ?? "")
            submitPressed(on: body["url"] as? String ?? "", saidBefore: body["done"] as? Bool ?? false)
        default: break
        }
    }
    /// Sign-up, sign-in and profile pages have Submit buttons too, but they are not applications.
    static func isAccountPage(_ s: String) -> Bool {
        s.lowercased().range(of: #"(sign-?_?up|sign-?_?in|log-?_?in|register|registration|my-?profile|/profile|/account|password|subscribe|newsletter)"#, options: .regularExpression) != nil
    }
    /// You pressed the site's Submit. If the site then says it has your application, the job is marked as sent (with Undo). Otherwise the card asks you.
    private func submitPressed(on page: String, saidBefore: Bool) {
        let c = card
        guard applied == nil, !c.isNone, !unsure, !Portal.isAccountPage(page) else { return }
        ApplyLog.shared.askLater(c)
        watchTask?.cancel()
        guard !saidBefore else { return }
        watchTask = Task { [weak self] in
            for wait in [2.0, 3.0, 5.0, 10.0] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard !Task.isCancelled, let self, self.applied == nil, self.card.id == c.id else { return }
                for key in Array(self.frames.keys) {
                    if (await self.call(key, "return window.__deck ? window.__deck.saysApplied() : false;") as? Bool) == true, self.card.id == c.id, self.applied == nil { self.justMarked = true; self.setSent(); return }
                }
            }
        }
    }
    /// Marks the job as sent without reading the form again: the copy was saved when you pressed Submit.
    private func setSent() {
        store?.mark(card, sent: true)
        if card.isWeb { AnyJob.shared.markSent(url: card.listingUrl ?? card.applyUrl) }
        applied = ApplyLog.shared.match(card)
    }
    func undoSent() { store?.mark(card, sent: false); applied = nil; justMarked = false }
    func differentJob() { ApplyLog.shared.notSame(card); applied = nil }
    func fillAgain() { if frames.count > 0, fill != nil { scheduleAuto() } }
    /// Fill shortly after a form appears or grows (waits for the page to settle).
    private func scheduleAuto() {
        autoTask?.cancel()
        autoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.fillDetails(auto: true)
        }
    }

    // MARK: Talking to the engine

    @discardableResult
    private func call(_ frame: String, _ js: String, _ args: [String: Any] = [:]) async -> Any? {
        guard let info = frames[frame] else { return nil }
        do { return try await web.callAsyncJavaScript(js, arguments: args, in: info, contentWorld: world) }
        catch { return nil }
    }
    private struct ScanResult: Decodable { let frame: String; let fields: [FormField] }

    /// Reads the form in every frame. Frames that went away are forgotten.
    private func scanAll() async -> [FormField] {
        var all: [FormField] = [], seen = Set<String>()
        for key in Array(frames.keys) {
            guard let raw = await call(key, "if (!window.__deck) return 'null'; return JSON.stringify({frame: window.__deck.frameId, fields: window.__deck.scan()});") as? String,
                  let r = try? JSONDecoder().decode(ScanResult.self, from: Data(raw.utf8)) else { frames[key] = nil; continue }
            if r.frame != key { frames[r.frame] = frames[key]; frames[key] = nil }   // the frame loaded a new page
            guard seen.insert(r.frame).inserted else { continue }
            all += r.fields.map { f in var f = f; if f.options?.isEmpty ?? true, let o = options[f.title] { f.options = o }; return f }
        }
        return all
    }

    /// A real mouse click on the page, for dropdowns that ignore pretend clicks.
    private func click(_ f: FormField) async {
        guard let raw = await call(f.frame, "return JSON.stringify(await window.__deck.rect(k));", ["k": f.key]) as? String,
              let d = raw.data(using: .utf8), let pt = try? JSONDecoder().decode([String: Double].self, from: d),
              let x = pt["x"], let y = pt["y"], let win = window else { return }
        win.makeFirstResponder(web)
        let p = web.isFlipped ? NSPoint(x: x, y: y) : NSPoint(x: x, y: web.bounds.height - y)
        let wp = web.convert(p, to: nil)
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: t, location: wp, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseDown ? 1 : 0) else { continue }
            if t == .leftMouseDown { web.mouseDown(with: e) } else { web.mouseUp(with: e) }
        }
        try? await Task.sleep(nanoseconds: 350_000_000)
    }
    private func readOptions(_ f: FormField) async -> [String] {
        (await call(f.frame, "return JSON.stringify(window.__deck.openOptions(k));", ["k": f.key]) as? String)
            .flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
    }

    /// Puts one value into one box. Returns true if it took.
    private func put(_ d: Decision, into f: FormField) async -> Bool {
        switch d {
        case .text(let v):
            return await call(f.frame, "return window.__deck.setText(k, v);", ["k": f.key, "v": v]) as? Bool ?? false
        case .choice(let pats, let type):
            if f.kind == "combo" {
                await click(f)
                if let type { await call(f.frame, "return window.__deck.typeText(t);", ["t": type]); try? await Task.sleep(nanoseconds: 1_300_000_000) }
                let opts = await readOptions(f)
                if !opts.isEmpty && type == nil { options[f.title] = opts }
                if let pick = Portal.best(opts, pats), await call(f.frame, "return window.__deck.choose(k, t);", ["k": f.key, "t": pick]) as? Bool == true { return true }
                await call(f.frame, "window.__deck.close(k);", ["k": f.key])
                return false
            }
            guard let pick = Portal.best(f.options ?? [], pats) else { return false }
            let js = f.kind == "select" ? "return window.__deck.setSelect(k, t);" : "return window.__deck.setGroup(k, [t]);"
            return await call(f.frame, js, ["k": f.key, "t": pick]) as? Bool ?? false
        }
    }
    static func best(_ opts: [String], _ pats: [String]) -> String? {
        for p in pats {
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { continue }
            if let o = opts.first(where: { re.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }) { return o }
        }
        return nil
    }

    // MARK: Fill

    /// Fills every box it can, attaches the files, then lines up what's left as questions for you.
    func fillDetails(auto: Bool = false) {
        if running { rerun = true; return }
        guard Privacy.shared.allow(.autofill, for: "fill the \(card.company) form", askAgain: !auto) else { return }
        running = true
        Task {
            fill = Progress(pct: 3, text: "Reading the form")
            let fields = await scanAll()
            let todo = fields.filter { !$0.filled && $0.kind != "file" && !$0.isConsent }
            let plan = todo.compactMap { f in decide(f).map { (f, $0) } }
            var done = 0
            for (n, (f, d)) in plan.enumerated() {
                fill = Progress(pct: 5 + Double(n) / Double(max(plan.count, 1)) * 75, text: "Filling \(n + 1) of \(plan.count): \(f.title.prefix(42))")
                if await put(d, into: f) { done += 1 }
                try? await Task.sleep(nanoseconds: 220_000_000)
            }
            fill = Progress(pct: 84, text: "Attaching your resume and cover letter")
            // While browsing, only files made for this job go on by themselves. Press Fill to use your ready resume.
            let hold = browse && (unsure || (auto && fileFit == .general))
            let attached = hold ? [] : await attachFiles()
            // Dropdowns nobody has an answer for: open each once to read its choices, so the deck can show them as buttons.
            var after = await scanAll()
            for f in after where f.kind == "combo" && !f.filled && (f.options ?? []).isEmpty && !opened.contains(f.title) {
                opened.insert(f.title)
                fill = Progress(pct: 90, text: "Reading the choices for: \(f.title.prefix(40))")
                await click(f)
                let o = await readOptions(f)
                if !o.isEmpty { options[f.title] = o }
                await call(f.frame, "window.__deck.close(k);", ["k": f.key])
            }
            if !opened.isEmpty { after = await scanAll() }
            let left = after.filter { !$0.filled && $0.kind != "file" }
            questions = left.filter { $0.required || $0.isConsent } + left.filter { !$0.required && !$0.isConsent }
            await saveSnapshot()

            if fields.isEmpty && attached.isEmpty {
                fill = auto ? nil : Progress(pct: 100, text: "No form on this page yet. Press the site's Apply button; I fill the form as soon as it opens.")
            } else {
                let req = questions.filter(\.required).count
                var t = "Filled \(done) answers (outlined green)."
                if hold { t += " No files attached yet: make them for this job, or press Fill to use your ready resume." }
                if !attached.isEmpty { t += " Attached your \(attached.joined(separator: " and "))." }
                t += questions.isEmpty ? " Nothing left: check the page, then press Submit yourself." : " \(questions.count) left for you (\(req) required): answer them in the question cards."
                fill = Progress(pct: 100, text: t)
                // Bring up the question cards when new required questions turned up.
                let fresh = questions.filter { $0.required && !asked.contains($0.title) }
                if !fresh.isEmpty { fresh.forEach { asked.insert($0.title) }; showDeck = true }
            }
            running = false
            if rerun { rerun = false; fillDetails(auto: true) }
        }
    }

    /// What goes in a box. nil = it goes to the question cards.
    private func decide(_ f: FormField) -> Decision? {
        if f.isUnnamed { return nil }
        let l = f.title.lowercased()
        let saved = AnswerBank.shared.lookup(f.title, company: card.company)
        if f.isChoice {
            if f.kind == "combo", (l.contains("location") || l.contains("city")), !l.contains("relocat") {
                let city = basic("City").components(separatedBy: ",").first ?? ""
                return city.isEmpty ? nil : .choice([NSRegularExpression.escapedPattern(for: city)], type: city + ", " + String(Place.abbr.prefix(1)))
            }
            if let s = saved { return .choice(["^" + NSRegularExpression.escapedPattern(for: s) + "$", NSRegularExpression.escapedPattern(for: s)], type: nil) }
            if !(f.near ?? false) || l.count <= 200, let pats = Portal.rule(l, required: f.required) {
                let searchable = f.kind == "combo" && (l.hasPrefix("country") || l.hasPrefix("state"))
                return .choice(pats, type: searchable ? (l.hasPrefix("country") ? Place.country : Place.state) : nil)
            }
            return nil
        }
        if let v = value(for: f.title, contact: !f.isLong) { return .text(v) }
        if let s = saved { return .text(s) }
        return nil
    }

    /// Answers you already gave (Your details). Patterns are tried in order against the choices.
    static func rule(_ l: String, required: Bool) -> [String]? {
        let has = { (s: String) in l.contains(s) }
        if let k = FormAnswers.key(l) { return FormAnswers.patterns(k, required: required) }
        if has("time zone") || has("timezone") { return Place.zonePatterns }
        if l.hasPrefix("country") || has("country of residence") || has("which country") {
            let c = Place.country
            if c.isEmpty { return nil }
            if c != "United States" { return ["^" + NSRegularExpression.escapedPattern(for: c.lowercased()) + "\\b"] }
            return ["^united states( of america)?$", "^usa?$", "united states"]
        }
        if l.hasPrefix("state") || has("state of residence") || has("which state") { 
            return Place.state.isEmpty ? nil : ["^\(Place.state.lowercased())$", "^\(Place.abbr.lowercased())$"]
         }
        return nil
    }

    private func basic(_ key: String) -> String {
        basics.first { $0.first?.lowercased() == key.lowercased() }.flatMap { $0.count > 1 ? $0[1] : nil } ?? ""
    }
    /// What goes in a text box, judged from its label. nil = not known.
    private func value(for label: String, contact: Bool = true) -> String? {
        let l = label.lowercased()
        let name = basic("Name"), parts = name.split(separator: " ").map(String.init)
        let pick: (String) -> String? = { $0.isEmpty ? nil : $0 }
        if contact {
        if l.contains("preferred") || l.contains("pronoun") || l.contains("reference") || l.contains("referr") { return nil }
        if l.contains("first name") || l.contains("given name") || l == "first" { return pick(parts.first ?? "") }
        if l.contains("last name") || l.contains("family name") || l.contains("surname") || l == "last" { return pick(parts.count > 1 ? parts.last! : "") }
        if l == "name" || l.contains("full name") || l.contains("legal name") || l == "your name" { return pick(name) }
        if l.contains("email") { return pick(basic("Email")) }
        if l.contains("phone") || l.contains("mobile") || l.contains("cell") { return pick(basic("Phone")) }
        if (l.contains("city") || l.hasPrefix("location") || l.contains("where are you located")) && !l.contains("relocat") { return pick(basic("City")) }
        }
        // Prepared answers for this job: match on the question's main words.
        let words = { (s: String) in Set(s.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 3 }) }
        let lw = words(l)
        var best: (Double, String)?
        for a in card.answers where !a.you && !a.a.isEmpty {
            let qw = words(a.q); guard !qw.isEmpty else { continue }
            let score = Double(qw.intersection(lw).count) / Double(qw.count)
            if score >= 0.6, score > (best?.0 ?? 0) { best = (score, a.a) }
        }
        return best?.1
    }

    // MARK: Files

    /// Puts the résumé and cover letter into the form's upload boxes (in whichever frame has them).
    func attachFiles() async -> [String] {
        let file = { (p: String) -> [String: String]? in
            guard !p.isEmpty, let d = FileManager.default.contents(atPath: p) else { return nil }
            return ["b64": d.base64EncodedString(), "name": (p as NSString).lastPathComponent]
        }
        var files: [String: Any] = [:]
        if let r = file(card.resume) { files["resume"] = r }
        if let l = file(card.letter) { files["letter"] = l }
        guard !files.isEmpty else { return [] }
        var out: [String] = []
        for key in Array(frames.keys) {
            if let raw = await call(key, "return JSON.stringify(window.__deck.attach(files));", ["files": files]) as? String,
               let list = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)) {
                out += list.map { $0 == "letter" ? "cover letter" : $0 }
            }
        }
        if !out.isEmpty { lastAttach = out.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " and ") + " attached" }
        return out
    }

    // MARK: Question cards

    /// Your answer from the question cards: onto the page, and saved for next time.
    func answer(_ f: FormField, with values: [String], remember: Bool) async -> Bool {
        guard let first = values.first, !first.isEmpty else { return false }
        var ok: Bool
        if f.kind == "check" {
            ok = await call(f.frame, "return window.__deck.setGroup(k, t);", ["k": f.key, "t": values]) as? Bool ?? false
        } else if f.isChoice {
            let exact = "^" + NSRegularExpression.escapedPattern(for: first) + "$"
            ok = await put(.choice([exact], type: nil), into: f)
            if !ok && f.kind == "combo" { ok = await put(.choice([exact], type: first), into: f) }   // long lists: search for it
        } else {
            ok = await put(.text(first), into: f)
        }
        if ok {
            if remember, !f.isUnnamed, Privacy.shared.allow(.remember, for: "save your answer to \"\(f.title.prefix(40))\"", askAgain: false) { AnswerBank.shared.save(q: f.title, a: values.joined(separator: ", "), company: card.company); Details.shared.refresh() }
            questions.removeAll { $0.key == f.key }
            await saveSnapshot()
        }
        return ok
    }
    func skip(_ f: FormField) {
        guard let i = questions.firstIndex(of: f) else { return }
        questions.append(questions.remove(at: i))
    }
    func leaveBlank(_ f: FormField) { questions.removeAll { $0.key == f.key } }
    func leaveOptionalBlank() { questions.removeAll { !$0.required && !$0.isConsent } }
    func reveal(_ f: FormField) { Task { await call(f.frame, "return window.__deck.reveal(k);", ["k": f.key]) } }

    // MARK: Record of what was sent

    private func saveSnapshot() async {
        if card.isNone { return }
        var all: [FieldValue] = []
        for key in Array(frames.keys) {
            if let raw = await call(key, "return JSON.stringify(window.__deck.snapshot());") as? String,
               let list = try? JSONDecoder().decode([FieldValue].self, from: Data(raw.utf8)) { all += list }
        }
        Submissions.saveForm(card, fields: all, url: web.url?.absoluteString ?? "")
    }
    func markSent() {
        Task {
            await saveSnapshot()
            justMarked = true; setSent()
        }
    }
}

struct WebHost: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}

struct PortalView: View {
    @ObservedObject var portal: Portal
    var card: Card { portal.card }
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button { portal.web.goBack() } label: { Image(systemName: "chevron.left") }.help("Back")
                    Button { portal.web.goForward() } label: { Image(systemName: "chevron.right") }.help("Forward")
                    Button { portal.web.reload() } label: { Image(systemName: "arrow.clockwise") }.help("Reload")
                    if portal.loading { ProgressView().controlSize(.small) }
                    if portal.browse { BrowseBar(portal: portal) } else {
                        Text(portal.address).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                    }
                    Button("Open in my browser") { if let u = portal.web.url ?? URL(string: card.applyUrl) { NSWorkspace.shared.open(u) } }
                        .help("For sites that need Google sign-in or don't work here")
                }
                .controlSize(.small)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Paper.sheet)
                Divider()
                WebHost(web: portal.web)
                    .overlay(alignment: .top) {
                        if let msg = portal.problem {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                Text(msg).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Button("Try again") { portal.problem = nil; if portal.web.url == nil, let u = Portal.applyURL(card.applyUrl) { portal.web.load(URLRequest(url: u)) } else { portal.web.reload() } }
                                Button("Open in my browser") { if let u = portal.web.url ?? URL(string: card.applyUrl) { NSWorkspace.shared.open(u) } }
                                    .buttonStyle(.borderedProminent).tint(Paper.limeEdge)
                            }
                            .controlSize(.small)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color(red: 1, green: 0.96, blue: 0.86)))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.5)))
                            .padding(12)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if portal.showDeck {
                            QuestionDeckView(portal: portal).padding(.bottom, 22).transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.company).font(.system(size: 15, weight: .bold))
                        Text(card.title).font(.system(size: 11)).opacity(0.75)
                        if !card.pay.isEmpty { Text(card.pay).font(.system(size: 12, weight: .bold)).padding(.top, 2) }
                    }
                    if let a = portal.applied { AppliedNote(portal: portal, entry: a) }
                    VStack(alignment: .leading, spacing: 6) {
                        Button { portal.fillDetails() } label: { Label("Fill everything I can", systemImage: "wand.and.stars") }
                            .buttonStyle(.borderedProminent).tint(Paper.limeEdge)
                            .disabled(portal.fill.map { $0.pct < 100 && !$0.failed } ?? false)
                        if let f = portal.fill { ProgressRow(p: f) }
                        Text("Runs by itself whenever a form opens: your details, dropdowns and choices I know, saved answers, resume and cover letter. Agreements, bot checks and Submit are always left to you.")
                            .font(.system(size: 10)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
                    }
                    if !portal.questions.isEmpty {
                        Button { withAnimation { portal.showDeck = true } } label: {
                            let req = portal.questions.filter(\.required).count
                            Label("Question cards: \(portal.questions.count) left\(req > 0 ? " (\(req) required)" : "")", systemImage: "rectangle.stack.fill")
                        }
                        .buttonStyle(.bordered)
                    }
                    if portal.browse { BrowseFiles(portal: portal) } else { VStack(alignment: .leading, spacing: 6) {
                        Text("Files").font(.system(size: 12, weight: .semibold))
                        if !portal.lastAttach.isEmpty { Label(portal.lastAttach, systemImage: "checkmark.circle.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Paper.limeEdge) }
                        Text("Attached for you when the form has upload boxes. If one still shows no file, click its Attach button and pick Resume or Cover letter, or drag a tile onto it.")
                            .font(.system(size: 10)).opacity(0.75).fixedSize(horizontal: false, vertical: true)
                        FileTile(label: "Resume", path: card.resume, symbol: "doc.text")
                        FileTile(label: "Cover letter", path: card.letter, symbol: "envelope")
                    } }
                    Divider()
                    Button(portal.applied != nil ? "Already marked sent" : "I submitted it: mark sent ✓") { portal.markSent() }
                        .disabled(portal.applied != nil || card.isNone)
                        .controlSize(.small)
                    Text("A copy of everything on the form is kept for the Sent tab.").font(.system(size: 9)).opacity(0.6)
                }
                .padding(14)
            }
            .frame(width: 270)
            .background(Color(red: 0.90, green: 0.98, blue: 0.75))
        }
        .foregroundStyle(Paper.ink)
        .environment(\.colorScheme, .light)
    }
}

/// Beside the page: this job is already on your list.
struct AppliedNote: View {
    @ObservedObject var portal: Portal
    let entry: AppliedJob
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(portal.justMarked ? "Marked as applied" : "You already applied to this job", systemImage: "checkmark.circle.fill").font(.system(size: 12, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            Text(portal.justMarked ? "It is in Sent, and grey in your job list." : "Sent \(entry.date). The app does not fill this form by itself.").font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            if portal.justMarked { Button("Undo") { portal.undoSent() } }
            else if entry.id != portal.card.id { Button("This is a different job") { portal.differentJob() } }
        }
        .controlSize(.small).foregroundStyle(Color(white: 0.25)).padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.86)))
    }
}

/// Your state and time zone, read from Your details ("City" = "Town, ST" and "time zone"), so a move is one change.
@MainActor
enum Place {
    private static func detail(_ key: String) -> String {
        Details.shared.pairs.first { $0.first?.lowercased() == key }.flatMap { $0.count > 1 ? $0[1] : nil } ?? ""
    }
    static var abbr: String {
        let a = detail("city").components(separatedBy: ",").dropFirst().first?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
        return names[a] == nil ? "" : a
    }
    static var state: String { names[abbr] ?? "" }
    /// Your country, from Your details. A US state in your city means the United States.
    static var country: String {
        let c = detail("country")
        if ["us", "usa", "u.s.", "united states", "united states of america"].contains(c.lowercased()) { return "United States" }
        return c.isEmpty && !abbr.isEmpty ? "United States" : c
    }
    static var zonePatterns: [String]? {
        let z = detail("time zone").lowercased()
        for (word, c) in [("eastern", "e"), ("central", "c"), ("mountain", "m"), ("pacific", "p")] where z.contains(word) {
            return [word, "^\(c)st\\b", "^\(c)t\\b", "\\(\(c)t\\)", "^\(c)dt\\b"]
        }
        return nil
    }
    private static let names: [String: String] = [
        "AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas", "CA": "California", "CO": "Colorado", "CT": "Connecticut",
        "DE": "Delaware", "DC": "District of Columbia", "FL": "Florida", "GA": "Georgia", "HI": "Hawaii", "ID": "Idaho", "IL": "Illinois",
        "IN": "Indiana", "IA": "Iowa", "KS": "Kansas", "KY": "Kentucky", "LA": "Louisiana", "ME": "Maine", "MD": "Maryland",
        "MA": "Massachusetts", "MI": "Michigan", "MN": "Minnesota", "MS": "Mississippi", "MO": "Missouri", "MT": "Montana", "NE": "Nebraska",
        "NV": "Nevada", "NH": "New Hampshire", "NJ": "New Jersey", "NM": "New Mexico", "NY": "New York", "NC": "North Carolina",
        "ND": "North Dakota", "OH": "Ohio", "OK": "Oklahoma", "OR": "Oregon", "PA": "Pennsylvania", "RI": "Rhode Island",
        "SC": "South Carolina", "SD": "South Dakota", "TN": "Tennessee", "TX": "Texas", "UT": "Utah", "VT": "Vermont", "VA": "Virginia",
        "WA": "Washington", "WV": "West Virginia", "WI": "Wisconsin", "WY": "Wyoming",
    ]
}
