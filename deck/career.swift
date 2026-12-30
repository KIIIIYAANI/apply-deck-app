// Path: where each job you take can lead.
// For a job you took (or are looking at), your AI reads the listing and your profile and shows the skills the job gives you,
// three directions, and the roles on each one. The app then checks the skills against your profile and adds real numbers from your saved listings.
// Saved only on this Mac, in data/career.json.
import SwiftUI
import AppKit

struct PathSkill: Codable, Hashable { let skill, how: String; let stated, have: Bool }
struct PathNeed: Codable, Hashable { let skill, status: String }   // "have", "here" (this job teaches it) or "later"
struct SavedMatch: Codable, Hashable { struct Ex: Codable, Hashable { let title, company, url: String }; let count: Int; let avgPay: Double?; let payCount: Int; let examples: [Ex] }
struct PathStage: Codable, Hashable { let title, after: String; let pay_low, pay_high: Int; let needs: [PathNeed]; let step: String; let saved: SavedMatch? }
struct PathBranch: Codable, Hashable { let name, why: String; let stages: [PathStage] }
struct NextJob: Codable, Hashable { let title, company, url: String; let pay: Double; let same: [String] }
struct PathResult: Codable, Hashable { let ai: Bool; let skills_here: [PathSkill]; let branches: [PathBranch]; let first_steps: [String]; let next: [NextJob] }

struct CareerJob: Codable, Identifiable, Hashable {
    var id = UUID()
    var jobId: String?          // the card it came from
    var title: String, company: String, text = ""
    var taken = false           // false = only a look ahead
    var start = "", end = ""    // "December 2026"
    var inProfile = false       // it was added to the work history
    var learned: [String] = []  // skills you marked as "I can do this now"
    var path: PathResult?
    var changed = false         // your skills changed after the path was made
    var dates: String { start.isEmpty ? "" : "\(start) to \(end.isEmpty ? "present" : end)" }
}

@MainActor
final class Career: ObservableObject {
    static let shared = Career()
    static let url = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/career.json")
    @Published var jobs: [CareerJob] = []
    @Published var selected: UUID?
    @Published var working: UUID?
    @Published var error = ""

    init() { if let d = try? Data(contentsOf: Career.url), let j = try? JSONDecoder().decode([CareerJob].self, from: d) { jobs = j }; selected = jobs.first?.id }
    private func save() { if let d = try? JSONEncoder().encode(jobs) { writePrivate(d, to: Career.url) } }
    var current: CareerJob? { jobs.first { $0.id == selected } ?? jobs.first }
    nonisolated static var thisMonth: String { let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "MMMM yyyy"; return f.string(from: Date()) }

    /// Looks ahead from a job you do not have yet.
    func preview(_ c: Card, text: String = "") {
        if let j = jobs.first(where: { $0.jobId == c.id }) { selected = j.id; if j.path == nil { plan(j.id) }; return }
        add(CareerJob(jobId: c.id, title: c.title, company: c.company, text: text))
    }
    /// You got the job: it joins your timeline and, if you want, your work history.
    func take(jobId: String?, title: String, company: String, text: String = "", start: String, addToProfile: Bool) {
        var j = jobs.first { jobId != nil && $0.jobId == jobId } ?? CareerJob(jobId: jobId, title: title, company: company, text: text)
        jobs.removeAll { $0.id == j.id }
        j.taken = true; j.start = start; j.title = title; j.company = company
        if addToProfile && !j.inProfile {
            var p = ProfileFile.read()
            p["experience"] = [["title": title, "company": company, "dates": j.dates, "highlights": [String]()] as [String: Any]] + (p["experience"] as? [[String: Any]] ?? [])
            ProfileFile.write(p); j.inProfile = true
        }
        add(j)
    }
    private func add(_ j: CareerJob) { jobs.insert(j, at: 0); selected = j.id; save(); plan(j.id) }
    func remove(_ id: UUID) { jobs.removeAll { $0.id == id }; selected = jobs.first?.id; save() }

    func ended(_ id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        let old = jobs[i].dates; jobs[i].end = Career.thisMonth
        if jobs[i].inProfile {
            var p = ProfileFile.read(), e = p["experience"] as? [[String: Any]] ?? []
            if let k = e.firstIndex(where: { $0["title"] as? String == jobs[i].title && $0["company"] as? String == jobs[i].company && $0["dates"] as? String == old }) { e[k]["dates"] = jobs[i].dates; p["experience"] = e; ProfileFile.write(p) }
        }
        save()
    }
    /// "I can do this now": the skill goes into your profile, so your next resumes can use it.
    func toggle(_ skill: String, in id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        var p = ProfileFile.read(), s = p["skills"] as? [String] ?? []
        if jobs[i].learned.contains(skill) {
            jobs[i].learned.removeAll { $0 == skill }
            if !jobs.contains(where: { $0.learned.contains(skill) }) { s.removeAll { $0 == skill } }
        } else {
            jobs[i].learned.append(skill)
            if !s.contains(where: { $0.caseInsensitiveCompare(skill) == .orderedSame }) { s.append(skill) }
        }
        p["skills"] = s; ProfileFile.write(p)
        jobs[i].changed = true; save()
    }
    func knows(_ skill: String) -> Bool { jobs.contains { $0.learned.contains { $0.caseInsensitiveCompare(skill) == .orderedSame } } }

    /// Makes the path. With the AI off, it shows the skills in the listing and saved jobs that use them.
    func plan(_ id: UUID) {
        guard working == nil, let j = jobs.first(where: { $0.id == id }) else { return }
        let useAI = Privacy.shared.allow(.ai, for: "plan where \(j.title) can lead")
        let taken = jobs.filter { $0.taken }.reversed().map { ["title": $0.title, "company": $0.company, "start": $0.start, "end": $0.end, "learned": $0.learned] as [String: Any] }
        let body: [String: Any] = ["job": ["jobId": j.jobId ?? "", "title": j.title, "company": j.company, "text": j.text], "taken": Array(taken), "ai": useAI]
        let input = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        working = id; error = ""
        struct Fail: Decodable { let error: String }
        Task.detached {
            let out = Data((Coach.runNode(["deck/career.mjs"], input: input).split(separator: "\n").last.map(String.init) ?? "").utf8)
            let r = try? JSONDecoder().decode(PathResult.self, from: out), why = (try? JSONDecoder().decode(Fail.self, from: out))?.error
            await MainActor.run {
                self.working = nil
                if let r, let i = self.jobs.firstIndex(where: { $0.id == id }) { self.jobs[i].path = r; self.jobs[i].changed = false; self.save() }
                else if r == nil { self.error = "The path was not made: \(why ?? "no answer")." }
            }
        }
    }
}

/// Asks two things before a job joins your timeline.
struct GotJobSheet: View {
    @Environment(\.dismiss) private var dismiss
    var card: Card?
    @State private var title = ""
    @State private var company = ""
    @State private var text = ""
    @State private var start = Career.thisMonth
    @State private var addToProfile = true
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(card == nil ? "Add a job you have" : "You got the job").font(.system(size: 18, weight: .bold))
            Text("The app adds it to your career path and shows where it can lead.").font(.system(size: 12))
            TextField("Job title", text: $title); TextField("Company", text: $company)
            TextField("Start month, for example \(Career.thisMonth)", text: $start)
            if card == nil {
                TextField("Job description or what you do there (a better path if you add it)", text: $text, axis: .vertical).lineLimit(3...8)
            }
            Toggle("Add it to my work history, for my next resumes", isOn: $addToProfile).font(.system(size: 12))
            HStack {
                Spacer(); Button("Cancel") { dismiss() }
                Button("Show my path") {
                    Career.shared.take(jobId: card?.id, title: title.trimmingCharacters(in: .whitespaces), company: company.trimmingCharacters(in: .whitespaces), text: text, start: start.trimmingCharacters(in: .whitespaces), addToProfile: addToProfile)
                    NotificationCenter.default.post(name: .openPath, object: nil); dismiss()
                }.buttonStyle(.borderedProminent).tint(CareerView.green).keyboardShortcut(.defaultAction).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder).padding(18).frame(width: 400)
        .foregroundStyle(Paper.ink).background(Paper.sheet).environment(\.colorScheme, .light)
        .onAppear { if let c = card { title = c.title; company = c.company } }
    }
}

struct CareerView: View {
    @ObservedObject private var career = Career.shared
    @State private var adding = false
    @State private var pick = Pick(b: 0, s: 0)
    struct Pick: Hashable { var b: Int, s: Int }
    static let green = Color(red: 0.25, green: 0.50, blue: 0.05)
    private let blue = Color(red: 0.10, green: 0.36, blue: 0.66), amber = Color(red: 0.62, green: 0.34, blue: 0)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                timeline
                if let j = career.current { job(j) } else { empty }
            }
            .padding(.leading, 30).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Paper.ink).environment(\.colorScheme, .light)
        .sheet(isPresented: $adding) { GotJobSheet(card: nil) }
        .onChange(of: career.selected) { _ in pick = Pick(b: 0, s: 0) }
    }

    private var empty: some View {
        box {
            Text("See where a job can take you").font(.system(size: 15, weight: .bold))
            Text("When you get a job, press \"I got this job\" on its card in Sent. You then see the skills it gives you, three directions it opens, and the roles on each one.").font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Text("Not there yet? Press \"Where can this lead?\" on any job card to look ahead before you apply.").font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Button("Add a job I have now") { adding = true }.buttonStyle(.borderedProminent).tint(CareerView.green)
        }
    }

    private var timeline: some View {
        FlowLayout(spacing: 6) {
            ForEach(career.jobs) { j in
                Button { career.selected = j.id } label: {
                    Label(j.title, systemImage: j.taken ? (j.end.isEmpty ? "briefcase.fill" : "checkmark") : "eye").font(.system(size: 11, weight: .semibold)).lineLimit(1).frame(maxWidth: 190)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Capsule().fill(j.id == career.current?.id ? Paper.lime : .white)).overlay(Capsule().strokeBorder(Paper.limeEdge.opacity(0.6)))
                }.buttonStyle(.plain).help(j.taken ? "\(j.title), \(j.company). \(j.dates)" : "Looking ahead: \(j.title), \(j.company)")
            }
            if !career.jobs.isEmpty { Button("Add a job") { adding = true }.controlSize(.small) }
        }
    }

    @ViewBuilder private func job(_ j: CareerJob) -> some View {
        box {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(j.taken ? (j.end.isEmpty ? "Your job now" : "A job you had") : "Looking ahead").font(.system(size: 11, weight: .semibold)).foregroundStyle(CareerView.green)
                    Text(j.title).font(.system(size: 16, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                    Text([j.company, j.dates].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12)).opacity(0.75)
                }
                Spacer()
                Menu("More") {
                    Button("Make the path again") { career.plan(j.id) }
                    if j.taken && j.end.isEmpty { Button("This job ended") { career.ended(j.id) } }
                    Button("Remove from Path", role: .destructive) { career.remove(j.id) }
                }.fixedSize().controlSize(.small)
            }
            if career.working == j.id { HStack { ProgressView().controlSize(.small); Text("Planning where this job can lead. This takes up to a minute.").font(.system(size: 12)) } }
            else if career.working != nil && j.path == nil { Text("Waiting for another path to finish.").font(.system(size: 12)) }
            if !career.error.isEmpty { Text(career.error).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            if j.changed && career.working == nil { HStack { Text("Your skills changed.").font(.system(size: 12)); Button("Update the path") { career.plan(j.id) }.controlSize(.small) } }
            if j.path == nil && career.working == nil { Button("Show where this can lead") { career.plan(j.id) }.buttonStyle(.borderedProminent).tint(CareerView.green) }
        }
        if let p = j.path {
            skills(p, j)
            if p.ai { map(p, j); if p.branches.indices.contains(pick.b), p.branches[pick.b].stages.indices.contains(pick.s) { stage(p.branches[pick.b], p.branches[pick.b].stages[pick.s]) } }
            else { withoutAI(p, j) }
            if !p.first_steps.isEmpty {
                box {
                    head(j.taken ? "Do this in your first 90 days" : "If you take it: the first 90 days")
                    ForEach(Array(p.first_steps.enumerated()), id: \.offset) { i, s in Text("\(i + 1). \(s)").font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
                }
            }
            if p.ai { Text("A plan, not a promise. Times and pay ranges are estimates from your AI. Listing numbers come from the jobs saved in this app.").font(.system(size: 11)).opacity(0.7).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func skills(_ p: PathResult, _ j: CareerJob) -> some View {
        box {
            head(p.ai ? "Skills this job gives you" : "Skills this listing asks for")
            if j.taken { Text("Mark a skill when you can really do it. It then goes into your profile for your next resumes.").font(.system(size: 11)).opacity(0.7).fixedSize(horizontal: false, vertical: true) }
            if p.skills_here.isEmpty { Text("The listing does not name skills I know. Turn on your AI for a full path.").font(.system(size: 12)) }
            ForEach(p.skills_here, id: \.self) { s in
                let mine = s.have || career.knows(s.skill)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if j.taken && !s.have {
                        Toggle(isOn: Binding(get: { career.knows(s.skill) }, set: { _ in career.toggle(s.skill, in: j.id) })) { EmptyView() }.toggleStyle(.checkbox).labelsHidden().accessibilityLabel("I can do this now: \(s.skill)")
                    } else { Image(systemName: mine ? "checkmark.circle.fill" : "plus.circle").foregroundStyle(mine ? CareerView.green : blue).font(.system(size: 12)) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(s.skill).font(.system(size: 12, weight: .semibold))
                        Text(s.how + (s.stated ? "" : " (usual for this job, not in the listing)")).font(.system(size: 11)).opacity(0.75).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Text(mine ? "You have it" : "New").font(.system(size: 11, weight: .medium)).foregroundStyle(mine ? CareerView.green : blue)
                }
            }
        }
    }

    /// The map: this job at the top, one column for each direction. Press a role to see it.
    private func map(_ p: PathResult, _ j: CareerJob) -> some View {
        box {
            head("Where it can lead")
            VStack(spacing: 0) {
                Text(j.title).font(.system(size: 12, weight: .bold)).multilineTextAlignment(.center).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Paper.lime)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Paper.limeEdge))
                Fork(n: p.branches.count).stroke(Paper.limeEdge, lineWidth: 2).frame(height: 20)
                HStack(alignment: .top, spacing: 8) {
                    ForEach(Array(p.branches.enumerated()), id: \.offset) { b, br in
                        VStack(spacing: 0) {
                            Text(br.name).font(.system(size: 11, weight: .bold)).foregroundStyle(CareerView.green).multilineTextAlignment(.center).frame(height: 30)
                            ForEach(Array(br.stages.enumerated()), id: \.offset) { s, st in
                                if s > 0 { Rectangle().fill(Paper.limeEdge).frame(width: 2, height: 12) }
                                node(st, on: pick == Pick(b: b, s: s)) { pick = Pick(b: b, s: s) }
                            }
                        }.frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
    private func node(_ s: PathStage, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 3) {
                Text(s.title).font(.system(size: 11.5, weight: .semibold)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Text(s.after).font(.system(size: 10.5)).opacity(0.75).multilineTextAlignment(.center)
                Text("$\(s.pay_low)–\(s.pay_high)/hr").font(.system(size: 10.5, weight: .medium)).monospacedDigit()
            }
            .padding(6).frame(maxWidth: .infinity, minHeight: 74)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Paper.lime.opacity(0.55) : Paper.sheet))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? CareerView.green : Paper.limeEdge.opacity(0.5), lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func stage(_ b: PathBranch, _ s: PathStage) -> some View {
        box {
            Text(s.title).font(.system(size: 15, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            Text("\(s.after) from the start of this job. About $\(s.pay_low)–\(s.pay_high) an hour.").font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Text(b.why).font(.system(size: 12)).opacity(0.8).fixedSize(horizontal: false, vertical: true)
            group("You have", s.needs.filter { status($0) == "have" }, CareerView.green, "checkmark")
            group("This job teaches", s.needs.filter { status($0) == "here" }, blue, "briefcase")
            group("Still to learn", s.needs.filter { status($0) == "later" }, amber, "book")
            VStack(alignment: .leading, spacing: 2) { Text("How to get there").font(.system(size: 12, weight: .semibold)); Text(s.step).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
            if let v = s.saved {
                Text(v.count == 0 ? "None of your saved listings has this title now." : "\(v.count) of your saved listings \(v.count == 1 ? "has" : "have") a title like this\(v.payCount >= 3 ? ". Average top pay: $\(Int((v.avgPay ?? 0).rounded())) an hour" : "").").font(.system(size: 12)).opacity(0.8).fixedSize(horizontal: false, vertical: true)
                ForEach(v.examples, id: \.self) { e in link("\(e.title), \(e.company)", e.url) }
            }
        }
    }
    private func status(_ n: PathNeed) -> String { career.knows(n.skill) ? "have" : n.status }
    @ViewBuilder private func group(_ title: String, _ list: [PathNeed], _ c: Color, _ icon: String) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(c)
                FlowLayout(spacing: 4) { ForEach(list, id: \.self) { n in Text(n.skill).font(.system(size: 11)).padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(c.opacity(0.12))) } }
            }
        }
    }
    private func withoutAI(_ p: PathResult, _ j: CareerJob) -> some View {
        box {
            head("Better-paid jobs that use these skills")
            if p.next.isEmpty { Text("None of your saved listings with these skills pays more. Press New jobs, then make the path again.").font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
            ForEach(p.next, id: \.self) { n in
                VStack(alignment: .leading, spacing: 1) { link("\(n.title), \(n.company)", n.url); Text("Up to $\(Int(n.pay.rounded())) an hour. Same skills: \(n.same.joined(separator: ", "))").font(.system(size: 11)).opacity(0.75).fixedSize(horizontal: false, vertical: true) }
            }
            Text("This list is made without AI. For three career directions, allow your AI and make the path again.").font(.system(size: 11)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
            Button("Make the path with my AI") { career.plan(j.id) }.controlSize(.small)
        }
    }
    @ViewBuilder private func link(_ t: String, _ u: String) -> some View {
        if let url = URL(string: u), url.scheme == "https" || url.scheme == "http" { Link(destination: url) { Text(t).font(.system(size: 12)).underline().multilineTextAlignment(.leading) } } else { Text(t).font(.system(size: 12)) }
    }
    private func head(_ s: String) -> some View { Text(s).font(.system(size: 13, weight: .bold)) }
    private func box<V: View>(@ViewBuilder _ v: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8, content: v).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(.white)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Paper.rule.opacity(0.8)))
    }
}

/// Lines from one point at the top to the middle of each column.
struct Fork: Shape {
    let n: Int
    func path(in r: CGRect) -> Path {
        Path { p in
            guard n > 0 else { return }
            let gap: CGFloat = 8, w = (r.width - gap * CGFloat(n - 1)) / CGFloat(n), xs = (0..<n).map { r.minX + w / 2 + CGFloat($0) * (w + gap) }
            p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.midY))
            p.move(to: CGPoint(x: xs[0], y: r.midY)); p.addLine(to: CGPoint(x: xs[n - 1], y: r.midY))
            for x in xs { p.move(to: CGPoint(x: x, y: r.midY)); p.addLine(to: CGPoint(x: x, y: r.maxY)) }
        }
    }
}
