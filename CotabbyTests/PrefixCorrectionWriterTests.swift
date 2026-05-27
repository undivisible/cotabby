import XCTest
@testable import Cotabby

@MainActor
final class PrefixCorrectionWriterTests: XCTestCase {
    func testFailedBackspaceClearsSuppressionBudget() {
        let suppression = InputSuppressionController()
        let writer = PrefixCorrectionWriter(
            suppressionController: suppression,
            postBackspaceEvent: { false },
            postUnicodeStringEvent: { _ in true }
        )

        XCTAssertFalse(writer.replacePrefix(originalLength: 3, with: "fixed"))
        XCTAssertFalse(suppression.consumeIfNeeded())
    }

    func testFailedUnicodeWriteClearsSuppressionBudget() {
        let suppression = InputSuppressionController()
        let writer = PrefixCorrectionWriter(
            suppressionController: suppression,
            postBackspaceEvent: { true },
            postUnicodeStringEvent: { _ in false }
        )

        XCTAssertFalse(writer.replacePrefix(originalLength: 2, with: "fixed"))
        XCTAssertFalse(suppression.consumeIfNeeded())
    }

    func testSuccessfulWriteArmsExpectedSuppressionBudget() {
        let suppression = InputSuppressionController()
        let writer = PrefixCorrectionWriter(
            suppressionController: suppression,
            postBackspaceEvent: { true },
            postUnicodeStringEvent: { _ in true }
        )

        XCTAssertTrue(writer.replacePrefix(originalLength: 2, with: "fixed"))
        XCTAssertTrue(suppression.consumeIfNeeded())
        XCTAssertTrue(suppression.consumeIfNeeded())
        XCTAssertTrue(suppression.consumeIfNeeded())
        XCTAssertFalse(suppression.consumeIfNeeded())
    }
}
