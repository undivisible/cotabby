import Foundation
import Combine

struct AppCustomization: Codable, Equatable {
    let appName: String
    let bundleIdentifier: String
    var clipboardSamples: [String] = []
    var lastPatternSummary: String?
    var lastUsed: Date = Date()
    var usageCount: Int = 0
}

/// AI-powered per-application customization service.
///
/// Sends clipboard content through the inference engine to learn per-app
/// patterns and generate contextual prompt snippets. No hardcoded rules —
/// all pattern detection is done by the model.
@MainActor
final class AppCustomizationService: ObservableObject {
    @Published var customizations: [String: AppCustomization] = [:]

    private let storageKey = "cotabby.appCustomizations"
    private let maxSamples = 10

    init() { load() }

    func recordClipboard(content: String, bundleIdentifier: String, appName: String) {
        guard !content.isEmpty, content.count > 3 else { return }

        var c = customizations[bundleIdentifier] ?? AppCustomization(appName: appName, bundleIdentifier: bundleIdentifier)

        if !c.clipboardSamples.contains(content) {
            c.clipboardSamples.append(content)
            if c.clipboardSamples.count > maxSamples { c.clipboardSamples.removeFirst() }
        }

        c.lastUsed = Date()
        c.usageCount += 1
        customizations[bundleIdentifier] = c
        save()

        Task { await analyzePatterns(for: bundleIdentifier) }
    }

    func promptSnippet(for bundleIdentifier: String) -> String? {
        guard let c = customizations[bundleIdentifier], c.usageCount >= 3 else { return nil }
        if let summary = c.lastPatternSummary { return "[\(c.appName): \(summary)]" }
        return "[App: \(c.appName). Usage: \(c.usageCount)x]"
    }

    func reset(bundleIdentifier: String? = nil) {
        if let id = bundleIdentifier { customizations.removeValue(forKey: id) }
        else { customizations.removeAll() }
        save()
    }

    private static func findModel() -> String? {
        let cache = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/cotabby/models")
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: cache.path) else { return nil }
        for item in contents where item.hasSuffix(".cfg") {
            let modelPath = cache.appendingPathComponent(item).deletingPathExtension().path
            return modelPath
        }
        return nil
    }

    private func analyzePatterns(for bundleIdentifier: String) async {
        guard let c = customizations[bundleIdentifier], c.clipboardSamples.count >= 3 else { return }
        guard let modelPath = Self.findModel() else { return }

        let samples = c.clipboardSamples.suffix(3).joined(separator: "\n---\n")
        let snippet = String(samples.prefix(600))

        let prompt = """
        Analyze these clipboard entries from the app '\(c.appName)'.
        Describe the content type and usage pattern in ONE short sentence (max 15 words).
        Examples: "Code snippets, mostly Rust functions" or "URLs from GitHub repos" or "Email drafts and replies".

        Entries:
        \(snippet)

        Pattern:
        """

        do {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [
                "mlx_lm.generate", "--model", modelPath,
                "--prompt", prompt, "--max-tokens", "24", "--temp", "0.3"
            ]
            process.qualityOfService = .userInitiated

            let stdoutPipe = Pipe()
            process.standardOutput = stdoutPipe
            let stderrPipe = Pipe()
            process.standardError = stderrPipe

            try process.run()

            let workItem = DispatchWorkItem {
                process.terminate()
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: workItem)

            while process.isRunning {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            workItem.cancel()

            let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            var output = String(data: data, encoding: .utf8) ?? ""
            if output.hasPrefix(prompt) { output = String(output.dropFirst(prompt.count)) }

            let summary = output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !summary.isEmpty else { return }

            var updated = c
            updated.lastPatternSummary = summary
            customizations[bundleIdentifier] = updated
            save()
        } catch {}
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: AppCustomization].self, from: data)
        else { return }
        customizations = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(customizations) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
