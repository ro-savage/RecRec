import AppKit
import ScreenCaptureKit
import XCTest
@testable import RecRec

/// Use an empty filter with a synthetic content rect. No device access, window
/// enumeration, screenshot or presentation of the real picker is needed.
private final class TestSelection: SCContentFilter {
    override var contentRect: CGRect { CGRect(x: -1440, y: 0, width: 1440, height: 900) }
    override var includedDisplays: [SCDisplay] { [] }
    override var includedWindows: [SCWindow] { [] }
}

final class SourcePickerTests: XCTestCase {
    @MainActor func testRestrictsChoiceToRequestedKindAndExcludesRecRec() async {
        let display = SourcePicker.configuration(window: false, bundleID: "local.recrec.studio")
        XCTAssertEqual(display.allowedPickerModes, .singleDisplay)
        XCTAssertEqual(display.excludedBundleIDs, ["local.recrec.studio"])
        XCTAssertFalse(display.allowsChangingSelectedContent)
        let window = SourcePicker.configuration(window: true, bundleID: "local.recrec.studio")
        XCTAssertEqual(window.allowedPickerModes, .singleWindow)
        XCTAssertEqual(window.excludedBundleIDs, ["local.recrec.studio"])
        XCTAssertFalse(window.allowsChangingSelectedContent)
    }

    @MainActor func testUsesTheAuthorizedFilterWithoutRebuildingIt() async throws {
        let filter = TestSelection()
        let picked = expectation(description: "received picker result")
        var result: Result<CaptureSource?, Error>?
        let picker = SourcePicker(window: false) { result = $0; picked.fulfill() }
        picker.contentSharingPicker(.shared, didUpdateWith: filter, for: nil)
        await fulfillment(of: [picked], timeout: 2)
        let source = try XCTUnwrap(result?.get())
        XCTAssertTrue(source.filter === filter)
        XCTAssertEqual(source.frame, filter.contentRect)
        XCTAssertFalse(source.isWindow)
    }

    @MainActor func testCancelAndFailureDoNotLeaveAStaleSelection() async throws {
        let done = expectation(description: "cancel and error")
        done.expectedFulfillmentCount = 2
        var outcomes = [Result<CaptureSource?, Error>]()
        let collect: SourcePicker.Completion = { outcomes.append($0); done.fulfill() }
        let first = SourcePicker(window: true, completion: collect)
        first.contentSharingPicker(.shared, didCancelFor: nil)
        first.contentSharingPicker(.shared, didUpdateWith: TestSelection(), for: nil)
        let second = SourcePicker(window: false, completion: collect)
        second.contentSharingPickerStartDidFailWithError(CaptureFailure("Unavailable"))
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(outcomes.count, 2)
        XCTAssertNil(try outcomes.first?.get())
        XCTAssertThrowsError(try outcomes.last?.get())
    }
}
