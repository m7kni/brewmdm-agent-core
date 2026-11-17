#if os(macOS)
import XCTest

final class DarwinGateFailureTests: XCTestCase {
    func testIntentionalDarwinFailure() {
        XCTFail("Intentional Darwin failure for CI aggregate proof")
    }
}
#endif
