// Question cards: whatever Apply Deck couldn't answer, one card at a time over the application.
// Drag a card right (or press Save) to answer, left (or Skip) to come back to it later; the cards keep
// rotating until everything is answered. Each answer goes onto the page right away and is remembered
// for future applications (data/answers.json on this Mac).
import SwiftUI
import AppKit

struct QuestionDeckView: View {
    @ObservedObject var portal: Portal
    @State private var text = ""
    @State private var picked: Set<String> = []
    @State private var filter = ""
    @State private var remember = true
    @State private var drag: CGFloat = 0
    @State private var working = false
    @State private var note = ""
    @FocusState private var typing: Bool

    private var q: FormField? { portal.questions.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "rectangle.stack.fill").foregroundStyle(Paper.limeEdge)
                let req = portal.questions.filter(\.required).count
                Text(portal.questions.isEmpty ? "All done" : "\(portal.questions.count) question\(portal.questions.count == 1 ? "" : "s") left" + (req > 0 ? " · \(req) required" : ""))
                    .font(.system(size: 11, weight: .semibold)).opacity(0.75)
                Spacer()
                if portal.questions.contains(where: { !$0.required && !$0.isConsent }) {
                    Button("Leave optional ones blank") { portal.leaveOptionalBlank() }.buttonStyle(.link).font(.system(size: 10))
                }
                Button { withAnimation { portal.showDeck = false } } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Hide the cards (open them again from the side panel)")
            }
            if let q { card(q).id(q.key) } else { doneView }
        }
        .padding(16)
        .frame(width: 500)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Paper.limeEdge, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
        .offset(x: drag)
        .rotationEffect(.degrees(Double(drag) / 30))
        .gesture(
            DragGesture(minimumDistance: 25)
                .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) { drag = v.translation.width } }
                .onEnded { v in
                    let w = v.translation.width
                    withAnimation(.spring(response: 0.3)) { drag = 0 }
                    guard let q else { return }
                    if w < -110 { skip(q) } else if w > 110 { save(q) }
                }
        )
        .foregroundStyle(Paper.ink)
        .onChange(of: q?.key) { _ in reset() }
        .onAppear { reset() }
    }

    @ViewBuilder private func card(_ q: FormField) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if q.isConsent { tag("Agreement", .orange) } else if q.required { tag("Required *", .red) } else { tag("Optional", .gray) }
                Button("Show me on the page") { portal.reveal(q); if q.isUnnamed { withAnimation { portal.showDeck = false } } }.buttonStyle(.link).font(.system(size: 10))
            }
            Text(q.title).font(.system(size: q.title.count > 140 ? 12.5 : 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            context(q)

            if !q.isConsent && !q.isUnnamed {
                QuestionHelpView(field: q, card: portal.card) { v in
                    if let o = q.options, !o.isEmpty { if let m = o.first(where: { $0.caseInsensitiveCompare(v) == .orderedSame }) { picked = [m] } else { note = "That is not one of the choices. Pick the closest one." } }
                    else { text = v; typing = true }
                }.id(q.key)
            }
            if q.isConsent {
                Text("This is an agreement, so only you can tick it. Read it on the page, tick it there if you agree, then press Done.")
                    .font(.system(size: 11)).opacity(0.75).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer(); Button("Done") { portal.leaveBlank(q) }.buttonStyle(.borderedProminent).tint(Paper.limeEdge) }
            } else if let opts = q.options, !opts.isEmpty {
                choices(q, opts)
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text)
                        .font(.system(size: 12)).focused($typing)
                        .frame(height: q.kind == "textarea" ? 110 : 54)
                        .scrollContentBackground(.hidden)
                        .padding(4).background(RoundedRectangle(cornerRadius: 8).fill(Paper.sheet))
                    if text.isEmpty {
                        Text("Type, or press the microphone and speak").font(.system(size: 12)).opacity(0.4).padding(.horizontal, 9).padding(.vertical, 12).allowsHitTesting(false)
                    }
                }
                HStack {
                    Button { dictate() } label: { Label("Dictate", systemImage: "mic.fill") }
                        .help("Speak your answer. Starts macOS Dictation (you can also press the Globe/fn key twice).")
                    Spacer()
                }.controlSize(.small)
            }
            if !q.isConsent {
                if !q.isUnnamed { Toggle("Remember this answer for future applications", isOn: $remember).font(.system(size: 10)).toggleStyle(.checkbox) }
                if !note.isEmpty { Text(note).font(.system(size: 10)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 8) {
                    Button { skip(q) } label: { Label("Skip", systemImage: "arrow.left") }
                        .keyboardShortcut(.leftArrow, modifiers: .command).help("Come back to it later (⌘←). Or drag the card left.")
                    if !q.required { Button("Leave blank") { portal.leaveBlank(q) } }
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    Button { save(q) } label: { Label("Save", systemImage: "arrow.right") }
                        .buttonStyle(.borderedProminent).tint(Paper.limeEdge)
                        .keyboardShortcut(.return, modifiers: .command).help("Put it on the page (⌘Return). Or drag the card right.")
                        .disabled(working || current(q).isEmpty)
                }
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder private func choices(_ q: FormField, _ opts: [String]) -> some View {
        let multi = q.kind == "check"
        VStack(alignment: .leading, spacing: 6) {
            if opts.count > 10 {
                TextField("Search the choices", text: $filter).textFieldStyle(.roundedBorder).font(.system(size: 11))
            }
            ScrollView {
                FlowLayout(spacing: 6) {
                    ForEach(opts.filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }, id: \.self) { o in
                        let on = picked.contains(o)
                        Button {
                            if multi { if on { picked.remove(o) } else { picked.insert(o) } }
                            else { picked = [o]; save(q) }   // one tap answers a single-choice question
                        } label: {
                            Text(o).font(.system(size: 11, weight: on ? .bold : .regular)).multilineTextAlignment(.leading)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(on ? Paper.lime : Paper.sheet))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Paper.limeEdge : Color.black.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 190)
            Text(multi ? "Pick all that apply, then Save." : "Tap your answer.").font(.system(size: 10)).opacity(0.6)
        }
    }

    /// Where the question comes from, so you can answer it with confidence.
    @ViewBuilder private func context(_ q: FormField) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            let place = [q.site.map { "Site: \($0)" }, q.section.flatMap { $0.isEmpty ? nil : "Section: \($0)" }].compactMap { $0 }
            if !place.isEmpty { Text(place.joined(separator: "  ·  ")).font(.system(size: 10)).opacity(0.6) }
            if let h = q.hint, !h.isEmpty {
                Text("The site says: \(h)").font(.system(size: 11)).opacity(0.8).fixedSize(horizontal: false, vertical: true)
            }
            if q.isUnnamed {
                Text("Press \"Show me on the page\". The app hides this card and marks the box in yellow. Read the text next to it, then open the cards again from the side panel, or type on the page.")
                    .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            }
            Text(q.required ? "The site needs an answer before you can submit." : "The site does not need an answer. If you are not sure, press Leave blank.")
                .font(.system(size: 10)).opacity(0.6).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var doneView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Everything is answered", systemImage: "checkmark.seal.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Paper.limeEdge)
            Text("Look over the page, then press the site's Submit button yourself. After that, press \"I submitted it\" in the side panel.")
                .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Close") { withAnimation { portal.showDeck = false } }.buttonStyle(.borderedProminent).tint(Paper.limeEdge) }
        }
    }

    private func tag(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 9, weight: .bold)).foregroundStyle(c)
            .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(c.opacity(0.12)))
    }
    private func current(_ q: FormField) -> [String] {
        if let o = q.options, !o.isEmpty { return o.filter { picked.contains($0) } }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? [] : [t]
    }
    private func reset() { text = ""; picked = []; filter = ""; note = ""; remember = true }
    private func skip(_ q: FormField) { withAnimation(.easeOut(duration: 0.2)) { portal.skip(q) } }
    private func save(_ q: FormField) {
        let v = current(q)
        guard !v.isEmpty, !working else { return }
        working = true; note = ""
        Task {
            let ok = await portal.answer(q, with: v, remember: remember)
            working = false
            if !ok { note = "The page didn't take that answer. Press \"Show me on the page\" and enter it there, then Skip." }
        }
    }
    /// Starts macOS Dictation in the answer box.
    private func dictate() {
        typing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.sendAction(Selector(("startDictation:")), to: nil, from: nil)
        }
    }
}
