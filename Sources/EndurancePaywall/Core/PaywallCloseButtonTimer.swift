import Foundation

/// Per-presentation override of when the package's X appears (0.5.0).
/// `.configured` (the default of every modifier) keeps the global
/// `EndurancePaywallConfiguration.closeButtonDelay`, so existing call sites
/// behave exactly as before.
public enum PaywallCloseButtonTiming: Hashable, Sendable {
    /// Use `EndurancePaywallConfiguration.closeButtonDelay` (8 s by default).
    case configured
    /// The X is visible from the first frame (no wait, no fade).
    case immediate
    /// Hide the X for this many seconds, whatever the configuration says.
    case delayed(TimeInterval)

    /// Seconds the X stays hidden, given the configured delay.
    func delay(configured: TimeInterval) -> TimeInterval {
        switch self {
        case .configured: configured
        case .immediate: 0
        case .delayed(let seconds): seconds
        }
    }
}

/// When the package's X appears: hidden for `delay` seconds after the
/// paywall shows up, then it fades in and works normally.
///
/// The wait is injectable (`sleep`) so the logic is tested without real time.
/// `sleep` is `@Sendable` and nonisolated: it never runs during rendering.
struct PaywallCloseButtonTimer: Sendable {
    /// Seconds the X stays hidden. Negative or non-finite values count as 0.
    let delay: TimeInterval
    private let sleep: @Sendable (Duration) async throws -> Void

    /// Fade-in once the delay is over.
    static let fadeInDuration: TimeInterval = 0.35

    init(
        delay: TimeInterval,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.delay = delay.isFinite ? max(0, delay) : 0
        self.sleep = sleep
    }

    /// The X is visible from the first frame (no wait, no fade).
    var isVisibleImmediately: Bool { delay == 0 }

    /// Waits out the delay. `true` = show the X now; `false` = the wait was
    /// cancelled (the paywall left the screen first), keep it hidden.
    func waitUntilVisible() async -> Bool {
        if isVisibleImmediately { return !Task.isCancelled }
        do {
            try await sleep(.milliseconds(Int64((delay * 1000).rounded())))
        } catch {
            return false
        }
        return !Task.isCancelled
    }
}
