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

/// One of the three takes ElevenLabs offers when it changes a voice.
struct VoiceTake: Decodable, Identifiable {
    let generatedVoiceId: String
    let audioBase64: Data
    var id: String { generatedVoiceId }

    enum CodingKeys: String, CodingKey {
        case generatedVoiceId = "generated_voice_id"
        case audioBase64 = "audio_base_64"
    }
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
    /// Takes of the voice with a British accent, to choose from.
    @Published private(set) var takes: [VoiceTake] = []
    @Published private(set) var isRemixing = false
    private var player: AVPlayer?
    private var takePlayer: AVAudioPlayer?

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
        guard hasKey, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        guard let data = await request(
            "/v2/voices?page_size=100&sort=name", permission: "read access to Voices")
        else { return }
        do {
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
            problem = "ElevenLabs sent an answer this app doesn't understand."
        }
    }

    /// Asks for three takes of a voice with a light British accent.
    func addAccent(to id: String) async {
        guard !isRemixing else { return }
        isRemixing = true
        takes = []
        defer { isRemixing = false }
        let body: [String: Any] = [
            "voice_description": "The same voice with a light, natural British accent. Warm, "
                + "relaxed and conversational.",
            "text": "Hey! It's thirty-eight degrees and clear right now. You'll want a coat "
                + "tonight, though. It drops below freezing after ten.",
        ]
        guard let data = await request("/v1/text-to-voice/\(id)/remix", body: body,
                                       permission: "write access to Voices") else { return }
        struct Answer: Decodable { let previews: [VoiceTake] }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            problem = "ElevenLabs sent an answer this app doesn't understand."
            return
        }
        withAnimation(.bouncy) { takes = answer.previews }
        if let first = takes.first { play(first) }
    }

    func play(_ take: VoiceTake) {
        player?.pause()
        takePlayer = try? AVAudioPlayer(data: take.audioBase64)
        takePlayer?.play()
    }

    /// Saves a take in the user's account, and returns its voice id.
    func keep(_ take: VoiceTake, from name: String) async -> String? {
        let body: [String: Any] = [
            "voice_name": "\(name) (British)",
            "voice_description": "\(name) with a light, natural British accent. Made by Hey Claude.",
            "generated_voice_id": take.id,
        ]
        guard let data = await request("/v1/text-to-voice", body: body,
                                       permission: "write access to Voices") else { return nil }
        struct Saved: Decodable { let voice_id: String }
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return nil }
        dropTakes()
        await load()
        return saved.voice_id
    }

    func dropTakes() {
        takePlayer?.stop()
        withAnimation(.bouncy) { takes = [] }
    }

    /// Returns the answer, or nil after putting the reason in `problem`.
    private func request(
        _ path: String, body: [String: Any]? = nil, permission: String
    ) async -> Data? {
        guard let url = URL(string: base + path),
              let key = await Task.detached(operation: { APIKey.elevenLabs.read() }).value
        else {
            problem = "Couldn't read the key. Remove it and add it again."
            return nil
        }
        var request = URLRequest(url: url, timeoutInterval: body == nil ? 15 : 90)
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request) else {
            problem = "Couldn't reach ElevenLabs."
            return nil
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 200 else {
            problem = nil
            return data
        }
        let reason = String(decoding: data, as: UTF8.self)
        problem = reason.contains("missing_permissions")
            ? "This key needs \(permission) and access to Text to Speech."
            : reason.contains("quota") ? "Your ElevenLabs account is out of credits."
            : status == 401 ? "ElevenLabs didn't accept this key. Remove it and try another."
            : status == 402 ? "ElevenLabs needs a paid plan for this."
            : "ElevenLabs returned error \(status)."
        return nil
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
                accent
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
        .task {
            await eleven.load()
            // Used by the automated checks, which can't click.
            if UserDefaults.standard.bool(forKey: "remix"), let voice = suggested {
                await eleven.addAccent(to: voice.id)
                try? await Task.sleep(for: .seconds(4))
                if let take = eleven.takes.first { await use(take, "Caleb") }
            }
        }
    }

    private var suggested: ElevenVoice? {
        ElevenVoice.suggested.first { $0.id == engine.settings.elevenVoice }
    }

    @ViewBuilder private var accent: some View {
        if let voice = suggested {
            let name = String(voice.name.prefix { $0 != " " })
            if eleven.takes.isEmpty {
                Row(label: "British accent") {
                    if eleven.isRemixing {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Try it on \(name)") {
                            Task { await eleven.addAccent(to: voice.id) }
                        }
                        .glassButton()
                    }
                }
            } else {
                ForEach(Array(eleven.takes.enumerated()), id: \.element.id) { index, take in
                    Row(label: "British \(name) \(index + 1)") {
                        HStack {
                            Button("Play") { eleven.play(take) }.glassButton()
                            Button("Use this") { Task { await use(take, name) } }
                                .glassButton(prominent: true)
                        }
                    }
                }
                Button("Cancel") { eleven.dropTakes() }.glassButton()
            }
        }
    }

    private func use(_ take: VoiceTake, _ name: String) async {
        if let id = await eleven.keep(take, from: name) { engine.settings.elevenVoice = id }
    }

    private func save() {
        guard eleven.saveKey(key.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        key = ""
        engine.restart()
        Task { await eleven.load() }
    }
}
