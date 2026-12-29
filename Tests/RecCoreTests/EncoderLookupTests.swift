import XCTest
@testable import RecCore

final class EncoderLookupTests: XCTestCase {
    func testAppAndCLIUseBundledExecutableEvenWithCustomNameAndSpaces() throws {
        let mac = URL(fileURLWithPath: "/Applications/My RecRec.app/Contents/MacOS/")
        for name in ["RecRec", "recrec-cli"] {
            let binary = mac.appendingPathComponent(name)
            XCTAssertEqual(Renderer.bundledTool("ffmpeg", executable: binary)?.path, mac.path + "/ffmpeg")
            XCTAssertEqual(Renderer.bundledTool("whisper-cli", executable: binary)?.path, mac.path + "/whisper-cli")
        }
    }

    func testSourceCheckoutAndStandaloneCLIAreNotAppBundles() {
        for path in ["/tmp/debug/RecRec", "/usr/local/bin/recrec-cli", "/tmp/MacOS/recrec-cli"] {
            XCTAssertNil(Renderer.bundledTool("ffmpeg", executable: URL(fileURLWithPath: path)))
        }
    }
}
