// Help on the question cards: what a question means, and answers taken from your own profile.
// All of this runs on this Mac. Only "Help me answer" uses your AI.
import SwiftUI
import AppKit

struct QuestionHelp {
    struct Suggestion: Hashable { let from: String, value: String }   // from = where the answer comes from
    var meaning = ""
    var tip = ""
    var suggestions: [Suggestion] = []

    private struct Profile: Decodable {
        struct Job: Decodable { let title: String?, company: String?, dates: String? }
        struct Life: Decodable { let salary_floor: String? }
        let experience: [Job]?, education: [String]?, lifestyle: Life?
    }
    /// Your jobs, newest first as in the profile. Your own app projects are left out: they are not an employer.
    private static func jobs(_ p: Profile?) -> [Profile.Job] {
        (p?.experience ?? []).filter { j in
            let t = ((j.title ?? "") + " " + (j.company ?? "")).lowercased()
            return !t.contains("self-directed") && !t.contains("app project")
        }
    }
    private static func isNow(_ j: Profile.Job) -> Bool { (j.dates ?? "").range(of: "present|current|now", options: [.regularExpression, .caseInsensitive]) != nil }
    private static func employer(_ j: Profile.Job) -> String { (j.company ?? "").components(separatedBy: ",").first?.components(separatedBy: " (").first ?? "" }

    @MainActor static func make(_ f: FormField, card: Card) -> QuestionHelp {
        let p = try? JSONDecoder().decode(Profile.self, from: Data(contentsOf: URL(fileURLWithPath: Paths.root + "/data/profile.json")))
        var h = topic(f, card: card, p)
        // An answer you gave before to nearly the same question.
        if let s = AnswerBank.shared.lookup(f.title, company: card.company) { h.suggestions.insert(.init(from: "You answered this before", value: s), at: 0) }
        for d in Details.shared.items where h.suggestions.isEmpty && AnswerBank.similar(d.label, f.title) { h.suggestions.append(.init(from: "Your details", value: d.value)) }
        h.suggestions = h.suggestions.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // On a question with choices, only offer what the site offers.
        if let o = f.options, !o.isEmpty {
            h.suggestions = h.suggestions.compactMap { s in o.first { $0.caseInsensitiveCompare(s.value) == .orderedSame }.map { .init(from: s.from, value: $0) } }
        }
        if let o = f.options, h.suggestions.isEmpty, f.title.range(of: "hear about|find out about|learn about", options: [.regularExpression, .caseInsensitive]) != nil, !(card.postedSource ?? "").isEmpty,
           let m = o.first(where: { $0.range(of: "job ?(board|site)|online", options: [.regularExpression, .caseInsensitive]) != nil }) { h.suggestions = [.init(from: "Apply Deck found this job on \(card.postedSource!)", value: m)] }
        return h
    }

    @MainActor private static func topic(_ f: FormField, card: Card, _ p: Profile?) -> QuestionHelp {
        let l = f.title.lowercased()
        let has = { (re: String) in l.range(of: re, options: .regularExpression) != nil }
        let all = jobs(p), now = all.filter(isNow)
        let short = l.count <= 70   // a long question can contain these words and ask something else

        if has("race|ethnic|hispanic|latino|gender|veteran|disabilit|sexual orientation|transgender") {
            return .init(meaning: "The employer collects this for equal opportunity reports.", tip: "It is your choice. Most forms let you decline to answer.")
        }
        if has("sponsor") { return .init(meaning: "Whether the company would have to support a work visa for you, now or later.", tip: "\"No\" means you can work in the US without the company's help.") }
        if has("right to work|(authori[sz]ed|eligible|legally).*work") { return .init(meaning: "Whether you can legally work in the country of the job.", tip: "This is a legal statement, so answer it yourself.") }
        guard short else { return .init() }

        if has("(current|present) (company|employer|organi[sz]ation)|^(company|employer)$") {
            return .init(meaning: "The name of the place you work for now. Recruiters use it to see what you do at the moment.",
                         tip: now.isEmpty ? "If you do not have a job now, leave it blank if you can, or write \"Not currently employed\"."
                                          : "If you work for yourself, \"Self-employed\" is a correct answer.",
                         suggestions: now.map { .init(from: "Your profile: \($0.title ?? "")", value: employer($0)) })
        }
        if has("(current|present) (job )?(title|position|role)|^(job )?title$") {
            return .init(meaning: "What your job is called now.", tip: "Use the same title as on your resume.", suggestions: now.map { .init(from: "Your profile: \(employer($0))", value: $0.title ?? "") })
        }
        if has("(previous|last|most recent|recent|former) (company|employer)") {
            return .init(meaning: "A place you worked before this job.", tip: "Use a name that is also on your resume.",
                         suggestions: all.filter { !isNow($0) && !($0.dates ?? "").isEmpty }.prefix(3).map { .init(from: "\($0.title ?? ""), \($0.dates ?? "")", value: employer($0)) })
        }
        if has("linkedin") { return .init(meaning: "The web address of your LinkedIn profile.", tip: "Open your profile in the browser and copy the address. If you have none, leave it blank if you can.") }
        if has("github|portfolio|website|personal site") { return .init(meaning: "A web page that shows your work.", tip: "Useful for creative and technical jobs. For other jobs you can leave it blank if it is optional.") }
        if has("preferred (first )?name|nickname|go by") { return .init(meaning: "The name you want people to use when they talk to you.", tip: "Leave it blank if it is the same as your first name.") }
        if has("pronoun") { return .init(meaning: "How people should refer to you, for example they/them.", tip: "Leave it blank if you do not want to say.") }
        if has("salary|compensation|pay (rate|expect|range)|(expected|desired|hourly) (pay|rate|wage)|wage") {
            var s: [Suggestion] = []
            if !card.pay.isEmpty { s.append(.init(from: "Pay in this job's listing", value: card.pay)) }
            if let t = p?.lifestyle?.salary_floor, let r = t.range(of: "target ") { s.append(.init(from: "Your own target", value: String(t[r.upperBound...]))) }
            return .init(meaning: "The pay you want. The company checks that it fits their budget.",
                         tip: card.pay.isEmpty ? "A range is safer than one number." : "The listing shows the pay, so an answer inside that range is safe. Do not go below it.", suggestions: s)
        }
        if has("start date|when (can|could) you start|available to start|availability to start|notice period|earliest") {
            return .init(meaning: "The first day you could work.", tip: "If you must tell another employer first, allow two weeks.", suggestions: [.init(from: "If you are free now", value: "Immediately"), .init(from: "If you need notice", value: "Two weeks after an offer")])
        }
        if has("hear about|find (out )?about (us|this)|learn about (us|this)|^source$|referral source") {
            let src = (card.postedSource ?? "").trimmingCharacters(in: .whitespaces)
            return .init(meaning: "Where you saw the job. The company uses it to see which ads work. It does not affect your chances.", tip: "", suggestions: src.isEmpty ? [] : [.init(from: "Where Apply Deck found this job", value: src.prefix(1).uppercased() + src.dropFirst())])
        }
        if has("referr|who told you|employee name") { return .init(meaning: "The name of someone at the company who suggested you.", tip: "If nobody did, leave it blank or write \"None\".") }
        if has("cover letter|message to (the )?(hiring|recruit)|additional information|anything else") {
            let t = card.letter.isEmpty ? "" : AnyJob.plainText(URL(fileURLWithPath: card.letter))
            return .init(meaning: has("cover letter") ? "A short letter about why you want this job and what you bring." : "A place to add something your resume does not show.",
                         tip: has("cover letter") ? "" : "You can leave it blank if it is optional, or use your cover letter.", suggestions: t.isEmpty ? [] : [.init(from: "Your cover letter for this job", value: t)])
        }
        if has("education|degree|school|university|college") {
            return .init(meaning: "The highest level of school you finished or attended.", tip: "Do not claim a degree you did not finish.", suggestions: (p?.education ?? []).map { .init(from: "Your profile", value: $0) })
        }
        if has("zip|postal") { return .init(meaning: "The postal code of where you live.", tip: "Used to check your state and time zone.") }
        if has("street|address") && !has("email") { return .init(meaning: "Where you live.", tip: "If it is optional at this stage, city and state are usually enough.") }
        if has("years? of|how many years") { return .init(meaning: "How long you did this kind of work.", tip: "Count only real work in this area. \"Less than 1 year\" is an honest answer.") }
        return .init()
    }
}

/// The help block on a question card.
struct QuestionHelpView: View {
    let field: FormField
    let card: Card
    let use: (String) -> Void        // puts a suggestion in the answer box
    @StateObject private var ai = Answers(helper: true)
    @State private var help = QuestionHelp()
    @State private var draft: DraftAnswer?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            let meaning = !help.meaning.isEmpty ? help.meaning : (draft?.meaning ?? "")
            if !meaning.isEmpty { line("What it means", meaning) }
            if !help.tip.isEmpty { line("Tip", help.tip) }
            ForEach(help.suggestions.prefix(4), id: \.self) { s in suggestion(s.from, s.value) }
            if let d = draft {
                if !d.answer.isEmpty { suggestion("Draft from your resume and profile", d.answer) }
                if !d.note.isEmpty { line(d.answer.isEmpty ? "Only you know this" : "Note", d.note) }
                ForEach(d.warn, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(orange).fixedSize(horizontal: false, vertical: true) }
            }
            HStack {
                Button { ask() } label: { Label(draft == nil ? "Help me answer" : "Try again", systemImage: "sparkles") }.disabled(ai.busy)
                    .help("Your AI explains the question and drafts an answer from your resume, cover letter and this job")
                if ai.busy { ProgressView().controlSize(.small); Text("Working on it").font(.system(size: 11)).opacity(0.7); Button("Stop") { ai.stop() } }
                else if let p = ai.progress, p.failed { Text(p.text).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                Spacer()
            }.controlSize(.small)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Paper.lime.opacity(0.22)))
        .onAppear { help = QuestionHelp.make(field, card: card) }
        .onDisappear { ai.stop() }
    }
    private var orange: Color { Color(red: 0.65, green: 0.30, blue: 0) }
    private func line(_ head: String, _ t: String) -> some View {
        (Text(head + ": ").font(.system(size: 11, weight: .semibold)) + Text(t).font(.system(size: 11))).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
    private func suggestion(_ from: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(from).font(.system(size: 10)).opacity(0.65).lineLimit(1)
                Text(value).font(.system(size: 12, weight: .medium)).lineLimit(6).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Use this") { use(value) }.controlSize(.small)
        }
        .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(.white))
    }
    private func ask() {
        ai.suggest(question: field.title + ((field.options ?? []).isEmpty ? "" : "\nChoices: " + field.options!.joined(separator: " | ")), hint: field.hint ?? "", card: card) { draft = $0 }
    }
}
