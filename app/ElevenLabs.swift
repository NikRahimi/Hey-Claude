import AVFoundation
import SwiftUI

struct ElevenVoice: Decodable, Identifiable {
    let voiceId: String
    let name: String
    let previewUrl: String?
    var id: String { voiceId }
}

/// Lists ElevenLabs voices and plays their samples. The speaking itself is done
/// by hey_claude/elevenlabs.py.
@MainActor
final class ElevenLabs: ObservableObject {
    @Published private(set) var hasKey = APIKey.elevenLabs.exists
    @Published private(set) var voices: [ElevenVoice] = []
    @Published private(set) var isLoading = false
    @Published var problem: String?
    private var player: AVPlayer?

    /// The automated screenshots use a stand-in on this same Mac.
    private var base: String {
        let port = UserDefaults.standard.integer(forKey: "elevenLabsPort")
        return port > 0 ? "http://127.0.0.1:\(port)" : "https://api.elevenlabs.io"
    }

    func saveKey(_ key: String) -> Bool {
        guard APIKey.elevenLabs.save(key) else {
            problem = "That doesn't look like an ElevenLabs key. They start with sk_."
            return false
        }
        problem = nil
        hasKey = true
        return true
    }

    func removeKey() {
        APIKey.elevenLabs.remove()
        hasKey = false
        voices = []
        problem = nil
    }

    func load() async {
        guard hasKey, !isLoading, let url = URL(string: base + "/v2/voices?page_size=100&sort=name")
        else { return }
        isLoading = true
        defer { isLoading = false }
        guard let key = await Task.detached(operation: { APIKey.elevenLabs.read() }).value else {
            hasKey = false
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                let body = String(decoding: data, as: UTF8.self)
                problem = body.contains("missing_permissions")
                    ? "The key needs access to Text to Speech, and read access to Voices."
                    : status == 401 ? "ElevenLabs didn't accept this key. Remove it and try another."
                    : "ElevenLabs returned error \(status)."
                return
            }
            struct List: Decodable { let voices: [ElevenVoice] }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let list = try decoder.decode(List.self, from: data)
            withAnimation(.bouncy) { voices = list.voices }
            problem = list.voices.isEmpty ? "This ElevenLabs account has no voices." : nil
        } catch {
            problem = "Couldn't reach ElevenLabs."
        }
    }

    /// Plays the voice's ready-made sample, which costs no credits.
    func preview(_ id: String) {
        guard let link = voices.first(where: { $0.id == id })?.previewUrl,
              let url = URL(string: link), url.scheme == "https" else { return }
        player = AVPlayer(url: url)
        player?.play()
    }

    func hasSample(_ id: String) -> Bool {
        voices.first { $0.id == id }?.previewUrl != nil
    }
}

/// The part of the Voice tab for ElevenLabs.
struct ElevenLabsOptions: View {
    @EnvironmentObject var engine: Engine
    @StateObject private var eleven = ElevenLabs()
    @State private var key = ""

    var body: some View {
        Group {
            if eleven.hasKey {
                Row(label: "Voice") {
                    if eleven.voices.isEmpty {
                        if eleven.isLoading {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Try again") { Task { await load() } }.glassButton()
                        }
                    } else {
                        Picker("Voice", selection: $engine.settings.elevenVoice) {
                            ForEach(eleven.voices) { Text($0.name).tag($0.id) }
                        }
                        .frame(maxWidth: 300, alignment: .trailing)
                        .onChange(of: engine.settings.elevenVoice) { _, id in eleven.preview(id) }
                    }
                }
                HStack {
                    Button("Play sample") { eleven.preview(engine.settings.elevenVoice) }
                        .glassButton()
                        .disabled(!eleven.hasSample(engine.settings.elevenVoice))
                    Spacer()
                    Button("Remove key", role: .destructive) {
                        eleven.removeKey()
                        engine.restart()
                    }
                    .glassButton()
                }
            } else {
                HStack {
                    SecureField("ElevenLabs key", text: $key, prompt: Text("sk_…"))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(save)
                    Button("Save", action: save).disabled(key.isEmpty).glassButton()
                }
                Link("Get a key", destination:
                    URL(string: "https://elevenlabs.io/app/settings/api-keys")!)
            }
            if let problem = eleven.problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.callout)
            }
        }
        .task { await load() }
    }

    private func save() {
        guard eleven.saveKey(key.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        key = ""
        engine.restart()
        Task { await load() }
    }

    private func load() async {
        await eleven.load()
        // Start with a voice that works, if none is picked or it's gone.
        if let first = eleven.voices.first,
           !eleven.voices.contains(where: { $0.id == engine.settings.elevenVoice }) {
            engine.settings.elevenVoice = first.id
        }
    }
}
