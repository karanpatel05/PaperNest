import Foundation

/// Waits until `condition` holds, for up to `timeout` of real time, and says
/// whether it did.
///
/// Bounded by time, not by a number of yields. On a loaded machine (other
/// suites in parallel, load averages over 100) a yield can take a long time
/// to come back, and a wait of "2,000 yields" gave up twice in full runs on
/// 2026-11-23 while the same test passed alone every time.
@MainActor func waitFor(timeout: Duration = .seconds(10), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    var turns = 0
    while clock.now < deadline {
        if condition() { return true }
        turns += 1
        // Mostly yields, so a condition met by the next job is seen at once;
        // now and then a real pause, so a busy main actor is not spun on.
        if turns % 64 == 0 { try? await Task.sleep(for: .milliseconds(1)) } else { await Task.yield() }
    }
    return condition()
}
