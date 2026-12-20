import XCTest

@testable import TonoTap

/// Runs every model of every provider through the app's own transcribers on
/// the same recordings, so the quality ratings in `ModelCatalog` come from one
/// fair test. Writes one JSON line per (model, clip) to TONOTAP_BENCHMARK_OUT.
/// Opt-in and slow; keys come from env (`TONOTAP_KEY_<keychain account>`):
///   TONOTAP_BENCHMARK=1 TONOTAP_BENCHMARK_CLIPS=a.wav,b.wav TONOTAP_BENCHMARK_OUT=out.jsonl \
///   TONOTAP_KEY_api_key=... AZURE_OPENAI_ENDPOINT=... swift test --filter ModelBenchmarkTests
final class ModelBenchmarkTests: XCTestCase {
    func testBenchmarkEveryModel() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["TONOTAP_BENCHMARK"] == "1", "Set TONOTAP_BENCHMARK=1 to run")
        let clips = try XCTUnwrap(env["TONOTAP_BENCHMARK_CLIPS"]).split(separator: ",").map(String.init)
        let outURL = URL(fileURLWithPath: try XCTUnwrap(env["TONOTAP_BENCHMARK_OUT"]))
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        let out = try FileHandle(forWritingTo: outURL)
        defer { try? out.close() }

        let settings = AppSettings()
        let prompt = settings.effectivePrompt(userPrompt: "", language: "ar")
        let descriptors = await MainActor.run { ProviderRegistry.shared.all }
        let only = env["TONOTAP_BENCHMARK_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }

        for descriptor in descriptors where only?.contains(descriptor.id) ?? true {
            let language =
                env["TONOTAP_BENCHMARK_LANG_\(descriptor.id)"]
                ?? DictationPipeline.adaptLanguage("ar", forProvider: descriptor.id)
            for model in descriptor.availableModels {
                guard let transcriber = await makeTranscriber(descriptor, model: model, env: env, prompt: prompt) else {
                    continue
                }
                for clip in clips {
                    let audio = try Data(contentsOf: URL(fileURLWithPath: clip))
                    let started = Date()
                    var record: [String: Any] = [
                        "provider": descriptor.id, "model": model,
                        "clip": (clip as NSString).lastPathComponent,
                    ]
                    do {
                        let result = try await transcriber.transcribe(audioData: audio, model: model, language: language)
                        record["text"] = result.text
                    } catch TranscriptionError.serverError(let status, let message) {
                        record["error"] = "HTTP \(status): \(message.prefix(200))"
                    } catch {
                        record["error"] = error.localizedDescription
                    }
                    record["seconds"] = Date().timeIntervalSince(started)
                    let line = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
                    out.write(line)
                    out.write(Data("\n".utf8))
                    print("BENCH \(descriptor.id) \(model) \(record["text"] ?? record["error"] ?? "")")
                }
            }
        }
    }

    /// Same construction as the app, including the built-in Arabic prompt.
    private func makeTranscriber(
        _ d: ProviderDescriptor, model: String, env: [String: String],
        prompt: String
    ) async -> (any TranscriptionProvider)? {
        if d.id == "local-whisper" {
            guard let path = await MainActor.run(body: { WhisperModelManager.downloadedModelPath(for: model) }) else {
                return nil
            }
            let local = WhisperKitTranscriber(modelPath: path)
            local.initialPrompt = prompt
            return local
        }
        guard let key = env["TONOTAP_KEY_\(d.keychainAccount)"], !key.isEmpty else { return nil }
        var options: [String: String] = [:]
        if d.id == "azure-openai" { options["endpoint"] = env["AZURE_OPENAI_ENDPOINT"] }
        if d.id == "azure-speech" { options["endpoint"] = env["AZURE_SPEECH_ENDPOINT"] }
        let transcriber = d.makeTranscriber(key, "", "", options)
        if var groq = transcriber as? GroqTranscriber {
            groq.initialPrompt = prompt
            return groq
        }
        if var openAI = transcriber as? OpenAITranscriber {
            openAI.initialPrompt = prompt
            return openAI
        }
        return transcriber
    }
}
