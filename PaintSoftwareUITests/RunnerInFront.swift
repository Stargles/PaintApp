import XCTest
import UIKit
import ObjectiveC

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
        Self.launchTheAppOnTheDeviceIfAsked()
    }

    /// **On the owner's iPad, a UI test's app is launched by the iPad, not by Xcode** — only when `tools/ipad-test.sh`
    /// asks (`TEST_RUNNER_PAINT_PLATFORM_LAUNCH=1` reaches the runner as `PAINT_PLATFORM_LAUNCH`). MEASURED Dec 7
    /// (Xcode 26.6, the iPad on iOS 27.2.1, which Xcode has no device support for): `XCUIApplication.launch()` asks
    /// Xcode to launch the app (CoreDevice's launch action), which fails 0.2 s later with CoreDeviceError 10004, *"The
    /// process identifier of the launched application could not be determined"* — while the same app launches from
    /// `devicectl` with the same arguments and environment. XCTest's other launcher (the one it uses for an app it
    /// has no path for: the iPad's own, through testmanagerd) is pointed at instead. Private XCTest API, so it is
    /// looked up and skipped, with a line in the log, if this Xcode does not have it; the script installs the app,
    /// because Xcode no longer does so at launch.
    private static func launchTheAppOnTheDeviceIfAsked() {
        #if !targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["PAINT_PLATFORM_LAUNCH"] == "1" else { return }
        guard let impl = NSClassFromString("XCUIApplicationImpl"),
              let viaXcode = class_getInstanceMethod(impl, NSSelectorFromString("_launchUsingXcodeWithArguments:environment:launchURL:")),
              let viaDevice = class_getInstanceMethod(impl, NSSelectorFromString("_launchUsingPlatformWithArguments:environment:launchURL:")),
              String(cString: method_getTypeEncoding(viaXcode)!) == String(cString: method_getTypeEncoding(viaDevice)!)
        else {
            print("RunnerInFront: PAINT_PLATFORM_LAUNCH asked, but this XCTest has no platform launcher to point at")
            return
        }
        method_setImplementation(viaXcode, method_getImplementation(viaDevice))
        print("RunnerInFront: UI tests launch their app through the device's launcher, not Xcode")
        #endif
    }

    func testCaseWillStart(_ testCase: XCTestCase) {
        #if !targetEnvironment(simulator)
        guard !(testCase is PaintUITestCase), let runner = Bundle.main.bundleIdentifier else { return }
        let inFront = MainActor.assumeIsolated { UIApplication.shared.applicationState == .active }
        if !inFront { XCUIApplication(bundleIdentifier: runner).activate() }
        #endif
    }
}
