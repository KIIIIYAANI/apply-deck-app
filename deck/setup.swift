// Set up: the questions a new user answers when the app opens for the first time.
// Connect an AI, then your details, your work so far, what you want, and the standard form answers.
// Every answer is saved only on this Mac, in data/profile.json. Any step can be skipped, and you can open this again at any time.
import SwiftUI
import AppKit

/// Your profile file. Reads and changes only the parts it is asked to, so nothing else in the file is lost.
enum ProfileFile {
    static let url = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/profile.json")
    static var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
    static func read() -> [String: Any] { (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
    static func write(_ p: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: p, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return }
        if let old = try? Data(contentsOf: url) { writePrivate(old, to: url.deletingLastPathComponent().appendingPathComponent("profile.previous.json")) }
        writePrivate(d, to: url)
    }
}

struct PastJob: Identifiable, Equatable { var id = UUID(); var title = "", company = "", dates = "", did = "" }

@MainActor
final class SetupModel: ObservableObject {
    static let shared = SetupModel()
    static let url = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/setup.json")
    private struct Mark: Codable { var done: Bool; var step: Int; var searched: String? = nil }   // searched = the jobs the search looks for now
    /// Shown by itself until it is finished or skipped, unless there is already a profile from before.
    static var needed: Bool {
        if let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode(Mark.self, from: d) { return !m.done }
        return !ProfileFile.exists
    }

    @Published var step = 0
    @Published var name = ""
    @Published var email = ""
    @Published var phone = ""
    @Published var city = ""
    @Published var country = "United States"
    @Published var zone = ""
    @Published var headline = ""
    @Published var jobs: [PastJob] = []
    @Published var skills = ""
    @Published var education = ""
    @Published var targets = ""
    @Published var goals = ""
    @Published var industries = ""
    @Published var enjoys = ""
    @Published var avoid = ""
    @Published var level = ""
    @Published var workSetup = ""
    @Published var schedule = ""
    @Published var payFloor = ""
    @Published var payTarget = ""
    @Published var payYearly = false
    @Published var answers: [String: String] = [:]
    @Published var reading = false
    @Published var note = ""
    private var start = ""          // what was in the fields when Set up opened
    private var payText = ""
    private var searched = ""
    private var hadProfile = false

    static let steps = ["Welcome", "Your AI", "About you", "Your work so far", "What you want", "Form answers", "Ready"]
    static let levels = ["Entry level", "Some experience", "Experienced", "Leading people"]
    static let setups = ["Remote", "Hybrid", "On site", "Any"]
    static let zones = ["Eastern", "Central", "Mountain", "Pacific", "Alaska", "Hawaii"]
    static let later = "Ask me each time", decline = "Prefer not to answer"
    struct Question { let key, title: String; let choices: [String] }
    static let work = [
        Question(key: "work_authorized_us", title: "Can you legally work in the US?", choices: ["Yes", "No"]),
        Question(key: "visa_sponsorship", title: "Do you need a visa sponsor, now or later?", choices: ["Yes", "No"]),
    ]
    static let personal = [
        Question(key: "pronouns", title: "Pronouns", choices: ["they/them", "she/her", "he/him"]),
        Question(key: "gender", title: "Gender", choices: [decline, "Woman", "Man", "Non-binary"]),
        Question(key: "transgender_question", title: "Transgender", choices: [decline, "Yes", "No"]),
        Question(key: "sexual_orientation", title: "Sexual orientation", choices: [decline]),
        Question(key: "ethnicity", title: "Race or ethnicity", choices: [decline, "American Indian or Alaska Native", "Asian", "Black or African American", "Hispanic or Latino", "Middle Eastern or North African", "Native Hawaiian or Pacific Islander", "White", "Two or more"]),
        Question(key: "disability", title: "Disability", choices: [decline, "Yes", "No"]),
        Question(key: "veteran", title: "Protected veteran", choices: [decline, "Yes", "No"]),
    ]

    func load() {
        let p = ProfileFile.read(), life = p["lifestyle"] as? [String: Any] ?? [:]
        let list = { (k: String) in (p[k] as? [String] ?? []) }
        name = p["name"] as? String ?? ""; headline = p["headline"] as? String ?? ""; city = p["location"] as? String ?? ""
        let contact = p["contact"] as? String ?? ""
        email = SetupModel.email(contact); phone = SetupModel.phone(contact)
        jobs = (p["experience"] as? [[String: Any]] ?? []).map { PastJob(title: $0["title"] as? String ?? "", company: $0["company"] as? String ?? "", dates: $0["dates"] as? String ?? "", did: ($0["highlights"] as? [String] ?? []).joined(separator: "\n")) }
        skills = list("skills").joined(separator: ", "); education = list("education").joined(separator: "\n")
        targets = list("job_targets").joined(separator: ", ")
        goals = list("career_goals").joined(separator: "\n"); industries = list("industries").joined(separator: ", "); enjoys = list("enjoys").joined(separator: "\n")
        avoid = (life["dealbreakers"] as? [String] ?? []).joined(separator: "\n")
        level = life["level"] as? String ?? ""; workSetup = life["work_setup"] as? String ?? ""; schedule = life["schedule_ok"] as? String ?? ""
        payText = life["salary_floor"] as? String ?? ""; payFloor = ""; payTarget = ""
        let defaults = p["form_defaults"] as? [String: String] ?? [:]
        zone = defaults["time_zone"] ?? ""; country = defaults["country"] ?? "United States"; answers = defaults
        hadProfile = ProfileFile.exists; note = ""; start = signature
        if let d = try? Data(contentsOf: SetupModel.url), let m = try? JSONDecoder().decode(Mark.self, from: d) { searched = m.searched ?? ""; step = m.done ? 0 : m.step; step = min(step, SetupModel.steps.count - 1) } else { step = 0 }
    }
    var savedPay: String { payText }
    private var signature: String { [name, email, phone, city, country, zone, headline, skills, education, targets, goals, industries, enjoys, avoid, level, workSetup, schedule, payFloor, payTarget, "\(payYearly)", "\(jobs.map { [$0.title, $0.company, $0.dates, $0.did] })", "\(answers.sorted { $0.key < $1.key })"].joined(separator: "\u{1}") }

    /// Writes the answers. Parts of the profile that Set up does not ask about stay as they are.
    func save() {
        guard signature != start else { return }
        var p = ProfileFile.read(), life = p["lifestyle"] as? [String: Any] ?? [:]
        let t = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let lines = { (s: String) in s.components(separatedBy: .newlines).map(t).filter { !$0.isEmpty } }
        let commas = { (s: String) in SetupModel.items(s) }
        p["name"] = t(name); p["location"] = t(city); p["headline"] = t(headline)
        // Links and other text in the contact line stay when only the email or phone changes.
        let old = p["contact"] as? String ?? ""
        if SetupModel.email(old) != t(email) || SetupModel.phone(old) != t(phone) { p["contact"] = [t(phone), t(email)].filter { !$0.isEmpty }.joined(separator: " · ") }
        p["experience"] = jobs.filter { !t($0.title + $0.company).isEmpty }.map { ["title": t($0.title), "company": t($0.company), "dates": t($0.dates), "highlights": lines($0.did)] as [String: Any] }
        // A skill can contain a comma, so an unchanged list is not split again.
        if skills != (p["skills"] as? [String] ?? []).joined(separator: ", ") { p["skills"] = commas(skills) }
        if industries != (p["industries"] as? [String] ?? []).joined(separator: ", ") { p["industries"] = commas(industries) }
        p["education"] = lines(education); p["career_goals"] = lines(goals); p["enjoys"] = lines(enjoys)
        if !commas(targets).isEmpty || p["job_targets"] != nil { p["job_targets"] = commas(targets) }
        life["dealbreakers"] = lines(avoid); life["level"] = level; life["work_setup"] = workSetup; life["schedule_ok"] = t(schedule)
        if let pay = SetupModel.payLine(floor: payFloor, target: payTarget, yearly: payYearly) {
            // Only one box filled in: keep the other half as it was.
            let was = payText.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let keep = was.filter { $0.lowercased().hasPrefix("target") ? t(payTarget).isEmpty : t(payFloor).isEmpty }
            life["salary_floor"] = t(payFloor).isEmpty ? (keep + [pay]).joined(separator: "; ") : ([pay] + keep).joined(separator: "; ")
        }
        p["lifestyle"] = life
        for k in ["summary"] where p[k] == nil { p[k] = "" }
        for k in ["projects", "stories"] where p[k] == nil { p[k] = [Any]() }
        var f = answers.filter { !$0.value.isEmpty }
        f["time_zone"] = zone.isEmpty ? nil : zone
        // An older profile without a country stays as it is until you change the country.
        f["country"] = hadProfile && answers["country"] == nil && country == "United States" ? nil : (t(country).isEmpty ? nil : t(country))
        p["form_defaults"] = f
        ProfileFile.write(p)
        start = signature
    }
    func mark(done: Bool) { if let d = try? JSONEncoder().encode(Mark(done: done, step: step, searched: searched)) { writePrivate(d, to: SetupModel.url) } }
    func go(_ n: Int) { save(); step = max(0, min(n, SetupModel.steps.count - 1)); note = ""; mark(done: false) }

    /// Done or skipped: saves, sets the job search to the jobs you want, and rebuilds the deck.
    func finish(_ store: Store, search: Bool) {
        save()
        let changed = !SetupModel.items(targets).isEmpty && targets + "|" + level != searched
        if changed { searched = targets + "|" + level }
        mark(done: true); NotificationCenter.default.post(name: .profileChanged, object: nil)
        let body = (try? JSONSerialization.data(withJSONObject: ["targets": SetupModel.items(targets), "level": level])) ?? Data()
        Task.detached {
            if changed { _ = Coach.runNode(["deck/setup.mjs", "search"], input: body) }
            await MainActor.run { if search { store.findMore() } else { store.refresh() } }
        }
    }

    // MARK: Resume

    func readResume(_ u: URL) {
        let text = AnyJob.plainText(u).trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 80 else { note = "I could not read text in that file. Try a Word or PDF resume, or type your jobs below."; return }
        // The contact details are found here on this Mac. They are not sent to the AI.
        if email.isEmpty { email = SetupModel.email(text) }
        if phone.isEmpty { phone = SetupModel.phone(text) }
        guard Privacy.shared.allow(.ai, for: "read your resume into your profile") else { note = "Your AI is off, so type your jobs below."; return }
        reading = true; note = "Your AI is reading the resume…"
        struct R: Decodable { struct J: Decodable { let title, company, dates: String; let highlights: [String] }; let headline: String?; let experience: [J]?; let skills, education: [String]?; let error: String? }
        Task.detached {
            let out = Coach.runNode(["deck/setup.mjs", "resume"], input: Data(text.utf8))
            let r = try? JSONDecoder().decode(R.self, from: Data((out.split(separator: "\n").last.map(String.init) ?? "").utf8))
            await MainActor.run {
                self.reading = false
                guard let r, let jobs = r.experience else { self.note = "That did not work: \(r?.error ?? "no answer from the AI"). You can type your jobs below."; return }
                let known = Set(self.jobs.map { ($0.title + $0.company).lowercased() })
                self.jobs = self.jobs.filter { !($0.title + $0.company).isEmpty } + jobs.filter { !known.contains(($0.title + $0.company).lowercased()) }.map { PastJob(title: $0.title, company: $0.company, dates: $0.dates, did: $0.highlights.joined(separator: "\n")) }
                if self.skills.isEmpty { self.skills = (r.skills ?? []).joined(separator: ", ") }
                if self.education.isEmpty { self.education = (r.education ?? []).joined(separator: "\n") }
                if self.headline.isEmpty { self.headline = r.headline ?? "" }
                self.note = "Done. Check each line: only true facts go on your applications."
            }
        }
    }

    nonisolated static func items(_ s: String) -> [String] { s.components(separatedBy: CharacterSet(charactersIn: ",\n")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    nonisolated static func email(_ s: String) -> String { s.range(of: #"[\w.+-]+@[\w-]+(\.[\w-]+)+"#, options: .regularExpression).map { String(s[$0]) } ?? "" }
    nonisolated static func phone(_ s: String) -> String { s.range(of: #"(\+?\d{1,2}[\s.-]?)?\(?\d{3}\)?[\s.-]?\d{3}[\s.-]?\d{4}\b"#, options: .regularExpression).map { String(s[$0]) } ?? "" }
    /// "24" and "30" -> "$24/hr minimum; target $30/hr". nil = nothing typed.
    nonisolated static func payLine(floor: String, target: String, yearly: Bool) -> String? {
        let n = { (s: String) -> Int? in
            let c = s.lowercased().filter { $0.isNumber || $0 == "." || $0 == "k" }
            guard let v = Double(c.replacingOccurrences(of: "k", with: "")), v > 0 else { return nil }
            return Int((c.contains("k") ? v * 1000 : v).rounded())
        }
        let show = { (v: Int) in yearly ? "$\(v.formatted(.number.locale(Locale(identifier: "en_US"))))/yr" : "$\(v)/hr" }
        let parts = [n(floor).map { "\(show($0)) minimum" }, n(target).map { "target \(show($0))" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }
}

/// A box for several lines. Return starts a new line, and the box grows with the text.
struct LinesBox: View {
    @Binding var text: String
    let hint: String
    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(text.isEmpty ? hint : text + " ").font(.system(size: 12.5)).foregroundStyle(text.isEmpty ? Color.black.opacity(0.42) : .clear)
                .padding(.horizontal, 5).frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading).allowsHitTesting(false).accessibilityHidden(true)
            TextEditor(text: $text).font(.system(size: 12.5)).scrollContentBackground(.hidden).scrollDisabled(true)
        }
        .padding(.vertical, 5).padding(.horizontal, 2)
        .background(RoundedRectangle(cornerRadius: 6).fill(.white)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.black.opacity(0.25)))
    }
}

struct SetupView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: Store
    @StateObject private var m = SetupModel.shared
    @State private var over = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(SetupModel.steps[m.step]).font(.system(size: 20, weight: .bold))
                Spacer()
                Text("Step \(m.step + 1) of \(SetupModel.steps.count)").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(m.step + 1), total: Double(SetupModel.steps.count)).tint(Paper.limeEdge)
            ScrollView { page.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 10).padding(.bottom, 6) }
            HStack {
                if m.step > 0 { Button("Back") { m.go(m.step - 1) } }
                if m.step < SetupModel.steps.count - 1 { Button(m.step == 0 ? "Skip set up" : "Finish later") { m.finish(store, search: false); dismiss() }
                    .help("Keeps what you typed. Open Set up again with the person button at the top.") }
                Spacer()
                if m.step < SetupModel.steps.count - 1 {
                    Button(m.step == 0 ? "Start" : "Next") { m.go(m.step + 1) }
                        .buttonStyle(.borderedProminent).tint(green).keyboardShortcut(.defaultAction).disabled(m.reading)
                } else {
                    Button("Go to the app") { m.finish(store, search: false); dismiss() }
                    Button("Find jobs now") { m.finish(store, search: true); dismiss() }.buttonStyle(.borderedProminent).tint(green).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(18)
        .frame(width: 456, height: 640)
        .foregroundStyle(Paper.ink).background(Paper.sheet)
        .environment(\.colorScheme, .light)
        .interactiveDismissDisabled()
        .onAppear { m.load() }
    }
    private var green: Color { Color(red: 0.25, green: 0.50, blue: 0.05) }

    @ViewBuilder private var page: some View {
        switch m.step {
        case 0: welcome
        case 1:
            VStack(alignment: .leading, spacing: 10) {
                text("You bring your own AI. Pick one and press Connect. You can change it at any time with the brain button.")
                AISettingsView(embedded: true)
                text("No AI? Press Next. You can still find jobs, browse and fill forms. You then write letters yourself.").opacity(0.7)
            }
        case 2: about
        case 3: workSoFar
        case 4: want
        case 5: forms
        default: ready
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            text("Apply Deck finds jobs that fit your life, writes your resume and letters for each one, and shows where each job can lead.")
            text("It knows nothing about you yet. The next steps ask for your own answers. It takes about 10 minutes, or less if you have a resume file.")
            VStack(alignment: .leading, spacing: 8) {
                point("lock", "Your answers stay on this Mac, in the app's data folder.")
                point("brain", "Your AI sees your work history when it writes for you. It does not see your email, phone or personal form answers.")
                point("hand.raised", "Each permission lasts for one session. You can say no and still use the app.")
                point("paperplane", "The app never submits an application. You press Submit.")
            }
        }
    }
    private var about: some View {
        VStack(alignment: .leading, spacing: 12) {
            text("This goes at the top of your resume and into application forms.")
            field("Full name", $m.name, "As you want employers to see it")
            field("Email", $m.email, "name@example.com")
            field("Phone", $m.phone, "555-123-4567")
            field("City and state", $m.city, "Austin, TX")
            field("Country", $m.country, "United States")
            choice("Time zone", SetupModel.zones, $m.zone, none: "Not set")
            text("The job boards in this version search for remote jobs open to people in the US.").opacity(0.7)
        }
    }
    private var workSoFar: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 6) {
                Image(systemName: "doc.text").font(.system(size: 22))
                Text("Drop your resume here (Word or PDF)").font(.system(size: 13, weight: .semibold))
                Button("Choose a file") { choose() }.disabled(m.reading)
                Text("Your AI copies the facts into the boxes below. Your email and phone are removed first.").font(.system(size: 11)).opacity(0.7).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(over ? Paper.lime.opacity(0.5) : .white))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 3])).foregroundStyle(Paper.limeEdge))
            .onDrop(of: [.fileURL], isTargeted: $over) { p in
                _ = p.first?.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in m.readResume(u) } } }
                return !p.isEmpty
            }
            if !m.note.isEmpty { HStack { if m.reading { ProgressView().controlSize(.small) }; text(m.note).fontWeight(.semibold) } }
            field("What you do, in one line", $m.headline, "Barista who trains new staff")
            Text("Your jobs, newest first").font(.system(size: 13, weight: .semibold))
            ForEach($m.jobs) { $j in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Job title", text: $j.title)
                        Button { m.jobs.removeAll { $0.id == j.id } } label: { Label("Remove this job", systemImage: "trash").labelStyle(.iconOnly) }.buttonStyle(.plain).help("Remove this job")
                    }
                    HStack { TextField("Employer", text: $j.company); TextField("Dates, for example 2021 to present", text: $j.dates) }
                    LinesBox(text: $j.did, hint: "What you did, one fact per line")
                }
                .textFieldStyle(.roundedBorder).font(.system(size: 12)).padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white))
            }
            Button { m.jobs.append(PastJob()) } label: { Label("Add a job", systemImage: "plus") }
            text("Work for family, volunteering and your own projects count. Say what they were.").opacity(0.7)
            area("Skills and tools you really use, with commas between", $m.skills, "Customer service, Excel, scheduling")
            area("School and certificates, one per line", $m.education, "Central High School, diploma")
        }
    }
    private var want: some View {
        VStack(alignment: .leading, spacing: 12) {
            text("This decides which jobs the app looks for, how it scores them, and which career paths it shows.")
            area("Jobs you want now, with commas between", $m.targets, "Office assistant, scheduler")
            area("Where you want your career to go, one goal per line", $m.goals, "Lead a small team\nWork in healthcare")
            field("Fields you like", $m.industries, "Healthcare, education")
            area("Work you enjoy, one per line", $m.enjoys, "Helping people solve problems")
            choice("Your level", SetupModel.levels, $m.level, none: "Not set")
            choice("Where you want to work", SetupModel.setups, $m.workSetup, none: "Not set")
            VStack(alignment: .leading, spacing: 4) {
                Text("Pay").font(.system(size: 12, weight: .semibold))
                HStack {
                    TextField("Lowest you accept", text: $m.payFloor); TextField("What you aim for", text: $m.payTarget)
                    Picker("", selection: $m.payYearly) { Text("per hour").tag(false); Text("per year").tag(true) }.labelsHidden().fixedSize()
                }.textFieldStyle(.roundedBorder)
                if !m.savedPay.isEmpty { text("Saved now: \(m.savedPay). Leave the boxes empty to keep it.").opacity(0.7) }
            }
            field("Hours that work for you", $m.schedule, "Weekdays, done by 5 pm")
            area("Things you will not do, one per line", $m.avoid, "Night shifts\nCold calls")
        }
    }
    private var forms: some View {
        VStack(alignment: .leading, spacing: 12) {
            text("Many applications ask these questions. Save an answer and the app fills it in. Leave \"\(SetupModel.later)\" and it asks you on each form.")
            ForEach(SetupModel.work, id: \.key) { answer($0) }
            Divider()
            text("The next questions are personal and optional. Employers collect them for equal opportunity reports. They stay on this Mac, and your AI never sees them.")
            ForEach(SetupModel.personal, id: \.key) { answer($0) }
        }
    }
    private var ready: some View {
        VStack(alignment: .leading, spacing: 14) {
            text("You are ready. This is what the app knows now:")
            VStack(alignment: .leading, spacing: 8) {
                check(!m.name.isEmpty && !m.email.isEmpty, "Name and email", "Needed for resumes and forms")
                check(!m.jobs.isEmpty, "\(m.jobs.count) job\(m.jobs.count == 1 ? "" : "s") in your work history", "Needed for a resume")
                check(!SetupModel.items(m.targets).isEmpty, "The jobs you want now", "Without this, the search looks in every field")
                check(!m.goals.isEmpty, "Your career goals", "Needed for career paths that fit you")
                check(AIConfig.load().tested == true, "Your AI: \(AIConfig.load().summary)", "Not tested yet. Go back to step 2 to connect it")
            }
            text("Find jobs now searches the job boards for the jobs you want. It asks for your permission first.").opacity(0.7)
            text("When you get a job, press \"I got this job\" on its card in Sent. The Path tab then shows where it can lead.").opacity(0.7)
        }
    }

    // MARK: Small parts

    private func text(_ s: String) -> Text { Text(s).font(.system(size: 12.5)) }
    private func point(_ icon: String, _ s: String) -> some View { Label { Text(s).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: icon).foregroundStyle(green) } }
    private func field(_ label: String, _ v: Binding<String>, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 3) { Text(label).font(.system(size: 12, weight: .semibold)); TextField(hint, text: v).textFieldStyle(.roundedBorder) }
    }
    private func area(_ label: String, _ v: Binding<String>, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 3) { Text(label).font(.system(size: 12, weight: .semibold)); LinesBox(text: v, hint: hint) }
    }
    private func choice(_ label: String, _ list: [String], _ v: Binding<String>, none: String) -> some View {
        HStack {
            Text(label).font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true); Spacer()
            Picker("", selection: v) {
                Text(none).tag("")
                if !v.wrappedValue.isEmpty && !list.contains(v.wrappedValue) { Text(v.wrappedValue).tag(v.wrappedValue) }
                ForEach(list, id: \.self) { Text($0).tag($0) }
            }.labelsHidden().frame(width: 200)
        }
    }
    private func answer(_ q: SetupModel.Question) -> some View {
        choice(q.title, q.choices, Binding(get: { m.answers[q.key] ?? "" }, set: { m.answers[q.key] = $0.isEmpty ? nil : $0 }), none: SetupModel.later)
    }
    private func check(_ ok: Bool, _ s: String, _ why: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) { Text(s).font(.system(size: 12.5, weight: .semibold)); if !ok { Text(why).font(.system(size: 11)).opacity(0.7) } }
        } icon: { Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(ok ? green : .secondary) }
    }
    private func choose() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.pdf, .rtf, .plainText] + ["docx", "doc"].compactMap { .init(filenameExtension: $0) }
        if p.runModal() == .OK, let u = p.url { m.readResume(u) }
    }
}
