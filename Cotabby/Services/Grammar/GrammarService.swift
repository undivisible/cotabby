import Foundation

struct GrammarCorrection: Equatable, Sendable {
    let original: String; let corrected: String
    let ghostSuggestion: String; let description: String; let confidence: Float

    static func makeSafeCorrection(original: String, corrected: String) -> GrammarCorrection? {
        let normalizedCorrected = corrected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedCorrected.isEmpty,
              normalizedCorrected != original,
              normalizedCorrected.hasPrefix(original)
        else {
            return nil
        }

        let tail = String(normalizedCorrected.dropFirst(original.count))
        guard !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        return GrammarCorrection(
            original: original,
            corrected: normalizedCorrected,
            ghostSuggestion: tail,
            description: "AI grammar correction",
            confidence: 0.88
        )
    }
}

final class GrammarService: GrammarChecking {
    private static let prompt = """
    You are a grammar checker. If the text has grammar, spelling, or punctuation errors,
    output ONLY the corrected text. If correct, output the exact same text. No explanations.
    """

    private static func findModel() -> String? {
        let cache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/cotabby/models")
        for name in ["gemma-4-e2b-it-4bit", "Qwen3.5-0.8B-OptiQ-4bit", "zeta-2-4bit"] {
            let path = cache.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: path.appendingPathComponent("config.json").path) { return path.path }
        }
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: cache.path) else { return nil }
        for item in items {
            let path = cache.appendingPathComponent(item)
            if FileManager.default.fileExists(atPath: path.appendingPathComponent("config.json").path) { return path.path }
        }
        return nil
    }

    func check(_ text: String) async -> GrammarCorrection? {
        guard text.count > 2, text.count < 500, let modelPath = Self.findModel() else { return nil }
        let fullPrompt = "\(Self.prompt)\n\nText: \(text)\n\nCorrected:"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["mlx_lm.generate", "--model", modelPath, "--prompt", fullPrompt, "--max-tokens", "128", "--temp", "0.1"]
        process.qualityOfService = .userInitiated
        let outPipe = Pipe(); let errPipe = Pipe()
        process.standardOutput = outPipe; process.standardError = errPipe

        do {
            try process.run()
            let deadline = Date().addingTimeInterval(8)
            while process.isRunning {
                if Date() > deadline { process.terminate(); return nil }
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: 100_000_000)
            }

            guard process.terminationStatus == 0 else { return nil }
            var output = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if output.hasPrefix(fullPrompt) { output = String(output.dropFirst(fullPrompt.count)) }
            let corrected = output.trimmingCharacters(in: .whitespacesAndNewlines)

            return GrammarCorrection.makeSafeCorrection(original: text, corrected: corrected)
        } catch {
            return nil
        }
    }
}
