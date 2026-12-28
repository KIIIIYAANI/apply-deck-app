// Your details: the answers that go on almost every application (name, email, city, defaults...).
// You can edit, add and delete each one. Saved only on this Mac, in data/details.json.
// Questions you answered on two or more applications are added here automatically.
import SwiftUI
import AppKit

struct Detail: Codable, Hashable, Identifiable {
    var label: String
    var value: String
    var source: String   // "profile", "answers" (asked on 2+ applications) or "you"
    var id: String { label.lowercased() }
}

@MainActor
final class Details: ObservableObject {
    static let shared = Details()
    private let url = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/details.json")
    private struct File: Codable { var edits: [Detail] = []; var deleted: [String] = [] }
    private var file = File()
    @Published private(set) var items: [Detail] = []
    private var base: [[String]] = []

    init() { if let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(File.self, from: d) { file = f } }

    /// Builds the list: profile details, then repeated answers, with your edits and deletions applied.
    func rebuild(profile: [[String]]) {
        base = profile
        var list: [Detail] = profile.compactMap { r in r.count > 1 ? Detail(label: r[0].prefix(1).uppercased() + r[0].dropFirst(), value: r[1], source: "profile") : nil }
        for a in AnswerBank.shared.repeated where !list.contains(where: { AnswerBank.similar($0.label, a.q) }) {
            list.append(Detail(label: a.q.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespaces), value: a.a, source: "answers"))
        }
        for e in file.edits {
            if let i = list.firstIndex(where: { $0.id == e.id }) { list[i].value = e.value } else { list.append(e) }
        }
        items = list.filter { d in !file.deleted.contains(d.id) }
    }
    func refresh() { rebuild(profile: base) }
    /// The same list as label/value pairs, for filling forms.
    var pairs: [[String]] { items.map { [$0.label, $0.value] } }

    func set(_ d: Detail) {
        file.edits.removeAll { $0.id == d.id }
        file.edits.append(d)
        file.deleted.removeAll { $0 == d.id }
        save()
    }
    func delete(_ d: Detail) {
        file.edits.removeAll { $0.id == d.id }
        if d.source != "you" { file.deleted.append(d.id) }
        save()
    }
    func restoreAll() { file.deleted = []; save() }
    var deletedCount: Int { file.deleted.count }
    private func save() {
        if let d = try? JSONEncoder().encode(file) { writePrivate(d, to: url) }
        rebuild(profile: base)
    }
}

struct BasicsView: View {
    @ObservedObject var details = Details.shared
    @State private var open = false
    @State private var editing: String? = nil
    @State private var draft = ""
    @State private var adding = false
    @State private var newLabel = ""
    @State private var newValue = ""
    @State private var note = ""
    @State private var hover: String? = nil

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(details.items) { d in row(d) }
                if adding {
                    HStack {
                        TextField("Label", text: $newLabel).frame(width: 110)
                        TextField("Value", text: $newValue)
                        Button("Add") {
                            let l = newLabel.trimmingCharacters(in: .whitespaces), v = newValue.trimmingCharacters(in: .whitespaces)
                            if !l.isEmpty && !v.isEmpty { details.set(Detail(label: l, value: v, source: "you")) }
                            newLabel = ""; newValue = ""; adding = false
                        }.disabled(newLabel.isEmpty || newValue.isEmpty)
                        Button("Cancel") { adding = false }
                    }.textFieldStyle(.roundedBorder).font(.system(size: 11)).controlSize(.small)
                }
                HStack {
                    Button { adding = true } label: { Label("Add a detail", systemImage: "plus") }.buttonStyle(.link)
                    if details.deletedCount > 0 { Button("Bring back deleted (\(details.deletedCount))") { details.restoreAll() }.buttonStyle(.link) }
                    Spacer()
                }.font(.system(size: 10))
                if !note.isEmpty { Text(note).font(.system(size: 10)).foregroundStyle(.secondary) }
                Text("Click a value to change it. Fill puts the value into the box you clicked last in the Apply window. Questions you answer on two or more applications show here with a ↻ mark.")
                    .font(.system(size: 9)).opacity(0.6).fixedSize(horizontal: false, vertical: true)
            }.padding(.top, 6)
        } label: { Text("Your details").font(.system(size: 12, weight: .semibold)) }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Paper.rule.opacity(0.8)))
    }

    @ViewBuilder private func row(_ d: Detail) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                if d.source == "answers" { Text("↻").help("Asked on two or more applications") }
                Text(d.label).lineLimit(2)
            }
            .font(.system(size: 11, weight: .semibold)).frame(width: 110, alignment: .leading)
            if editing == d.id {
                TextField("", text: $draft, onCommit: { var e = d; e.value = draft; details.set(e); editing = nil })
                    .textFieldStyle(.roundedBorder).font(.system(size: 11))
                Button("Save") { var e = d; e.value = draft; details.set(e); editing = nil }.controlSize(.small)
            } else {
                Text(d.value).font(.system(size: 11)).lineLimit(2)
                    .onTapGesture { draft = d.value; editing = d.id }
                    .help("Click to change")
                Spacer()
                CopyButton(text: d.value)
                Button("Fill") { Task { note = await Portal.fill(label: d.label, value: d.value) } }
                    .controlSize(.small).help("Put this into the box you clicked last in the Apply window")
                Button { details.delete(d) } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).opacity(hover == d.id ? 1 : 0.25)
                    .help("Delete this detail")
            }
        }
        .onHover { hover = $0 ? d.id : (hover == d.id ? nil : hover) }
        .contextMenu {
            Button("Change") { draft = d.value; editing = d.id }
            Button("Delete", role: .destructive) { details.delete(d) }
        }
    }
}
