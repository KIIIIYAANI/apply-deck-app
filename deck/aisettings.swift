// AI settings: connect your own AI, disconnect it, or switch to another one.
// The choice goes in data/ai.json (no secrets). The key goes in the macOS Keychain only,
// and each script gets it as AI_API_KEY while it runs.
import SwiftUI
import AppKit
import Security

enum Keychain {
    private static let service = "Apply Deck AI key"
    static func read() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func save(_ key: String) {
        delete()
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecValueData as String: Data(key.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        SecItemAdd(q as CFDictionary, nil)
    }
    static func delete() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }
}

/// The environment for every node script: your normal one, plus the AI key from the Keychain.
enum NodeEnv {
    static func make() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        if let k = Keychain.read(), !k.isEmpty { env["AI_API_KEY"] = k } else { env["AI_API_KEY"] = nil }
        return env
    }
}

struct AIConfig: Codable, Equatable {
    var provider = "claude-plan"
    var model = ""
    var baseURL = ""
    var tested: Bool? = nil   // the last connection test worked
    static let url = URL(fileURLWithPath: Paths.root).appendingPathComponent("data/ai.json")
    static func load() -> AIConfig { (try? JSONDecoder().decode(AIConfig.self, from: Data(contentsOf: url))) ?? AIConfig() }
    func save() { if let d = try? JSONEncoder().encode(self) { writePrivate(d, to: AIConfig.url) } }

    struct Preset { let id, label: String; let needsKey: Bool; let baseURL, model, help: String }
    static let presets: [Preset] = [
        Preset(id: "claude-plan", label: "Claude: my Claude plan (no key)", needsKey: false, baseURL: "", model: "",
               help: "Uses the Claude Code app on this Mac, signed in to your Claude plan. No key and no extra charge."),
        Preset(id: "anthropic", label: "Claude: API key", needsKey: true, baseURL: "", model: "claude-opus-5-5",
               help: "Get a key at console.anthropic.com. You pay for each use."),
        Preset(id: "openai", label: "OpenAI / ChatGPT: API key", needsKey: true, baseURL: "https://api.openai.com/v1", model: "",
               help: "Get a key at platform.openai.com. Type the model name from your OpenAI account."),
        Preset(id: "gemini", label: "Google Gemini: API key", needsKey: true, baseURL: "https://generativelanguage.googleapis.com/v1beta/openai", model: "",
               help: "Get a key at aistudio.google.com. Type the Gemini model name."),
        Preset(id: "openrouter", label: "OpenRouter: many models, one key", needsKey: true, baseURL: "https://openrouter.ai/api/v1", model: "",
               help: "Get a key at openrouter.ai. Type the model name as OpenRouter shows it."),
        Preset(id: "local", label: "Local model on this Mac (Ollama, LM Studio)", needsKey: false, baseURL: "http://localhost:11434/v1", model: "",
               help: "Nothing leaves this Mac. Ollama uses port 11434; LM Studio uses http://localhost:1234/v1. Type the model name you downloaded."),
        Preset(id: "custom", label: "Other OpenAI-compatible service", needsKey: false, baseURL: "", model: "",
               help: "Type the service address (it ends in /v1 for most services), the model name and a key if it needs one."),
    ]
    var preset: Preset { AIConfig.presets.first { $0.id == provider } ?? AIConfig.presets[0] }
    var summary: String { provider == "claude-plan" ? "Claude plan" : "\(preset.label.components(separatedBy: ":").first ?? provider)\(model.isEmpty ? "" : " · \(model)")" }
}

struct AISettingsView: View {
    var embedded = false   // inside Set up: no window buttons of its own
    @Environment(\.dismiss) private var dismiss
    @State private var cfg = AIConfig.load()
    @State private var key = ""
    @State private var hasKey = Keychain.read() != nil
    @State private var status = ""
    @State private var ok: Bool? = nil
    @State private var testing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !embedded { HStack {
                Label("Connect your AI", systemImage: "brain").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("Now: \(AIConfig.load().summary)").font(.system(size: 10)).foregroundStyle(.secondary)
            } }
            Text("Apply Deck uses this AI to score jobs, write letters, answer questions and coach you. Your profile goes to the service you pick. A local model keeps everything on this Mac.")
                .font(.system(size: 11)).opacity(0.75).fixedSize(horizontal: false, vertical: true)

            Picker("AI", selection: $cfg.provider) {
                ForEach(AIConfig.presets, id: \.id) { p in Text(p.label).tag(p.id) }
            }
            .onChange(of: cfg.provider) { id in
                let p = AIConfig.presets.first { $0.id == id }!
                cfg.baseURL = p.baseURL; cfg.model = p.model; ok = nil; status = ""
            }
            Text(cfg.preset.help).font(.system(size: 10)).opacity(0.7).fixedSize(horizontal: false, vertical: true)

            if cfg.provider != "claude-plan" {
                if cfg.provider == "custom" || cfg.provider == "local" {
                    TextField("Address, for example http://localhost:11434/v1", text: $cfg.baseURL).textFieldStyle(.roundedBorder)
                }
                TextField("Model name", text: $cfg.model).textFieldStyle(.roundedBorder)
                HStack {
                    SecureField(hasKey ? "Key saved in the Keychain (type to replace)" : (cfg.preset.needsKey ? "Paste your API key" : "API key (only if the service needs one)"), text: $key)
                        .textFieldStyle(.roundedBorder)
                    if hasKey { Button("Remove key") { Keychain.delete(); hasKey = false; key = "" } }
                }
                Text("The key goes into the macOS Keychain on this Mac. It never goes into a file or onto GitHub.")
                    .font(.system(size: 9)).opacity(0.6)
            }

            if !status.isEmpty {
                Label(status, systemImage: ok == true ? "checkmark.circle.fill" : ok == false ? "exclamationmark.triangle.fill" : "hourglass")
                    .font(.system(size: 11)).foregroundStyle(ok == true ? Paper.limeEdge : ok == false ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if !embedded { Button("Disconnect") { disconnect() }
                    .help("Remove the key and go back to your Claude plan")
                    .disabled(AIConfig.load().provider == "claude-plan" && !hasKey) }
                Spacer()
                if testing { ProgressView().controlSize(.small) }
                if !embedded { Button("Close") { dismiss() } }
                Button("Connect") { connect() }
                    .buttonStyle(.borderedProminent).tint(Paper.limeEdge)
                    .disabled(testing || !ready)
            }
        }
        .padding(embedded ? 0 : 18)
        .frame(width: embedded ? nil : 480)
        .foregroundStyle(Paper.ink)
        .environment(\.colorScheme, .light)
    }

    private var ready: Bool {
        if cfg.provider == "claude-plan" { return true }
        if cfg.model.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        if (cfg.provider == "custom" || cfg.provider == "local") && cfg.baseURL.isEmpty { return false }
        if cfg.preset.needsKey && key.isEmpty && !hasKey { return false }
        return true
    }

    /// Saves the choice, then sends one small test request. A failed test keeps your settings so you can fix them.
    @MainActor private func connect() {
        cfg.model = cfg.model.trimmingCharacters(in: .whitespaces)
        cfg.baseURL = cfg.baseURL.trimmingCharacters(in: .whitespaces)
        if cfg.provider == "claude-plan" { Keychain.delete(); hasKey = false }
        else if !key.isEmpty { Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines)); hasKey = true; key = "" }
        cfg.tested = nil; cfg.save()
        Privacy.shared.record("AI settings: you pressed Connect. One short test message went to \(cfg.provider).")
        testing = true; ok = nil; status = "Testing the connection…"
        Task.detached {
            let out = Coach.runNode(["deck/ai-test.mjs"], input: nil)
            struct R: Decodable { let ok: Bool; let message: String }
            let r = try? JSONDecoder().decode(R.self, from: Data((out.split(separator: "\n").last.map(String.init) ?? "").utf8))
            await MainActor.run {
                testing = false
                ok = r?.ok ?? false
                cfg.tested = ok; cfg.save()
                status = r?.message ?? "The test did not run. \(out.suffix(160))"
            }
        }
    }
    private func disconnect() {
        Keychain.delete(); hasKey = false; key = ""
        cfg = AIConfig(); cfg.save()
        ok = true; status = "Disconnected. Apply Deck uses your Claude plan again."
    }
}
