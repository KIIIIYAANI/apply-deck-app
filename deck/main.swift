// Apply Deck — a deck of job cards that sits on top of your browser.
// Each card has its resume and cover letter as tiles you drag straight onto an application form,
// a pop-out Files window with big drag tiles, and the form answers with Copy buttons.
// Reads exports/applications/manifest.json from Résumé_GEN.
import SwiftUI
import AppKit

// MARK: - Data

struct Answer: Codable, Hashable { let q: String; let a: String; let you: Bool }
struct Card: Codable, Identifiable, Hashable {
    let id: String, company: String, title: String, track: String, pay: String
    let callback: Int?, fit: Int?
    let postedAt: Double?, postedSource: String?, sharedResume: Bool?
    let applyUrl: String, status: String, resume: String, letter: String, folder: String
    let answers: [Answer]
    let summary: String?, keywords: [String]?, listingUrl: String?
    let industry: String?, payHourly: Double?, volunteer: Bool?
    let creative: String?   // creative field ("Video & film", "Audio & music", ...) or empty
    let quick: Int?, life: Int?   // the two goals: Quick success and Lifestyle fit (0 to 99)
    var appliedAt: Double? = nil, foundAt: Double? = nil
    /// Found by a search in the last 24 hours: these go to the top.
    var isNew: Bool { guard !sent, let ms = foundAt else { return false }; return Date().timeIntervalSince1970 - ms / 1000 < 86400 }
    var sent: Bool { status == "applied" }
    /// false = found and scored, but the letter and answers aren't written yet (press Apply).
    var prepared: Bool { status != "scored" }
    /// Listed more than two weeks ago: these go to the bottom.
    var old: Bool { guard let ms = postedAt else { return false }; return Date().timeIntervalSince1970 - ms / 1000 > 14 * 86400 }
}
struct Progress: Equatable { var pct: Double; var text: String; var failed = false }
struct Manifest: Codable { let builtAt: Double; let basics: [[String]]; let cards: [Card] }

enum Paths {
    static let root: String = (Bundle.main.object(forInfoDictionaryKey: "ResumeGenRoot") as? String) ?? Bundle.main.bundleURL.deletingLastPathComponent().path
    static let node: String = (Bundle.main.object(forInfoDictionaryKey: "NodePath") as? String) ?? "/usr/local/bin/node"
    static var manifest: URL { URL(fileURLWithPath: root).appendingPathComponent("exports/applications/manifest.json") }
}

enum Paper {
    static let sheet = Color(red: 0.985, green: 0.978, blue: 0.94)
    static let rule = Color(red: 0.62, green: 0.76, blue: 0.90)
    static let margin = Color(red: 0.90, green: 0.55, blue: 0.58)
    static let lime = Color(red: 0.78, green: 0.95, blue: 0.40)
    static let limeEdge = Color(red: 0.45, green: 0.70, blue: 0.12)
    static let ink = Color(red: 0.10, green: 0.14, blue: 0.10)
}

@MainActor
final class Store: ObservableObject {
    @Published var cards: [Card] = []
    @Published var basics: [[String]] = []
    @Published var message = ""
    @Published var busy = false
    @Published var hasProfile = ProfileFile.exists

    func load() {
        hasProfile = ProfileFile.exists
        guard let data = try? Data(contentsOf: Paths.manifest),
              let m = try? JSONDecoder().decode(Manifest.self, from: data) else {
            message = ""; return
        }
        cards = m.cards; ApplyLog.shared.sync(m.cards); Details.shared.rebuild(profile: m.basics); basics = Details.shared.pairs
        FilesPanel.shared.update(from: m.cards)
    }

    /// Runs Résumé_GEN's node scripts one after another, then reloads the deck.
    func run(_ steps: [[String]], done: String) {
        busy = true
        let root = Paths.root, node = Paths.node
        Task.detached {
            var failed = ""
            for args in steps {
                let p = Process()
                p.environment = NodeEnv.make()
                p.executableURL = URL(fileURLWithPath: node)
                p.arguments = args
                p.currentDirectoryURL = URL(fileURLWithPath: root)
                let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
                do { try p.run(); p.waitUntilExit() } catch { failed = error.localizedDescription; break }
                if p.terminationStatus != 0 {
                    failed = String((String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "").suffix(200)); break
                }
            }
            let msg = failed.isEmpty ? done : "Something went wrong: \(failed)"
            await MainActor.run { self.busy = false; self.message = msg; self.load() }
        }
    }
    /// Reads the saved jobs again. Runs by itself when the app opens; it does not search.
    func refresh() { run([["deck/build-manifest.mjs"]], done: "Up to date") }

    /// The "New jobs" button: searches the remote job boards in data/sweep.json, scores new matches, then rebuilds the deck.
    /// deck/sweep.mjs prints one line per step; the status line follows it live.
    func findMore() {
        guard Privacy.shared.allow(.jobBoards, for: "search the job boards for new jobs") else {
            message = "Job board search is off in Privacy. You can keep working with the jobs you have."; return
        }
        let useAI = Privacy.shared.allow(.ai, for: "score the new jobs it finds")
        busy = true; message = useAI ? "Searching job boards…" : "Searching job boards (no AI scores)…"
        let p = Process()
        var env = NodeEnv.make()
        if !useAI { env["DECK_NO_AI"] = "1"; env["AI_API_KEY"] = nil }
        p.environment = env
        p.executableURL = URL(fileURLWithPath: Paths.node)
        p.arguments = ["deck/sweep.mjs"]
        p.currentDirectoryURL = URL(fileURLWithPath: Paths.root)
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        let buf = LineBuffer()
        pipe.fileHandleForReading.readabilityHandler = { h in
            for line in buf.add(h.availableData) where !line.isEmpty {
                buf.last = line
                Task { @MainActor in self.message = line; Privacy.shared.touch() }
            }
        }
        p.terminationHandler = { proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            let ok = proc.terminationStatus == 0, last = buf.last
            Task { @MainActor in
                if ok { self.run([["deck/build-manifest.mjs"]], done: last) }
                else { self.run([["deck/build-manifest.mjs"]], done: "Search stopped: \(last.suffix(160))") }   // keeps the jobs it found before it stopped
            }
        }
        do { try p.run(); Privacy.shared.track(p, uses: useAI ? [.jobBoards, .ai] : [.jobBoards]) } catch { busy = false; message = "Couldn't start the search: \(error.localizedDescription)" }
    }

    /// Apply: writes this one job's cover letter and answers and makes its files.
    /// deck/apply.mjs prints "PROGRESS <percent> <step>" lines; the card's bar follows them live.
    @Published var progress: [String: Progress] = [:]
    func apply(_ c: Card) {
        let id = c.id
        if let a = ApplyLog.shared.match(c) { message = "You already applied to this job on \(a.date)."; return }
        guard hasProfile else { NotificationCenter.default.post(name: .openSetup, object: nil); return }
        guard Privacy.shared.allow(.ai, for: "write the cover letter and answers for \(c.company)") else {
            // Work-around: no AI. Open the application with the files you already have; you write the letter.
            progress[id] = Progress(pct: 100, text: "AI is off: opening the form. Write the letter yourself.")
            Portal.show(c, store: self); return
        }
        let useBoards = Privacy.shared.allow(.jobBoards, for: "read the questions \(c.company) asks", askAgain: false)
        progress[id] = Progress(pct: 2, text: "Starting")
        let p = Process()
        var env = NodeEnv.make()
        if !useBoards { env["DECK_NO_BOARDS"] = "1" }
        p.environment = env
        p.executableURL = URL(fileURLWithPath: Paths.node)
        p.arguments = ["deck/apply.mjs", id]
        p.currentDirectoryURL = URL(fileURLWithPath: Paths.root)
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        let buf = LineBuffer()
        pipe.fileHandleForReading.readabilityHandler = { h in
            for line in buf.add(h.availableData) {
                let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
                if parts.count >= 2, parts[0] == "PROGRESS", let n = Double(parts[1]) {
                    let text = parts.count > 2 ? parts[2] : ""
                    Task { @MainActor in self.progress[id] = Progress(pct: n, text: text); Privacy.shared.touch() }
                } else if !line.isEmpty { buf.last = line }
            }
        }
        p.terminationHandler = { proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            let ok = proc.terminationStatus == 0, last = buf.last
            Task { @MainActor in
                if ok {
                    self.progress[id] = Progress(pct: 100, text: "Ready: opening the application")
                    self.load()
                    if let c = self.cards.first(where: { $0.id == id }) { Portal.show(c, store: self) }   // straight to applying
                }
                else { self.progress[id] = Progress(pct: self.progress[id]?.pct ?? 0, text: "Stopped: \(last.suffix(140))", failed: true) }
            }
        }
        do { try p.run(); Privacy.shared.track(p, uses: useBoards ? [.ai, .jobBoards] : [.ai]) } catch { progress[id] = Progress(pct: 0, text: "Couldn't start: \(error.localizedDescription)", failed: true) }
    }
    func mark(_ c: Card, sent: Bool) {
        if sent { Submissions.record(c); ApplyLog.shared.add(c) } else { ApplyLog.shared.remove(c.id); AnyJob.shared.unmarkSent(url: c.listingUrl ?? c.applyUrl) }   // keep a copy of what was sent, for the Sent tab
        // Not a deck job (found in Browse or Any job): the list above is all there is to change.
        guard cards.contains(where: { $0.id == c.id }) else { message = sent ? "\(c.company) added to Sent" : "\(c.company) removed from Sent"; return }
        run([["deck/mark.mjs", c.id, sent ? "applied" : "ready"], ["deck/build-manifest.mjs"]],
            done: sent ? "\(c.company) moved to Sent" : "\(c.company) moved back to To apply")
    }
}

/// Collects a process's output and hands back whole lines.
final class LineBuffer: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    var last = ""
    func add(_ d: Data) -> [String] {
        lock.lock(); defer { lock.unlock() }
        data.append(d)
        var lines: [String] = []
        while let r = data.firstIndex(of: 0x0A) {
            lines.append(String(decoding: data[data.startIndex..<r], as: UTF8.self))
            data.removeSubrange(data.startIndex...r)
        }
        return lines
    }
}

func copy(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }

func postedText(_ c: Card) -> String {
    guard let ms = c.postedAt else { return "Posted date unknown" }
    let d = Date(timeIntervalSince1970: ms / 1000)
    let f = DateFormatter(); f.dateFormat = "MMM d"
    let rel = RelativeDateTimeFormatter(); rel.unitsStyle = .short
    let ago = Date().timeIntervalSince(d) < 3600 ? "just now" : rel.localizedString(for: d, relativeTo: Date())
    let verb = (c.postedSource == "himalayas") ? "Listed" : "Posted"
    return "\(verb) \(f.string(from: d)) · \(ago)"
}

// MARK: - Drag tile (AppKit, so the browser receives a real file, exactly like dragging from Finder)

final class DragView: NSView, NSDraggingSource {
    var url: URL?
    private var downAt: NSPoint?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // drag without clicking the window first
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }   // hand cursor says "grab me"
    override func mouseDown(with e: NSEvent) { downAt = e.locationInWindow; NSCursor.closedHand.push() }
    override func mouseDragged(with e: NSEvent) {
        guard let url, let start = downAt, hypot(e.locationInWindow.x - start.x, e.locationInWindow.y - start.y) > 3 else { return }
        downAt = nil
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: url.path); icon.size = NSSize(width: 48, height: 48)
        let p = convert(e.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48), contents: icon)
        beginDraggingSession(with: [item], event: e, source: self)
    }
    override func mouseUp(with e: NSEvent) {
        if downAt != nil, let url { NSWorkspace.shared.open(url) }   // a plain click opens the file to read it
        downAt = nil
        NSCursor.pop()
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) { NSCursor.pop() }
}
struct DragHandle: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> DragView { let v = DragView(); v.url = url; return v }
    func updateNSView(_ v: DragView, context: Context) { v.url = url }
}

struct FileTile: View {
    let label: String, path: String, symbol: String
    var big = false
    var body: some View {
        let has = !path.isEmpty && FileManager.default.fileExists(atPath: path)
        Group {
            if big {
                VStack(spacing: 8) {
                    Image(nsImage: has ? NSWorkspace.shared.icon(forFile: path) : NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
                        .resizable().frame(width: 56, height: 56)
                    Text(label).font(.system(size: 14, weight: .bold)).multilineTextAlignment(.center).padding(.horizontal, 12)
                    Text(has ? "Drag me onto the site's upload box · click to preview" : "Not made yet").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 150)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(has ? Paper.ink : .secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(label).font(.system(size: 12, weight: .semibold))
                        Text(has ? "Drag onto upload box · click to preview" : "Not made yet").font(.system(size: 10)).foregroundStyle(Paper.ink.opacity(0.65))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(Paper.ink)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(has ? 0.75 : 0.35)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 3])).foregroundStyle(Paper.limeEdge.opacity(has ? 0.9 : 0.3)))
        .overlay { if has { DragHandle(url: URL(fileURLWithPath: path)) } }
        .help(has ? "Drag this onto the \(label.lowercased()) box on the application. Click to open it." : "")
    }
}

// MARK: - Pop-out Files window

@MainActor
final class FilesPanel: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = FilesPanel()
    @Published var openId: String?
    private var panel: NSPanel?
    private var card: Card?

    func toggle(_ c: Card) { openId == c.id ? close() : show(c) }

    func show(_ c: Card) {
        card = c
        let p = panel ?? makePanel()
        p.title = "\(c.company): resume and cover letter"
        // A hosting controller sized up front draws its content; the bare hosting view came up blank and grey.
        let host = NSHostingController(rootView: FilesPanelView(card: c) { [weak self] in self?.close() })
        host.sizingOptions = []
        p.contentViewController = host
        p.setContentSize(FilesPanel.size)
        if panel == nil {
            // First time: open just to the left of the deck.
            if let main = NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible }) {
                p.setFrameTopLeftPoint(NSPoint(x: max(20, main.frame.minX - p.frame.width - 12), y: main.frame.maxY - 40))
            } else { p.center() }
        }
        panel = p
        p.orderFrontRegardless()
        openId = c.id
    }
    func close() { panel?.orderOut(nil); openId = nil }
    func windowWillClose(_ n: Notification) { openId = nil }
    func update(from cards: [Card]) {
        guard let id = openId, let fresh = cards.first(where: { $0.id == id }) else { return }
        show(fresh)
    }
    static let size = NSSize(width: 500, height: 420)
    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: FilesPanel.size),
                        styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        p.appearance = NSAppearance(named: .aqua)   // light, even when the Mac is in dark mode
        p.backgroundColor = NSColor(calibratedRed: 0.90, green: 0.98, blue: 0.75, alpha: 1)   // faded lime
        p.level = .floating
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.managed, .participatesInCycle, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.delegate = self
        return p
    }
}

struct FilesPanelView: View {
    let card: Card
    let onClose: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.company).font(.system(size: 15, weight: .bold))
                    Text(card.title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button(action: onClose) { Label("Close", systemImage: "xmark.circle.fill") }
                    .controlSize(.small)
            }
            HStack(spacing: 16) {
                FileTile(label: "Resume", path: card.resume, symbol: "doc.text", big: true)
                FileTile(label: "Cover letter", path: card.letter, symbol: "envelope", big: true)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14).fill(Paper.lime.opacity(0.35)))
            VStack(alignment: .leading, spacing: 4) {
                Text("How to attach: on the job website, find the Resume (or Cover letter) upload box. Hold a tile here, drag it over to that box and let go.")
                Text("If a site won't take a drag: click its Attach button, press ⌘⇧G in the window that opens, paste with ⌘V, then press Return.")
            }
            .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Show in Finder") {
                    let urls = [card.resume, card.letter].filter { !$0.isEmpty }.map { URL(fileURLWithPath: $0) }
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
                CopyPathButton(label: "Copy resume path", path: card.resume)
                CopyPathButton(label: "Copy letter path", path: card.letter)
            }
            .controlSize(.small)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(red: 0.90, green: 0.98, blue: 0.75))   // faded lime, same as the window
        .foregroundStyle(Paper.ink)
        .environment(\.colorScheme, .light)
    }
}

// MARK: - Views

struct CollegeRuled: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Paper.sheet))
            var y: CGFloat = 54
            while y < size.height {
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) }, with: .color(Paper.rule.opacity(0.7)), lineWidth: 0.8)
                y += 22   // college rule spacing
            }
            ctx.stroke(Path { $0.move(to: CGPoint(x: 34, y: 0)); $0.addLine(to: CGPoint(x: 34, y: size.height)) }, with: .color(Paper.margin), lineWidth: 1.2)
        }
        .ignoresSafeArea()
    }
}

struct CopyPathButton: View {
    let label: String, path: String
    @State private var done = false
    var body: some View {
        Button(done ? "Copied" : label) {
            copy(path); done = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { done = false }
        }
        .disabled(path.isEmpty)
        .help("Copies where the file is, for the site's Attach window (⌘⇧G, then paste)")
    }
}

struct CopyButton: View {
    let text: String
    @State private var done = false
    var body: some View {
        Button(done ? "Copied" : "Copy") {
            copy(text); done = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { done = false }
        }
        .controlSize(.small)
    }
}

struct CardView: View {
    let card: Card
    private func badge(_ v: Int, _ label: String, _ help: String) -> some View {
        VStack(spacing: 0) {
            Text("\(v)").font(.system(size: 14, weight: .heavy, design: .rounded))
            Text(label).font(.system(size: 8, weight: .medium)).opacity(0.7)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.7)))
        .help(help)
    }
    @ObservedObject var store: Store
    @ObservedObject var files = FilesPanel.shared
    @ObservedObject private var log = ApplyLog.shared
    @State private var showAnswers = false
    @State private var gotIt = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.company).font(.system(size: 14, weight: .bold))
                    Text(card.title).font(.system(size: 12)).opacity(0.75).lineLimit(2)
                }
                Spacer()
                if let q = card.quick { badge(q, "quick", "Quick success, from 0 to 99: how fast this job can turn into paid work (callback odds, how new the listing is, few barriers).") }
                if let l = card.life { badge(l, "lifestyle", "Lifestyle fit, from 0 to 99: career fit, pay against your target, and schedule.") }
                if let cb = card.callback { badge(cb, "callback", "Callback odds, from 0 to 99") }
            }
            HStack(spacing: 6) {
                Image(systemName: "dollarsign.circle.fill").font(.system(size: 12))
                Text(card.pay.isEmpty ? "Pay not listed" : card.pay)
                    .font(.system(size: 12, weight: card.pay.isEmpty ? .regular : .bold))
                    .opacity(card.pay.isEmpty ? 0.6 : 1)
                Spacer()
            }
            HStack(spacing: 6) {
                Image(systemName: "calendar").font(.system(size: 10))
                Text(postedText(card)).font(.system(size: 11, weight: .medium))
                if card.isNew { Text("New").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(Color(red: 0.25, green: 0.50, blue: 0.05))) }
                if card.old { Text("over 2 weeks old").font(.system(size: 10, weight: .semibold)).foregroundStyle(.orange) }
                Spacer()
            }
            HStack(spacing: 6) {
                Text(card.track).font(.system(size: 10, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.6)))
                if let ind = card.industry, !ind.isEmpty, ind != "Other" {
                    Text(ind).font(.system(size: 10)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().strokeBorder(Color.black.opacity(0.15)))
                }
                if card.sharedResume == true { Text("shared resume").font(.system(size: 10)).opacity(0.7) }
                if card.sent { Text("Sent").font(.system(size: 10, weight: .bold)) }
            }
            if !card.sent, let o = log.sameCompany(card) {
                Text("You applied to another job here: \(o.title), \(o.date).").font(.system(size: 10, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            }
            if !card.sent, log.ask.contains(card.id) { AskSent(card: card, store: store) }
            SummaryDrop(card: card)
            if card.sent { SentDrop(card: card) }
            if let p = store.progress[card.id], !card.prepared || p.pct < 100 || p.failed {
                ProgressRow(p: p)
            }
            if card.prepared {
                if !card.resume.isEmpty || !card.sent { HStack(spacing: 8) {
                    FileTile(label: "Resume", path: card.resume, symbol: "doc.text")
                    FileTile(label: "Cover letter", path: card.letter, symbol: "envelope")
                } }
                HStack(spacing: 8) {
                    if !card.sent { Button { Portal.show(card, store: store) } label: { Label("Apply here", systemImage: "rectangle.and.hand.point.up.left.fill") }
                        .buttonStyle(.borderedProminent).tint(Paper.limeEdge)
                        .disabled(URL(string: card.applyUrl) == nil)
                        .help("Opens the application inside Apply Deck: it attaches your files and fills your details") }
                    Button("Browser") { if let u = URL(string: card.applyUrl) { NSWorkspace.shared.open(u); log.askLater(card) } }
                        .disabled(URL(string: card.applyUrl) == nil)
                        .help("Open the application in your normal web browser")
                    Button(files.openId == card.id ? "Hide files" : "Files") { files.toggle(card) }
                        .help("Open a separate window with this job's resume and cover letter to drag from")
                    Button(showAnswers ? "Hide" : "Answers (\(card.answers.count))") { withAnimation { showAnswers.toggle() } }
                        .disabled(card.answers.isEmpty)
                    Spacer()
                }
                .controlSize(.small)
                HStack {
                    Spacer()
                    Button(card.sent ? "I did not apply" : "Mark sent ✓") { store.mark(card, sent: !card.sent) }
                        .controlSize(.small)
                }
            } else {
                let running = (store.progress[card.id].map { !$0.failed && $0.pct < 100 }) ?? false
                HStack {
                    Text("Not prepared yet. Apply writes the cover letter and answers for this job only.")
                        .font(.system(size: 10)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Already applied") { store.mark(card, sent: true) }.controlSize(.small).disabled(running).help("You applied to this job somewhere else. It goes grey and moves to Sent.")
                    Button { store.apply(card) } label: { Label(running ? "Working…" : "Apply", systemImage: "paperplane.fill") }
                        .buttonStyle(.borderedProminent).tint(Paper.limeEdge).controlSize(.small)
                        .disabled(running)
                        .help("Uses AI for this one job: about a minute")
                }
            }
            HStack {
                Button { Career.shared.preview(card); NotificationCenter.default.post(name: .openPath, object: nil) } label: { Label("Where can this lead?", systemImage: "arrow.triangle.branch") }
                    .help("Shows the skills this job gives you and the careers it can open. Uses your AI.")
                Spacer()
                if card.sent { Button("I got this job") { gotIt = true }.buttonStyle(.borderedProminent).tint(CareerView.green) }
            }
            .controlSize(.small)
            .sheet(isPresented: $gotIt) { GotJobSheet(card: card) }
            if showAnswers {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(card.answers, id: \.self) { a in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .top) {
                                Text(a.q).font(.system(size: 11, weight: .semibold))
                                Spacer()
                                if a.you { Text("You answer").font(.system(size: 10, weight: .semibold)).foregroundStyle(.orange) }
                                else { CopyButton(text: a.a) }
                            }
                            if !a.a.isEmpty { Text(a.a).font(.system(size: 11)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                        }
                    }
                }
                .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.7)))
            }
        }
        .foregroundStyle(Paper.ink)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(card.sent ? Paper.lime.opacity(0.45) : Paper.lime))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Paper.limeEdge, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
    }
}

/// The job in brief: one sentence, the must-haves as chips, and a link to the full listing.
struct SummaryDrop: View {
    let card: Card
    @State private var open = false
    var body: some View {
        // The whole box is the button: click anywhere on it to open or close.
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(open ? 90 : 0))
                Text("Job summary").font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 0)
                Text(open ? "hide" : "show").font(.system(size: 10)).opacity(0.5)
            }
            if open {
                Text((card.summary ?? "").isEmpty ? "No summary yet." : card.summary!)
                    .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                if let k = card.keywords, !k.isEmpty {
                    Chips(words: k)
                }
                if let s = card.listingUrl, let u = URL(string: s), !s.isEmpty {
                    Link(destination: u) { Label("Full listing", systemImage: "arrow.up.right.square").font(.system(size: 11, weight: .semibold)) }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(open ? 0.75 : 0.6)))
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } }
        .help(open ? "Click to hide" : "Click to show the job in brief")
    }
}

/// Keyword chips that wrap onto new lines.
struct Chips: View {
    let words: [String]
    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(words, id: \.self) { w in
                Text(w).font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Paper.lime.opacity(0.6)))
            }
        }
    }
}
struct FlowLayout: Layout {
    var spacing: CGFloat = 4
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x + z.width > w, x > 0 { x = 0; y += row + spacing; row = 0 }
            x += z.width + spacing; row = max(row, z.height)
        }
        return CGSize(width: w, height: y + row)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, row: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x + z.width > b.maxX, x > b.minX { x = b.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(z))
            x += z.width + spacing; row = max(row, z.height)
        }
    }
}

/// The live bar while Apply works on a job.
struct ProgressRow: View {
    let p: Progress
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ProgressView(value: min(p.pct, 100), total: 100).tint(p.failed ? .red : Paper.limeEdge)
            HStack {
                Text(p.text).font(.system(size: 10)).foregroundStyle(p.failed ? .red : Paper.ink).lineLimit(2)
                Spacer()
                Text("\(Int(p.pct))%").font(.system(size: 10, weight: .semibold, design: .rounded))
            }
        }
    }
}

struct ContentView: View {
    @ObservedObject private var log = ApplyLog.shared
    @StateObject var store = Store()
    @AppStorage("onTop") var onTop = true
    @State private var tab = 0
    @AppStorage("sortBy") var sortBy = SortBy.best.rawValue
    @State private var showAI = false
    @State private var showPrivacy = false
    @ObservedObject private var privacy = Privacy.shared
    @AppStorage("industryFilter") var industryFilter = ""   // "" = all industries
    @State private var showIntro = false
    @State private var showSetup = false

    enum SortBy: String, CaseIterable {
        case best = "Best match", quick = "Quickest success", life = "Best lifestyle fit", callback = "Best callback odds", recent = "Most recent", pay = "Highest pay"
        case creative = "Creative jobs first"
        case industry = "Industry", type = "Job type", title = "Title A–Z", company = "Company A–Z"
        case volunteer = "Volunteer only"
        var icon: String {
            switch self {
            case .best: return "star"; case .quick: return "bolt"; case .life: return "leaf"; case .creative: return "paintpalette"; case .callback: return "phone.arrow.down.left"; case .recent: return "clock"; case .pay: return "dollarsign.circle"
            case .industry: return "building.2"; case .type: return "briefcase"; case .title: return "textformat"; case .company: return "person.2"
            case .volunteer: return "heart"
            }
        }
        static var main: [SortBy] { allCases.filter { $0 != .volunteer } }
    }
    var sort: SortBy { SortBy(rawValue: sortBy) ?? .best }

    /// Best match: newer than two weeks first (prepared jobs, then best callback odds); older listings at the bottom.
    func best(_ a: Card, _ b: Card) -> Bool {
        if a.isNew != b.isNew { return a.isNew }
        if a.old != b.old { return !a.old }
        if a.prepared != b.prepared { return a.prepared }
        return (a.callback ?? 0) > (b.callback ?? 0)
    }
    func ordered(_ cards: [Card]) -> [Card] {
        let az = { (x: String, y: String) in x.localizedCaseInsensitiveCompare(y) == .orderedAscending }
        return cards.sorted { a, b in
            switch sort {
            case .best, .volunteer: return best(a, b)
            case .quick: return (a.quick ?? -1) != (b.quick ?? -1) ? (a.quick ?? -1) > (b.quick ?? -1) : best(a, b)
            case .life: return (a.life ?? -1) != (b.life ?? -1) ? (a.life ?? -1) > (b.life ?? -1) : best(a, b)
            case .callback: return (a.callback ?? -1) != (b.callback ?? -1) ? (a.callback ?? -1) > (b.callback ?? -1) : best(a, b)
            case .recent: return (a.postedAt ?? 0) != (b.postedAt ?? 0) ? (a.postedAt ?? 0) > (b.postedAt ?? 0) : best(a, b)
            case .pay: return (a.payHourly ?? -1) != (b.payHourly ?? -1) ? (a.payHourly ?? -1) > (b.payHourly ?? -1) : best(a, b)
            case .creative:
                let ca = !(a.creative ?? "").isEmpty, cb = !(b.creative ?? "").isEmpty
                if ca != cb { return ca }
                return group(a) != group(b) ? az(group(a), group(b)) : best(a, b)
            case .industry: return group(a) != group(b) ? az(group(a), group(b)) : best(a, b)
            case .type: return a.track != b.track ? az(a.track, b.track) : best(a, b)
            case .title: return a.title != b.title ? az(a.title, b.title) : best(a, b)
            case .company: return a.company != b.company ? az(a.company, b.company) : best(a, b)
            }
        }
    }
    /// The heading a card sits under, for the sorts that group.
    func group(_ c: Card) -> String {
        switch sort {
        case .creative: return (c.creative ?? "").isEmpty ? "Other jobs (not creative)" : "Creative · " + c.creative!
        case .industry: return (c.industry ?? "").isEmpty ? "Other" : c.industry!
        case .type: return c.track
        case .pay: return c.payHourly == nil ? "Pay not listed" : ""
        case .best: return c.isNew ? "New, found in the last 24 hours" : c.old ? "Older than 2 weeks" : store.cards.contains { $0.isNew } ? "Your other jobs" : ""
        default: return ""
        }
    }
    /// Volunteer (unpaid) listings only show under "Volunteer only" in the sort menu.
    func visible(_ c: Card) -> Bool {
        (c.volunteer ?? false) == (sort == .volunteer) && (industryFilter.isEmpty || industryName(c) == industryFilter)
    }
    func industryName(_ c: Card) -> String { (c.industry ?? "").isEmpty ? "Other" : c.industry! }
    var industries: [String] { Array(Set(store.cards.map(industryName))).sorted() }
    var toApply: [Card] { ordered(store.cards.filter { !$0.sent && visible($0) && log.match($0) == nil }) }
    /// Jobs you applied to, and the same jobs listed again. Shown grey under the others.
    var already: [(card: Card, entry: AppliedJob)] {
        store.cards.filter(visible).compactMap { c in log.match(c).map { (c, $0) } }.sorted { $0.1.at > $1.1.at }
    }
    var sent: [Card] {
        let ids = Set(store.cards.map(\.id)), elsewhere = sort == .volunteer ? [] : log.jobs.filter { !ids.contains($0.id) }.map(\.card)
        return ordered((store.cards.filter(\.sent) + elsewhere).filter(visible))
    }
    var volunteerCount: Int { store.cards.filter { $0.volunteer ?? false }.count }

    private var tabs: some View {
                Picker("", selection: $tab) {
                    Text("To apply (\(toApply.count))").tag(0)
                    Text("Sent (\(sent.count))").tag(1)
                    Text("Any job").tag(3)
                    Text("Answers").tag(4)
                    Text("Path").tag(5)
                    Text("Coach").tag(2)
                }.pickerStyle(.segmented).labelsHidden()
    }
    @ViewBuilder private var tools: some View {
                Menu {
                    Picker("Sort by", selection: $sortBy) {
                        ForEach(SortBy.main, id: \.self) { s in Label(s.rawValue, systemImage: s.icon).tag(s.rawValue) }
                    }.pickerStyle(.inline)
                    Divider()
                    Picker("Hidden from the main list", selection: $sortBy) {
                        Label("Volunteer only (\(volunteerCount))", systemImage: SortBy.volunteer.icon).tag(SortBy.volunteer.rawValue)
                    }.pickerStyle(.inline)
                    Divider()
                    Picker("Industry", selection: $industryFilter) {
                        Text("All industries").tag("")
                        ForEach(industries, id: \.self) { i in Text("\(i) (\(store.cards.filter { industryName($0) == i && !$0.sent && log.match($0) == nil }.count))").tag(i) }
                    }
                } label: { Image(systemName: industryFilter.isEmpty ? "arrow.up.arrow.down" : "line.3.horizontal.decrease.circle.fill") }
                    .menuIndicator(.hidden).fixedSize().help("Sort: \(sort.rawValue)")
                Button { store.findMore() } label: { Label("New jobs", systemImage: "arrow.clockwise").labelStyle(.titleAndIcon).fixedSize() }
                    .help("Searches the job boards for new jobs and puts them at the top of your list. With your AI on, it also scores them, which takes a few minutes.")
                    .disabled(store.busy)
                Button { showSetup = true } label: { Image(systemName: "person.crop.circle") }.help("Set up: your details, work history, goals and form answers")
                Button { showAI = true } label: { Image(systemName: "brain") }.help("AI settings: connect your own AI")
                Button { showPrivacy = true } label: {
                    Image(systemName: privacy.granted.isEmpty ? "hand.raised" : "hand.raised.fill").foregroundStyle(privacy.granted.isEmpty ? Color.primary : Color.orange)
                }.help(privacy.granted.isEmpty ? "Privacy: no permissions are on" : "Privacy: \(privacy.granted.count) permission(s) on for this session. Press to see or end them.")
                Toggle(isOn: $onTop) { Image(systemName: "pin") }.toggleStyle(.button).help("Keep the deck on top of your browser")
    }

    var body: some View {
        VStack(spacing: 10) {
            // One row when the window is wide enough, two rows when it is narrow.
            ViewThatFits(in: .horizontal) {
                HStack { tabs.frame(minWidth: 330); tools }
                VStack(spacing: 8) { tabs; HStack { Spacer(); tools } }
            }
            if !privacy.notice.isEmpty {
                HStack {
                    Label(privacy.notice, systemImage: "hand.raised").font(.system(size: 11))
                    Spacer()
                    Button("OK") { privacy.notice = "" }.buttonStyle(.link).font(.system(size: 11))
                }.foregroundStyle(.orange)
            }
            if !store.message.isEmpty || store.busy {
                HStack { if store.busy { ProgressView().controlSize(.small) }; Text(store.message).font(.system(size: 11)).foregroundStyle(.secondary); Spacer() }
            }
            if tab != 3 { LinkBar { tab = 3 } }   // Any job has its own link box
            if tab == 0 {
                Button { Portal.browse(store: store) } label: { Label("Browse new jobs", systemImage: "safari").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).tint(Color(red: 0.25, green: 0.50, blue: 0.05))
                    .help("Look through the listings in Apply Deck, newest first. The resume and cover letter change to fit each job.")
            }
            BasicsView()
            if !store.hasProfile { NeedsSetup { showSetup = true } }
            if tab == 5 { CareerView() } else if tab == 2 { CoachView() } else if tab == 3 { AnyJobView() } else if tab == 4 { AnswersView() } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    let shown = tab == 0 ? toApply : sent
                    if sort == .creative && !shown.contains(where: { !($0.creative ?? "").isEmpty }) {
                        Text("No creative jobs saved yet. Press New jobs at the top: it also searches video, film, audio, photo, design, DJ/VJ, AI creative and creative direction work.")
                            .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !industryFilter.isEmpty {
                        HStack {
                            Label("Only \(industryFilter)", systemImage: "line.3.horizontal.decrease.circle")
                            Button("Show all industries") { industryFilter = "" }.buttonStyle(.link)
                            Spacer()
                        }.font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    if sort != .best {
                        HStack { Label(sort == .volunteer ? "Showing volunteer (unpaid) listings only" : "Sorted by \(sort.rawValue.lowercased())", systemImage: sort.icon); Spacer() }
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, c in
                        let g = group(c)
                        if !g.isEmpty, i == 0 || group(shown[i - 1]) != g {
                            HStack {
                                Text(g).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                Text("\(shown.filter { group($0) == g }.count)").font(.system(size: 10)).foregroundStyle(.tertiary)
                                Spacer()
                            }
                            .padding(.top, i == 0 ? 0 : 8)
                        }
                        CardView(card: c, store: store)
                    }
                    if tab == 0, !already.isEmpty {
                        HStack {
                            Text("Already applied").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            Text("\(already.count)").font(.system(size: 10)).foregroundStyle(.tertiary)
                            Spacer()
                        }.padding(.top, 8)
                        ForEach(already, id: \.card.id) { AppliedRow(card: $0.card, entry: $0.entry, store: store) }
                    }
                    if shown.isEmpty, tab == 1 || already.isEmpty {
                        Text(tab == 0 ? "No jobs yet. Press New jobs at the top to find some." : "Nothing sent yet. Press \"Mark sent\" on a card after you submit.")
                            .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 30)
                    }
                }
                .padding(.leading, 30)   // keep cards right of the red margin line
                .padding(.vertical, 4)
            }
            }
        }
        .padding(12)
        .background(CollegeRuled())
        .background(ThirdOfScreen())
        .environment(\.colorScheme, .light)
        .frame(minWidth: 360, idealWidth: 420, minHeight: 440)
        .onAppear {
            AnyJob.shared.store = store
            store.load(); store.refresh(); applyOnTop()
            // First run: ask the new user for their own AI, details and goals. It can be skipped.
            if SetupModel.needed { showSetup = true }
        }
        .onChange(of: onTop) { _ in applyOnTop() }
        .sheet(isPresented: $showAI) { AISettingsView() }
        .sheet(isPresented: $showPrivacy) { PrivacyView() }
        .sheet(isPresented: $showIntro) { IntroView() }
        .sheet(isPresented: $showSetup) { SetupView(store: store) }
        .onReceive(NotificationCenter.default.publisher(for: .openSetup)) { _ in showSetup = true }
        .onReceive(NotificationCenter.default.publisher(for: .profileChanged)) { _ in store.load() }
        .onReceive(NotificationCenter.default.publisher(for: .openPath)) { _ in tab = 5 }
        .onReceive(NotificationCenter.default.publisher(for: .openIntro)) { _ in showIntro = true }
        .onReceive(NotificationCenter.default.publisher(for: .openAnswers)) { _ in tab = 4 }
        .onReceive(NotificationCenter.default.publisher(for: .openAnyJob)) { _ in tab = 3; NSApp.windows.first { !($0 is NSPanel) && $0.title == "Apply Deck" }?.makeKeyAndOrderFront(nil) }
        // Once an hour: reload so "posted … ago" stays current and old listings drop to the bottom.
        .onReceive(Timer.publish(every: 3600, on: .main, in: .common).autoconnect()) { _ in store.load() }
    }
    func applyOnTop() {
        DispatchQueue.main.async {
            for w in NSApp.windows where !(w is NSPanel) {
                w.level = onTop ? .floating : .normal
                // Stay listed in Mission Control, App Exposé and the window cycle even while on top.
                w.collectionBehavior = [.managed, .participatesInCycle, .fullScreenAuxiliary]
            }
        }
    }
}

/// Shown until there is a profile: the app cannot write for someone it knows nothing about.
struct NeedsSetup: View {
    let open: () -> Void
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tell the app about you").font(.system(size: 13, weight: .bold))
                Text("It needs your work history and goals to write for you and score jobs.").font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Set up", action: open).buttonStyle(.borderedProminent).tint(CareerView.green)
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Paper.lime.opacity(0.6))).foregroundStyle(Paper.ink)
    }
}

/// Each time the app opens, the window takes one third of the screen's width and its full height, on the side where you left it.
/// You can still resize it while the app is open.
struct ThirdOfScreen: NSViewRepresentable {
    @MainActor private static var done = false
    /// Knows the moment it is put in a window, so it always sizes the right one.
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let w = window, !ThirdOfScreen.done else { return }
            ThirdOfScreen.done = true
            let last = ThirdOfScreen.lastFrame() ?? w.frame
            // Now, and once more after macOS has put back the size from last time.
            for wait in [0, 0.3] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak w] in if let w { ThirdOfScreen.apply(w, was: last) } } }
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) {}
    @MainActor static func apply(_ w: NSWindow, was: NSRect) {
        guard let s = (w.screen ?? NSScreen.main)?.visibleFrame else { return }
        w.setFrame(frame(on: s, was: was), display: true)
    }
    /// Where macOS noted the window was when the app last closed.
    static func lastFrame() -> NSRect? {
        let d = UserDefaults.standard
        guard let key = d.dictionaryRepresentation().keys.first(where: { $0.hasPrefix("NSWindow Frame main.ContentView") }), let t = d.string(forKey: key) else { return nil }
        let n = t.split(separator: " ").prefix(4).compactMap { Double($0) }
        return n.count == 4 ? NSRect(x: n[0], y: n[1], width: n[2], height: n[3]) : nil
    }
    static func frame(on s: NSRect, was: NSRect) -> NSRect {
        let width = max(360, (s.width / 3).rounded())
        return NSRect(x: was.midX > s.midX ? s.maxX - width : s.minX, y: s.minY, width: width, height: s.height)
    }
}

extension Notification.Name { static let openIntro = Notification.Name("openIntro"), openAnswers = Notification.Name("openAnswers"), openAnyJob = Notification.Name("openAnyJob"), openPath = Notification.Name("openPath"), openSetup = Notification.Name("openSetup"), profileChanged = Notification.Name("profileChanged") }

@main
struct ApplyDeckApp: App {
    var body: some Scene {
        WindowGroup("Apply Deck") { ContentView() }
            .defaultSize(width: 420, height: 780)
    }
}
