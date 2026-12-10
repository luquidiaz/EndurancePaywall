import Foundation
import SwiftUI
import Testing
@testable import EndurancePaywall

/// Records the waits the timer asks for, without waiting.
final class RecordingSleep: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Duration] = []
    private let error: (any Error)?

    init(throwing error: (any Error)? = nil) {
        self.error = error
    }

    var calls: [Duration] {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    var sleep: @Sendable (Duration) async throws -> Void {
        { [self] duration in
            record(duration)
            if let error { throw error }
        }
    }

    private func record(_ duration: Duration) {
        lock.lock(); defer { lock.unlock() }
        stored.append(duration)
    }
}

@Suite("Close button delay")
struct CloseButtonTests {

    @Test func standardDelayIsEightSeconds() {
        #expect(EndurancePaywallConfiguration.defaultCloseButtonDelay == 8)
        #expect(EndurancePaywallConfiguration(apiKey: nil, entitlementId: "premium").closeButtonDelay == 8)
        #expect(EndurancePaywallConfiguration(apiKey: nil, entitlementId: "premium", closeButtonDelay: 2).closeButtonDelay == 2)
    }

    @MainActor
    @Test func configureClosureVariantPassesTheDelay() {
        EndurancePaywall.configure(apiKey: nil, entitlementId: "premium", premiumCache: nil, closeButtonDelay: 3) { _ in }
        #expect(EndurancePaywall.configuration.closeButtonDelay == 3)
        EndurancePaywall.configure(apiKey: nil, entitlementId: "premium", premiumCache: nil) { _ in }
        #expect(EndurancePaywall.configuration.closeButtonDelay == 8)
    }

    @Test func waitsTheConfiguredDelayThenShows() async {
        let recorder = RecordingSleep()
        let timer = PaywallCloseButtonTimer(delay: 8, sleep: recorder.sleep)
        #expect(!timer.isVisibleImmediately)
        #expect(await timer.waitUntilVisible())
        #expect(recorder.calls == [.seconds(8)])
    }

    @Test func fractionalDelayKeepsMilliseconds() async {
        let recorder = RecordingSleep()
        #expect(await PaywallCloseButtonTimer(delay: 0.25, sleep: recorder.sleep).waitUntilVisible())
        #expect(recorder.calls == [.milliseconds(250)])
    }

    @Test(arguments: [0, -1, .nan, .infinity] as [TimeInterval])
    func zeroOrInvalidDelayShowsImmediately(delay: TimeInterval) async {
        let recorder = RecordingSleep()
        let timer = PaywallCloseButtonTimer(delay: delay, sleep: recorder.sleep)
        #expect(timer.delay == 0)
        #expect(timer.isVisibleImmediately)
        #expect(await timer.waitUntilVisible())
        #expect(recorder.calls.isEmpty)
    }

    @Test func cancelledWaitKeepsTheXHidden() async {
        let recorder = RecordingSleep(throwing: CancellationError())
        #expect(!(await PaywallCloseButtonTimer(delay: 8, sleep: recorder.sleep).waitUntilVisible()))
    }

    @Test func paywallLeavingBeforeTheDelayKeepsTheXHidden() async {
        let timer = PaywallCloseButtonTimer(delay: 8, sleep: { _ in
            // The real sleep returns early by throwing; a sleep that returns
            // normally on a cancelled task must not show the X either.
            withUnsafeCurrentTask { $0?.cancel() }
        })
        #expect(!(await timer.waitUntilVisible()))
    }

    @Test func realClockWaitsAtLeastTheDelay() async {
        let start = ContinuousClock.now
        #expect(await PaywallCloseButtonTimer(delay: 0.2).waitUntilVisible())
        #expect(ContinuousClock.now - start >= .milliseconds(200))
    }

    @Test func timingResolvesAgainstTheConfiguredDelay() {
        #expect(PaywallCloseButtonTiming.configured.delay(configured: 8) == 8)
        #expect(PaywallCloseButtonTiming.configured.delay(configured: 3) == 3)
        #expect(PaywallCloseButtonTiming.immediate.delay(configured: 8) == 0)
        #expect(PaywallCloseButtonTiming.delayed(2).delay(configured: 8) == 2)
        #expect(PaywallCloseButtonTiming.delayed(2).delay(configured: 0) == 2)
    }

    @Test func requestDefaultsToTheConfiguredTiming() {
        #expect(PaywallRequest(source: "x").closeButton == .configured)
        #expect(PaywallRequest(source: "x", closeButton: .immediate).closeButton == .immediate)
    }

    @MainActor
    @Test func presentationTimingOverridesTheConfiguredDelay() {
        EndurancePaywall.configure(apiKey: nil, entitlementId: "premium", premiumCache: nil, closeButtonDelay: 8) { _ in }
        defer { EndurancePaywall.configure(apiKey: nil, entitlementId: "premium", premiumCache: nil) { _ in } }
        // `EndurancePaywallView` shows the X from the first frame only when its timer has no delay.
        func visibleImmediately(_ timing: PaywallCloseButtonTiming) -> Bool {
            let delay = timing.delay(configured: EndurancePaywall.configuration.closeButtonDelay)
            return PaywallCloseButtonTimer(delay: delay).isVisibleImmediately
        }
        #expect(!visibleImmediately(.configured))
        #expect(visibleImmediately(.immediate))
        #expect(!visibleImmediately(.delayed(1)))
    }

    @Test func fullScreenIsTheStandardPresentation() {
        #expect(PaywallPresentationStyle.standard == .fullScreen)
    }

    @MainActor
    @Test func closeButtonRendersHiddenAndVisible() {
        for isVisible in [false, true] {
            let button = PaywallCloseButton(isVisible: isVisible) {}
            #expect(ImageRenderer(content: button).uiImage != nil)
        }
    }
}
