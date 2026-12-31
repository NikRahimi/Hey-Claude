import AVFoundation
import SwiftUI

struct ElevenVoice: Decodable, Identifiable {
    let voiceId: String
    let name: String
    let previewUrl: String?
    var category: String?
    var id: String { voiceId }

    /// Warm, relaxed voices from ElevenLabs' permanent collection. They need a paid plan.
    static let suggested = [
        ElevenVoice(voiceId: "AaOhDHYJ1XLZk74lXhdE", name: "Caleb - Down-to-earth, warm",
                    previewUrl: samples + "AaOhDHYJ1XLZk74lXhdE/09516965-289e-4f78-9e36-569a22477d09.mp3"),
        ElevenVoice(voiceId: "OZ0L6eISlOejga3XjDFt", name: "Talia - Soft, caring",
                    previewUrl: samples + "OZ0L6eISlOejga3XjDFt/feNpPK3UmI71iHFkml8g.mp3"),
        ElevenVoice(voiceId: "7QN34D2r3hCNwbOYIeK0", name: "Warren - Smooth, laid-back",
                    previewUrl: samples + "7QN34D2r3hCNwbOYIeK0/63ac2ee7-8046-4b2f-bb6f-7c65437b7d9d.mp3"),
        ElevenVoice(voiceId: "QtY3JBOUKEB5xzrRfOKc", name: "Maisie - Bright, friendly",
                    previewUrl: samples + "QtY3JBOUKEB5xzrRfOKc/sxNrxFKYQqJM2twaupIl.mp3")
    ]
    private static let samples =
        "https://storage.googleapis.com/eleven-public-prod/database/workspace/1da06ea679a54975ad96a2221fe6530d/voices/"
}

/// Lists ElevenLabs voices and plays their samples. The speaking itself is done
/// by hey_claude/elevenlabs.py. Made at launch, not by a view: checking the Keychain
/// waits for another program, which crashes SwiftUI in the middle of drawing.
@MainActor
final class ElevenLabs: ObservableObject {
    @Published private(set) var hasKey = APIKey.elevenLabs.exists
    /// Voices saved in the user's own account.
    @Published private(set) var voices: [ElevenVoice] = []
    var all: [ElevenVoice] { ElevenVoice.suggested + voices }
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
            let known = Set(ElevenVoice.suggested.map(\.id))
            withAnimation(.bouncy) {
                // ElevenLabs switched its old "premade" voices off at the end of 2026.
                voices = list.voices.filter { $0.category != "premade" && !known.contains($0.id) }
            }
            problem = nil
        } catch {
            problem = "Couldn't reach ElevenLabs."
        }
    }

    /// Plays the voice's ready-made sample, which costs no credits.
    func preview(_ id: String) {
        guard let link = all.first(where: { $0.id == id })?.previewUrl,
              let url = URL(string: link), url.scheme == "https" else { return }
        player = AVPlayer(url: url)
        player?.play()
    }

    func hasSample(_ id: String) -> Bool {
        all.first { $0.id == id }?.previewUrl != nil
    }
}

/// The part of the Voice tab for ElevenLabs.
struct ElevenLabsOptions: View {
    @EnvironmentObject var engine: Engine
    @EnvironmentObject var eleven: ElevenLabs
    @State private var key = ""

    var body: some View {
        Group {
            if eleven.hasKey {
                Row(label: "Voice") {
                    Picker("Voice", selection: $engine.settings.elevenVoice) {
                        Section("Suggested") {
                            ForEach(ElevenVoice.suggested) { Text($0.name).tag($0.id) }
                        }
                        if !eleven.voices.isEmpty {
                            Section("From your account") {
                                ForEach(eleven.voices) { Text($0.name).tag($0.id) }
                            }
                        }
                    }
                    .frame(maxWidth: 300, alignment: .trailing)
                    .onChange(of: engine.settings.elevenVoice) { _, id in eleven.preview(id) }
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
        .task { await eleven.load() }
    }

    private func save() {
        guard eleven.saveKey(key.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        key = ""
        engine.restart()
        Task { await eleven.load() }
    }
}
