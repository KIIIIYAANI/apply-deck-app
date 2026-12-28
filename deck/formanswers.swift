// Your answers to the standard form questions (work authorization, gender, veteran status and so on).
// The code has no answers of its own. They come from Your details, which you fill in during Set up.
// No saved answer = the question goes to a question card, and you decide.
import Foundation

@MainActor
enum FormAnswers {
    static let decline = "decline|prefer not|don.?t wish|do not wish|choose not|not to (say|answer|disclose|self)|rather not|don.?t want"

    /// Which saved detail answers this question. nil = not a standard question.
    static func key(_ l: String) -> String? {
        let has = { (s: String) in l.contains(s) }
        if has("pronoun") { return "pronouns" }
        if has("transgender") || has("non binary") || has("non-binary") || has("gender non") { return "transgender question" }
        if has("sexual orientation") { return "sexual orientation" }
        if has("gender") { return "gender" }
        if has("disabilit") { return "disability" }
        if has("veteran") || has("military") || has("served in") { return "veteran" }
        if has("hispanic") || has("latino") { return "hispanic" }
        if has("race") || has("ethnic") { return "ethnicity" }
        if has("sponsor") { return "visa sponsorship" }
        if has("right to work") || ((has("authori") || has("eligible") || has("legally")) && has("work")) { return "work authorized us" }
        return nil
    }

    static func saved(_ key: String) -> String {
        Details.shared.pairs.first { $0.first?.lowercased() == key }.flatMap { $0.count > 1 ? $0[1] : nil }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Patterns to try, in order, against the choices on the form.
    /// A saved answer can say "Prefer not to answer", a plain answer, or both ("... when optional; Woman only when required").
    static func patterns(_ key: String, required: Bool, value given: String? = nil) -> [String]? {
        let v = (given ?? saved(key == "hispanic" ? "ethnicity" : key)).lowercased()
        guard !v.isEmpty else { return nil }
        let has = { (re: String) in v.range(of: re, options: .regularExpression) != nil }
        if key == "hispanic" { return has("hispanic|latin") ? ["^yes\\b", "^hispanic"] : nil }
        let declines = has(decline), onlyRequired = has("only (when|if)[^;]*required|if required")
        let real = answer(key, v, has)
        if real.isEmpty { return declines ? [decline] : [NSRegularExpression.escapedPattern(for: v)] }
        if onlyRequired { return required ? real : (declines ? [decline] + real.prefix(2) : nil) }
        return declines ? [decline] : real
    }

    private static func answer(_ key: String, _ v: String, _ has: (String) -> Bool) -> [String] {
        let yes = has("^yes\\b"), no = has("^no\\b")
        switch key {
        case "pronouns":
            if has("\\bthey\\b") { return ["^they\\b", "they/them", "they, them"] }
            if has("\\bshe\\b") { return ["^she\\b", "she/her", "she, her"] }
            if has("\\bhe\\b") { return ["^he\\b", "he/him", "he, him"] }
        case "gender":
            if has("non.?binary") { return ["non.?binary"] }
            if has("\\b(woman|female)\\b") { return ["^woman$", "^female$", "\\bwoman\\b", "\\bfemale\\b"] }
            if has("\\b(man|male)\\b") { return ["^man$", "^male$", "\\bman\\b", "\\bmale\\b"] }
        case "disability":
            if no { return ["^no\\b", "do not have", "don.?t have"] }
            if yes { return ["^yes\\b", "^i have a"] }
        case "veteran":
            if no { return ["not a protected veteran", "i am not a", "not a veteran", "^no\\b", "have not served"] }
            if yes { return ["^yes\\b", "^i identify as", "^i am a (protected )?veteran"] }
        case "ethnicity":
            if has("two or more|multi") { return ["two or more", "multiracial", "mixed"] }
            if has("american indian|native american|alaska") { return ["american indian", "alaska native", "native american", "indigenous"] }
            if has("hawaiian|pacific") { return ["native hawaiian", "pacific islander"] }
            if has("black|african") { return ["\\bblack\\b", "african american"] }
            if has("asian") { return ["\\basian\\b"] }
            if has("hispanic|latin") { return ["hispanic", "latin[oax]"] }
            if has("white") { return ["\\bwhite\\b", "caucasian"] }
            if has("middle eastern|north african") { return ["middle eastern", "north african"] }
        default:
            if no { return ["^no\\b"] }
            if yes { return ["^yes\\b"] }
        }
        return []
    }
}
