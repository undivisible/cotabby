import Foundation

/// File overview:
/// Defines the product-facing engine choices for Cotabby's autocomplete pipeline.
/// This file exists because "which engine is active?" is a domain concept, not a UI-only detail.
///
/// The important architectural distinction is:
/// - a local GGUF file is a model option inside the llama runtime
/// - Apple Intelligence vs. local llama is an engine choice above the runtime layer
enum SuggestionEngineKind: String, CaseIterable, Codable, Equatable, Hashable, Sendable, Identifiable {
    case appleIntelligence
    case llamaOpenSource

    var id: String { rawValue }

    var displayLabel: String {
        switch self {
        case .appleIntelligence:
            return "Apple Intelligence"
        case .llamaOpenSource:
            return "Open Source"
        }
    }

    var supportsLocalModelManagement: Bool {
        switch self {
        case .appleIntelligence:
            return false
        case .llamaOpenSource:
            return true
        }
    }

}

/// A user-authored app blocklist entry.
struct DisabledApplicationRule: Codable, Equatable, Identifiable, Sendable {
    let bundleIdentifier: String
    let displayName: String
    var id: String { bundleIdentifier }
}

/// Per-application model override.
/// Users can choose different models for different apps (e.g., zeta-2 for IDEs, qwen for email).
struct PerAppModelRule: Codable, Equatable, Identifiable, Sendable {
    let bundleIdentifier: String
    let displayName: String
    let modelIdentifier: String
    let engine: SuggestionEngineKind
    var id: String { bundleIdentifier }
}

/// A compact snapshot of the autocomplete settings the coordinator actually needs at generation
/// time. Keeping this as a value type makes change detection simple and deterministic.
struct SuggestionSettingsSnapshot: Equatable, Sendable {
    let isGloballyEnabled: Bool
    let disabledAppBundleIdentifiers: Set<String>
    let selectedEngine: SuggestionEngineKind
    let selectedWordCountPreset: SuggestionWordCountPreset
    let isClipboardContextEnabled: Bool
    let userName: String
    let customRules: [String]
    let responseLanguage: SuggestionLanguage
    let debounceMilliseconds: Int
    let focusPollIntervalMilliseconds: Int
    let isMultiLineEnabled: Bool
    let perAppModelRules: [String: PerAppModelRule]

    /// Returns the engine to use for a given app, respecting per-app overrides.
    func effectiveEngine(for bundleIdentifier: String?) -> SuggestionEngineKind {
        guard let id = bundleIdentifier, let rule = perAppModelRules[id] else {
            return selectedEngine
        }
        return rule.engine
    }

    /// Returns the model override for a given app, if any.
    func effectiveModel(for bundleIdentifier: String?) -> String? {
        guard let id = bundleIdentifier, let rule = perAppModelRules[id] else {
            return nil
        }
        let modelIdentifier = rule.modelIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rule.engine.supportsLocalModelManagement, !modelIdentifier.isEmpty else {
            return nil
        }
        return modelIdentifier
    }
}
