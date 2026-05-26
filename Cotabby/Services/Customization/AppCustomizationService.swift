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
final class AppCustomizationService: ObservableObject, AppCustomizationProviding {
    @Published var customizations: [String: AppCustomization] = [:]

    private let userDefaults: UserDefaults
    private let storageKey: String
    private let maxSamples = 10
    private let maxSampleCharacters = 500
    private let maxPromptSnippetCharacters = 500

    init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = "cotabby.appCustomizations"
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        load()
    }

    func recordClipboard(content: String, bundleIdentifier: String, appName: String) {
        let sanitizedContent = PromptContextSanitizer.sanitize(
            content,
            maxCharacters: maxSampleCharacters
        )
        guard !sanitizedContent.isEmpty, sanitizedContent.count > 3 else { return }

        var customization = customizations[bundleIdentifier] ?? AppCustomization(appName: appName, bundleIdentifier: bundleIdentifier)

        if !customization.clipboardSamples.contains(sanitizedContent) {
            customization.clipboardSamples.append(sanitizedContent)
            if customization.clipboardSamples.count > maxSamples { customization.clipboardSamples.removeFirst() }
        }

        customization.lastUsed = Date()
        customization.usageCount += 1
        customizations[bundleIdentifier] = customization
        save()

        Task { await analyzePatterns(for: bundleIdentifier) }
    }

    func promptSnippet(for bundleIdentifier: String) -> String? {
        guard let customization = customizations[bundleIdentifier], customization.usageCount >= 3 else { return nil }
        if let summary = customization.lastPatternSummary {
            let sanitizedSummary = PromptContextSanitizer.sanitize(
                summary,
                maxCharacters: maxPromptSnippetCharacters
            )
            if !sanitizedSummary.isEmpty {
                return "[\(customization.appName): \(sanitizedSummary)]"
            }
        }

        let recentSamples = customization.clipboardSamples.suffix(3).reversed().joined(separator: "\n")
        let snippet = PromptContextSanitizer.sanitize(
            recentSamples,
            maxCharacters: maxPromptSnippetCharacters
        )
        guard !snippet.isEmpty else { return nil }
        return "[\(customization.appName) recent clipboard: \(snippet)]"
    }

    func reset(bundleIdentifier: String? = nil) {
        if let id = bundleIdentifier { customizations.removeValue(forKey: id) } else { customizations.removeAll() }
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
        guard let customization = customizations[bundleIdentifier], customization.clipboardSamples.count >= 3 else { return }
        guard let modelPath = Self.findModel() else { return }

        let samples = customization.clipboardSamples.suffix(3).joined(separator: "\n---\n")
        let snippet = String(samples.prefix(600))

        let prompt = """
        Analyze these clipboard entries from the app '\(customization.appName)'.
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

            var updated = customization
            updated.lastPatternSummary = summary
            customizations[bundleIdentifier] = updated
            save()
        } catch {}
    }

    private func load() {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: AppCustomization].self, from: data)
        else { return }
        customizations = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(customizations) else { return }
        userDefaults.set(data, forKey: storageKey)
    }
}
