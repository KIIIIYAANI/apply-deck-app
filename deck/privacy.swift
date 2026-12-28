// Privacy: every permission the app uses, in plain words, with a way around each one.
// Permissions last for one session only. They end when you quit, when you press "End session now",
// or after a set time with no activity (45 minutes by default). Nothing here is saved except your settings.
import SwiftUI
import AppKit
import WebKit

enum Permission: String, CaseIterable, Codable, Identifiable {
    case ai, jobBoards, applySites, autofill, remember
    var id: String { rawValue }

    var title: String {
        switch self {
        case .ai: return "Use your AI"
        case .jobBoards: return "Search job boards"
        case .applySites: return "Open application sites in the Apply window"
        case .autofill: return "Fill forms with Your details"
        case .remember: return "Remember new answers"
        }
    }
    var icon: String {
        switch self {
        case .ai: return "brain"
        case .jobBoards: return "magnifyingglass"
        case .applySites: return "globe"
        case .autofill: return "wand.and.stars"
        case .remember: return "tray.and.arrow.down"
        }
    }
    var does: String {
        switch self {
        case .ai: return "Scores new jobs, writes cover letters and answers, fits your resume to a job you paste in Any job, drafts the answers you ask for in Answers, reads your resume in Set up, plans your career Path, and runs the Coach and the recruiter intro."
        case .jobBoards: return "Gets new remote job listings from public job board feeds, reads the questions an application asks, and reads the job page when you paste a link in Any job."
        case .applySites: return "Opens job listings and the employer's application page inside Apply Deck, so the form engine can read them."
        case .autofill: return "Puts Your details into the form boxes in the Apply window. Nothing goes to the employer until you press Submit yourself."
        case .remember: return "Saves the answers you type in question cards, and the ones you press Remember on in Answers, so the app can fill them next time."
        }
    }
    var leaves: String {
        switch self {
        case .ai:
            return "Goes to the AI you chose in AI settings (\(AIConfig.load().provider)): the job listing, and your profile WITHOUT your email, phone, relocation plans or demographic answers. In Any job, the text of the resume you chose goes too, with your email and phone hidden. In Answers, and when you press Help me answer on a question card, the questions, notes and file text you add go too, with emails and phone numbers hidden. What you type in the Coach and the intro goes too, exactly as you type it. If you set an outside scoring model in the .env file, job scoring goes there."
        case .jobBoards:
            return "Goes to Himalayas, Remotive, Jobicy, RemoteOK and the employer's job system (Greenhouse, Lever, Ashby): search words only, such as \"customer support\". No personal data. A link you paste in Any job opens that one page. The sites see your internet address."
        case .applySites:
            return "The employer's site sees your internet address and what you type or submit. Its cookies and sign-ins stay in Apply Deck on this Mac. In Browse, the job page is read on this Mac to choose your resume; its text goes to your AI only when files are made for that job."
        case .autofill:
            return "Nothing leaves this Mac when it fills. The values sit in the form until you press Submit."
        case .remember:
            return "Nothing leaves this Mac. Answers go into the data folder, which only your Mac user can read."
        }
    }
    var without: String {
        switch self {
        case .ai: return "New jobs still come in, with the local Quick success and Lifestyle scores. Apply opens the form with your saved resume, and you write the letter. In Set up you type your jobs yourself. Path shows the skills in the listing and better-paid saved jobs that use them. Coach and intro stay off."
        case .jobBoards: return "You keep working with the jobs you have. Use the Browser button on a card to look at a job in your own browser. In Any job, paste the job description instead of the link."
        case .applySites: return "Apply opens the page in your own browser instead. Use the Copy buttons in Your details."
        case .autofill: return "Use the Copy buttons in Your details and paste each value yourself."
        case .remember: return "You type the answer each time. Answers you saved before stay until you delete them in Your details."
        }
    }
}

enum PermissionMode: String, Codable, CaseIterable {
    case ask, off
    var label: String { self == .ask ? "Ask me once each session" : "Off: use the work-around" }
}

struct PrivacySettings: Codable, Equatable {
    var modes: [String: PermissionMode] = [:]
    var idleMinutes = 45
    var forgetSignIns = true
    static let url = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/privacy.json")
    func mode(_ p: Permission) -> PermissionMode { modes[p.rawValue] ?? .ask }
}

struct PrivacyEvent: Identifiable {
    let id = UUID()
    let at = Date()
    let text: String
    let allowed: Bool
}

@MainActor
final class Privacy: ObservableObject {
    static let shared = Privacy()

    @Published var settings: PrivacySettings
    @Published private(set) var granted: [Permission: Date] = [:]   // memory only: gone when the app quits
    @Published private(set) var lastActivity = Date()
    @Published private(set) var events: [PrivacyEvent] = []           // this session only, never saved
    @Published var notice = ""
    private var declined = Set<Permission>()   // "Not now" this session: automatic steps don't ask again
    private var timer: Timer?
    private var monitor: Any?
    private var running: [(process: Process, uses: Set<Permission>)] = []

    private init() {
        settings = (try? JSONDecoder().decode(PrivacySettings.self, from: Data(contentsOf: PrivacySettings.url))) ?? PrivacySettings()
        log("Session started. No permissions are on yet.", allowed: true)
        if settings.forgetSignIns { forgetWebsiteData(note: "Website sign-ins from earlier sessions were cleared.") }
        // The folders with personal data: only this Mac user can open them.
        for folder in ["data", "exports"] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Paths.root + "/" + folder)
        }
        // Typing, clicking or scrolling in Apply Deck is activity too, so a form you fill by hand does not close on you.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .scrollWheel]) { e in
            Task { @MainActor in Privacy.shared.userActive() }
            return e
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in Task { @MainActor in Privacy.shared.checkIdle() } }
    }

    func save() {
        if let d = try? JSONEncoder().encode(settings) { writePrivate(d, to: PrivacySettings.url) }
    }

    var idleLimit: TimeInterval { TimeInterval(max(5, settings.idleMinutes) * 60) }
    func isOn(_ p: Permission) -> Bool { granted[p] != nil && settings.mode(p) == .ask }
    func minutesLeft() -> Int { max(0, Int((idleLimit - Date().timeIntervalSince(lastActivity)) / 60.0 + 0.99)) }

    /// Activity keeps the session open: any use of a permission, and progress from a running task.
    func touch() { lastActivity = Date() }
    private func userActive() {
        checkIdle()   // back after a long pause: permissions end first
        if !granted.isEmpty, Date().timeIntervalSince(lastActivity) > 5 { touch() }
    }

    /// A running task stops when a permission it uses ends.
    func track(_ p: Process, uses: Set<Permission>) {
        running.removeAll { !$0.process.isRunning }
        running.append((p, uses))
    }
    private func stopTasks(using p: Permission?) {
        for r in running where r.process.isRunning && (p == nil || r.uses.contains(p!)) { r.process.terminate() }
        running.removeAll { !$0.process.isRunning }
    }

    /// Asks once per session. Returns false if the permission is off or you say no; the caller then uses the work-around.
    func allow(_ p: Permission, for purpose: String, askAgain: Bool = true) -> Bool {
        checkIdle()
        if settings.mode(p) == .off { log("\(p.title): off, so the app did not \(purpose). \(p.without)", allowed: false); return false }
        if granted[p] != nil { touch(); log("\(p.title): \(purpose).", allowed: true); return true }
        if !askAgain && declined.contains(p) { return false }

        let a = NSAlert()
        a.messageText = "Allow Apply Deck to \(p.title.lowercased()) for this session?"
        a.informativeText = """
        Why now: to \(purpose).

        What it does: \(p.does)

        What leaves this Mac: \(p.leaves)

        If you say no: \(p.without)

        This ends when you quit, when you press End session, or after \(settings.idleMinutes) minutes with no activity.
        """
        a.addButton(withTitle: "Allow for this session")
        a.addButton(withTitle: "Not now")
        a.addButton(withTitle: "Turn off (use the work-around)")
        a.icon = NSImage(systemSymbolName: "hand.raised.fill", accessibilityDescription: nil)
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn:
            granted[p] = Date(); declined.remove(p); touch(); log("\(p.title): you allowed it for this session (to \(purpose)).", allowed: true); return true
        case .alertThirdButtonReturn:
            settings.modes[p.rawValue] = .off; save(); log("\(p.title): you turned it off. \(p.without)", allowed: false); return false
        default:
            declined.insert(p)
            log("\(p.title): you said not now. \(p.without)", allowed: false); return false
        }
    }

    /// For things you start yourself in a settings panel (for example Connect in AI settings): logged, not asked.
    func record(_ text: String) { touch(); log(text, allowed: true) }

    func end(_ p: Permission) { granted[p] = nil; stopTasks(using: p); log("\(p.title): ended by you.", allowed: false) }

    func endSession(reason: String) {
        let had = !granted.isEmpty
        granted = [:]; declined = []
        stopTasks(using: nil)
        for portal in Portal.open.values { portal.window?.close() }
        if settings.forgetSignIns { forgetWebsiteData(note: nil) }
        if had { notice = "Permissions ended: \(reason)." }
        log("All permissions ended: \(reason).\(settings.forgetSignIns ? " Website sign-ins cleared." : "")", allowed: false)
    }

    private func checkIdle() {
        guard !granted.isEmpty, Date().timeIntervalSince(lastActivity) > idleLimit else { return }
        endSession(reason: "\(settings.idleMinutes) minutes with no activity")
    }

    func forgetWebsiteData(note: String?) {
        let store = WKWebsiteDataStore.default()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
            if let note { Task { @MainActor in Privacy.shared.log(note, allowed: false) } }
        }
    }

    private func log(_ text: String, allowed: Bool) {
        events.insert(PrivacyEvent(text: text, allowed: allowed), at: 0)
        if events.count > 200 { events.removeLast(events.count - 200) }
    }
}

// MARK: - The Privacy panel

struct PrivacyView: View {
    @ObservedObject var privacy = Privacy.shared
    @Environment(\.dismiss) private var dismiss
    @State private var open: Set<Permission> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Privacy and permissions", systemImage: "hand.raised.fill").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("Each permission is off until you allow it, and it lasts for this session only. You can say no to any of them: the app then uses the work-around shown.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            HStack {
                let n = privacy.granted.count
                Image(systemName: n == 0 ? "lock.fill" : "lock.open.fill").foregroundStyle(n == 0 ? .green : .orange)
                Text(n == 0 ? "No permissions are on now." : "\(n) on now. They end in \(privacy.minutesLeft()) min with no activity.")
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                Button("End session now") { privacy.endSession(reason: "you pressed End session") }.disabled(n == 0)
            }
            .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Permission.allCases) { p in row(p) }

                    GroupBox("When permissions end") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Always when you quit Apply Deck, and when you press End session now.").font(.system(size: 11))
                            Stepper(value: Binding(get: { privacy.settings.idleMinutes }, set: { privacy.settings.idleMinutes = $0; privacy.save() }), in: 5...240, step: 5) {
                                Text("Also after \(privacy.settings.idleMinutes) minutes with no activity (also when a task fails or stops).").font(.system(size: 11))
                            }
                            Toggle(isOn: Binding(get: { privacy.settings.forgetSignIns }, set: { privacy.settings.forgetSignIns = $0; privacy.save() })) {
                                Text("Forget website sign-ins and cookies when permissions end. You sign in again next session.").font(.system(size: 11))
                            }
                            Button("Forget website sign-ins now") { privacy.forgetWebsiteData(note: "Website sign-ins cleared by you.") }.font(.system(size: 11))
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }

                    GroupBox("Never used or never sent") {
                        VStack(alignment: .leading, spacing: 3) {
                            bullet("Not used: camera, microphone, location, contacts, photos, calendar, or data from other apps.")
                            bullet("Not sent to the AI from your saved profile: your email, phone, relocation plans, or demographic answers. (Text you type to the Coach or recruiter is sent as you type it.)")
                            bullet("Demographic answers go only into application forms, only when Fill is on, and only after you press Submit.")
                            bullet("Your AI key is in the macOS Keychain, for this Mac only. AI settings > Remove key deletes it.")
                            bullet("Your profile, details and answers stay in the data folder on this Mac. Only your Mac user can read them.")
                            bullet("The app never submits an application, accepts an agreement or answers a bot check. You do.")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }

                    GroupBox("What the app did this session") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(privacy.events.prefix(60)) { e in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(e.at, style: .time).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                                    Image(systemName: e.allowed ? "checkmark.circle" : "minus.circle").font(.system(size: 10)).foregroundStyle(e.allowed ? .green : .secondary)
                                    Text(e.text).font(.system(size: 10)).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Text("This list is kept in memory only. It is gone when you quit.").font(.system(size: 9)).foregroundStyle(.tertiary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 480, height: 640)
    }

    private func row(_ p: Permission) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: p.icon).frame(width: 18)
                Text(p.title).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(status(p)).font(.system(size: 10)).foregroundStyle(privacy.isOn(p) ? .orange : .secondary)
                if privacy.isOn(p) { Button("End") { privacy.end(p) }.controlSize(.small) }
            }
            Picker("", selection: Binding(get: { privacy.settings.mode(p) }, set: { privacy.settings.modes[p.rawValue] = $0; if $0 == .off { privacy.end(p) }; privacy.save() })) {
                ForEach(PermissionMode.allCases, id: \.self) { m in Text(m.label).tag(m) }
            }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
            DisclosureGroup(isExpanded: Binding(get: { open.contains(p) }, set: { if $0 { open.insert(p) } else { open.remove(p) } })) {
                VStack(alignment: .leading, spacing: 4) {
                    detail("What it does", p.does)
                    detail("What leaves this Mac", p.leaves)
                    detail("If it is off", p.without)
                }.padding(.top, 3)
            } label: { Text("Details").font(.system(size: 10)) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
    }
    private func status(_ p: Permission) -> String {
        if privacy.settings.mode(p) == .off { return "Off" }
        return privacy.isOn(p) ? "On for this session" : "Asks first"
    }
    private func detail(_ head: String, _ text: String) -> some View {
        (Text(head + ": ").bold() + Text(text)).font(.system(size: 10)).fixedSize(horizontal: false, vertical: true)
    }
    private func bullet(_ s: String) -> some View {
        Text("• " + s).font(.system(size: 10)).fixedSize(horizontal: false, vertical: true)
    }
}
