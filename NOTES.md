Dec 19 slim simulators • TODO "Why the Mac chokes", Disk, docs/TEST_OVERHAUL §3.1.
Static assessment only, no native commands or tests. Waiting for root's lane after recorder,
with an existing Debug xctestrun. No changes to any existing device, full suite, install, push or merge.

A two-device pool must erase at handover (keyboard state survives shutdown, docs/TESTING).
Erasing resets first-boot work. sim-ship-test.sh already erases full's source, and simlock.sh
already disables media analysis on first boot and strips Dead and coresymbolicationd after
shutdown. Its analysis mark outside data may outlive erase. Do not touch host services,
asset databases or stock devices. Check local simctl options, measure cold and clean warm
clone with only disposable iPad 9s in simlock, including data footprint after a short serial UI
check and shutdown, and verify deletion in both CoreSimulator and XCTestDevices. Prefer
the smallest proven workflow. Full two-clone verification belongs to the next ship.
