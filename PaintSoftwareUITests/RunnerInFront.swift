import XCTest
import UIKit

/// **On a device, a logic test runs in the foreground, where the app runs** — the bundle's principal class
/// (`NSPrincipalClass`), so it covers every class without a line in any of them.
///
/// A logic test runs inside the test runner, which sits behind the home screen unless something brings it
/// forward. iOS kills a background process that holds a core past its CPU limit (`cpu_resource_fatal`; the iPad 9
/// reported "48 seconds cpu time over 51 seconds, exceeding limit of 80% cpu over 60 seconds", Dec 7): four
/// `LiquifyGrabLogicTests` that check the GPU against the CPU reference were killed mid-run in Debug, though nothing
/// was wrong. The artist's app is frontmost while he works, where that limit does not kill — so a test of product
/// code is run where the product runs. UI tests launch their own app and are left alone; a simulator has no such
/// limit.
@objc(PaintRunnerInFront)
final class RunnerInFront: NSObject, XCTestObservation {
    override init() {
        super.init()
        XCTestObservationCenter.shared.addTestObserver(self)
    }

    func testCaseWillStart(_ testCase: XCTestCase) {
        #if !targetEnvironment(simulator)
        guard !(testCase is PaintUITestCase), let runner = Bundle.main.bundleIdentifier else { return }
        let inFront = MainActor.assumeIsolated { UIApplication.shared.applicationState == .active }
        if !inFront { XCUIApplication(bundleIdentifier: runner).activate() }
        #endif
    }
}
