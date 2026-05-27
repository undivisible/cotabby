import Combine
import XCTest
@testable import Cotabby

@MainActor
final class PrefixCorrectionCoordinatorTests: XCTestCase {
    func testEngineErrorDoesNotSuppressRetryForSamePrefix() async {
        let focus = TestFocusProvider(snapshot: Self.snapshot(precedingText: "I typed teh sentence"))
        let engine = TestPrefixEngine()
        let writer = PrefixCorrectionWriter(
            suppressionController: InputSuppressionController(),
            postBackspaceEvent: { true },
            postUnicodeStringEvent: { _ in true }
        )
        let coordinator = PrefixCorrectionCoordinator(
            focusModel: focus,
            correctionEngine: engine,
            writer: writer,
            isCorrectionEnabled: { true },
            isAutocompleteBusy: { false },
            settledDuration: 0.01
        )
        let firstCall = expectation(description: "first correction attempt")
        let secondCall = expectation(description: "second correction attempt")
        engine.onCall = { count, _ in
            if count == 1 {
                firstCall.fulfill()
                throw TestError.engineFailure
            }
            if count == 2 {
                secondCall.fulfill()
            }
            return nil
        }

        coordinator.start()
        focus.updateSnapshot(Self.snapshot(precedingText: "I typed teh sentence", focusChangeSequence: 1))
        await fulfillment(of: [firstCall], timeout: 1.0)
        focus.updateSnapshot(Self.snapshot(precedingText: "short", focusChangeSequence: 2))
        try? await Task.sleep(nanoseconds: 40_000_000)
        focus.updateSnapshot(Self.snapshot(precedingText: "I typed teh sentence", focusChangeSequence: 3))
        await fulfillment(of: [secondCall], timeout: 1.0)
        coordinator.stop()

        XCTAssertEqual(engine.callCount, 2)
    }

    func testLiveBundleChangeDropsCorrection() async {
        let focus = TestFocusProvider(snapshot: Self.snapshot(
            bundleIdentifier: "com.example.Source",
            precedingText: "I typed teh sentence"
        ))
        let engine = TestPrefixEngine()
        var backspaceCount = 0
        var unicodeCount = 0
        let writer = PrefixCorrectionWriter(
            suppressionController: InputSuppressionController(),
            postBackspaceEvent: {
                backspaceCount += 1
                return true
            },
            postUnicodeStringEvent: { _ in
                unicodeCount += 1
                return true
            }
        )
        let coordinator = PrefixCorrectionCoordinator(
            focusModel: focus,
            correctionEngine: engine,
            writer: writer,
            isCorrectionEnabled: { true },
            isAutocompleteBusy: { false },
            settledDuration: 0.01
        )
        let correctionApplied = expectation(description: "correction was not applied")
        correctionApplied.isInverted = true
        coordinator.onCorrectionApplied = { _, _ in
            correctionApplied.fulfill()
        }
        engine.onCall = { _, _ in
            focus.snapshot = Self.snapshot(
                bundleIdentifier: "com.example.Other",
                precedingText: "I typed teh sentence",
                focusChangeSequence: 2
            )
            return "I typed the sentence"
        }

        coordinator.start()
        focus.updateSnapshot(Self.snapshot(
            bundleIdentifier: "com.example.Source",
            precedingText: "I typed teh sentence",
            focusChangeSequence: 1
        ))
        await fulfillment(of: [correctionApplied], timeout: 0.3)
        coordinator.stop()

        XCTAssertEqual(backspaceCount, 0)
        XCTAssertEqual(unicodeCount, 0)
    }

    private static func snapshot(
        bundleIdentifier: String = "com.example.Source",
        precedingText: String,
        focusChangeSequence: UInt64 = 1
    ) -> FocusSnapshot {
        let context = CotabbyTestFixtures.focusedInputSnapshot(
            bundleIdentifier: bundleIdentifier,
            precedingText: precedingText,
            focusChangeSequence: focusChangeSequence
        )
        return FocusSnapshot(
            applicationName: context.applicationName,
            bundleIdentifier: bundleIdentifier,
            capability: .supported,
            context: context,
            inspection: nil
        )
    }

    private enum TestError: Error {
        case engineFailure
    }

    private final class TestFocusProvider: SuggestionFocusProviding {
        var snapshot: FocusSnapshot
        private let subject: CurrentValueSubject<FocusSnapshot, Never>

        init(snapshot: FocusSnapshot) {
            self.snapshot = snapshot
            self.subject = CurrentValueSubject(snapshot)
        }

        var snapshotPublisher: AnyPublisher<FocusSnapshot, Never> {
            subject.eraseToAnyPublisher()
        }

        func refreshNow() {}

        func updateSnapshot(_ snapshot: FocusSnapshot) {
            self.snapshot = snapshot
            subject.send(snapshot)
        }
    }

    private final class TestPrefixEngine: PrefixCorrecting {
        var isAvailable = true
        var callCount = 0
        var onCall: ((Int, String) async throws -> String?)?

        func proposeCorrection(for prefix: String) async throws -> String? {
            callCount += 1
            return try await onCall?(callCount, prefix)
        }
    }
}
