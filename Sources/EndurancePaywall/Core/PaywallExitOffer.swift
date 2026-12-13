import Foundation

/// A second paywall with a better offer, shown ONCE per install when the user
/// closes the onboarding paywall with the X without buying
/// (`docs/specs/paywall-exit-offer.md`). Opt-in: off unless the app passes it
/// in `EndurancePaywallConfiguration.exitOffer`.
///
/// The offering comes from the RevenueCat placement `placement` (then
/// `fallbackOfferingId`), never from the current offering, and must be a
/// different offering, have packages and carry the metadata flag
/// `requiredMetadataKey: true`. Without all that, nothing is shown, so
/// removing the placement in the dashboard turns it off without a release.
public struct PaywallExitOffer: Sendable, Equatable {
    /// RevenueCat placement that serves the exit offering.
    public var placement: String
    /// Offering to use when the placement resolves nothing (transition aid).
    public var fallbackOfferingId: String?
    /// Paywall sources whose X close can trigger it. Portfolio rule: onboarding only.
    public var sources: Set<String>
    /// Offering metadata key that must be `true` (`nil` = not checked; discouraged).
    public var requiredMetadataKey: String?
    /// Seconds between the first paywall finishing its dismissal and the exit offer.
    public var presentationDelay: TimeInterval
    /// Seconds the exit offer's X stays hidden. Standard: 0 (visible from the first frame).
    public var closeButtonDelay: TimeInterval
    /// One-question survey before the offer (`nil` = no survey).
    public var survey: PaywallExitSurvey?
    /// Native screen drawn by the package (0.6.0). `nil` (default) = the
    /// RevenueCat dashboard paywall of the exit offering, as before.
    public var nativeDesign: PaywallExitOfferDesign?

    public static let defaultPlacement = "exit_offer"
    public static let defaultMetadataKey = "exit_offer"

    public init(
        placement: String = PaywallExitOffer.defaultPlacement,
        fallbackOfferingId: String? = nil,
        sources: Set<String> = [PaywallSource.onboarding],
        requiredMetadataKey: String? = PaywallExitOffer.defaultMetadataKey,
        presentationDelay: TimeInterval = 0.4,
        closeButtonDelay: TimeInterval = 0,
        survey: PaywallExitSurvey? = nil,
        nativeDesign: PaywallExitOfferDesign? = nil
    ) {
        self.placement = placement
        self.fallbackOfferingId = fallbackOfferingId
        self.sources = sources
        self.requiredMetadataKey = requiredMetadataKey
        self.presentationDelay = presentationDelay
        self.closeButtonDelay = closeButtonDelay
        self.survey = survey
        self.nativeDesign = nativeDesign
    }

    public static func == (lhs: PaywallExitOffer, rhs: PaywallExitOffer) -> Bool {
        lhs.placement == rhs.placement && lhs.fallbackOfferingId == rhs.fallbackOfferingId
            && lhs.sources == rhs.sources && lhs.requiredMetadataKey == rhs.requiredMetadataKey
            && lhs.presentationDelay == rhs.presentationDelay && lhs.closeButtonDelay == rhs.closeButtonDelay
            && lhs.survey?.options == rhs.survey?.options && lhs.nativeDesign == rhs.nativeDesign
    }
}

/// "What stopped you?" One question, shown before the exit offer. Answering
/// or skipping always leads to the offer; the X closes everything.
public struct PaywallExitSurvey: Sendable {
    public var options: [PaywallExitSurveyOption]
    /// Where answers go besides analytics (the feedback API). `nil` = analytics only.
    public var sink: (any PaywallFeedbackSink)?

    public init(options: [PaywallExitSurveyOption] = PaywallExitSurveyOption.allCases,
                sink: (any PaywallFeedbackSink)? = nil) {
        self.options = options
        self.sink = sink
    }
}

public enum PaywallExitSurveyOption: String, Sendable, CaseIterable, Identifiable {
    case tooExpensive = "too_expensive"
    case justTrying = "just_trying"
    case missingFeature = "missing_feature"
    case notClear = "not_clear"
    case other

    public var id: String { rawValue }

    var titleKey: String { "paywall.exit.survey.\(rawValue)" }
}

/// One survey answer, ready for the feedback API
/// (contract: endurance-apptitude-web/docs/feedback-api.md). Holds no user
/// id: the app adds what the contract asks for.
public struct PaywallExitFeedback: Sendable, Codable, Equatable {
    public let answer: String
    /// Paywall that was closed (`onboarding`).
    public let triggerSource: String
    /// Offering of the closed paywall.
    public let offeringId: String?
    public let appVersion: String
    public let locale: String
    public let date: Date

    public init(answer: String, triggerSource: String, offeringId: String?,
                appVersion: String, locale: String, date: Date) {
        self.answer = answer
        self.triggerSource = triggerSource
        self.offeringId = offeringId
        self.appVersion = appVersion
        self.locale = locale
        self.date = date
    }
}

/// Receives survey answers. Called from a detached task: the UI never waits,
/// and the package doesn't retry. Nonisolated, like `PaywallAnalytics`.
public protocol PaywallFeedbackSink: Sendable {
    func submit(_ feedback: PaywallExitFeedback) async
}

/// Why an X close on an enabled source did not open the exit offer
/// (`exit_offer_skipped`, parameter `reason`).
public enum PaywallExitOfferSkipReason: String, Sendable, Equatable {
    case alreadyShown = "already_shown"
    case premium
    case noOffering = "no_offering"
    case sameOffering = "same_offering"
    case noPackages = "no_packages"
    case notFlagged = "not_flagged"
    /// Native design (0.6.0): no purchasable offer package with a StoreKit price.
    case noOfferPackage = "no_offer_package"
}

/// What the resolved exit offering looks like (no RevenueCat types, for tests).
struct ExitOfferCandidate: Equatable {
    let offeringId: String
    let packageCount: Int
    let isFlagged: Bool
    /// The native design found its offer package and price (always `true` without the native design).
    var hasOfferPackage: Bool = true
}

/// How the first paywall ended, recorded by `EndurancePaywallView`.
struct PaywallOutcome: Equatable {
    let source: String
    let offeringId: String?
    let reason: PaywallEvent.CloseReason
}

/// The decision, pure so every rule is tested without a store.
enum ExitOfferDecision: Equatable {
    /// Not an exit-offer situation (feature off, other source, purchase...): log nothing.
    case ignore
    case skip(PaywallExitOfferSkipReason)
    case present
}

enum ExitOfferPolicy {
    static func decide(
        configuration: PaywallExitOffer?,
        outcome: PaywallOutcome?,
        isPremium: Bool,
        alreadyShown: Bool,
        candidate: ExitOfferCandidate?
    ) -> ExitOfferDecision {
        guard let configuration, let outcome else { return .ignore }
        guard configuration.sources.contains(outcome.source) else { return .ignore }
        // Only an explicit close: never after a purchase, a restore or a dismissal by the app.
        guard outcome.reason == .close else { return .ignore }
        if isPremium { return .skip(.premium) }
        if alreadyShown { return .skip(.alreadyShown) }
        guard let candidate else { return .skip(.noOffering) }
        if candidate.offeringId == outcome.offeringId { return .skip(.sameOffering) }
        if candidate.packageCount == 0 { return .skip(.noPackages) }
        if configuration.requiredMetadataKey != nil, !candidate.isFlagged { return .skip(.notFlagged) }
        if !candidate.hasOfferPackage { return .skip(.noOfferPackage) }
        return .present
    }
}

/// "Shown once" flag. Set when the exit offer is presented (not when it
/// closes), so killing the app doesn't bring it back.
struct ExitOfferStore {
    static let key = "endurance_paywall_exit_offer_shown"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasShown: Bool { defaults.bool(forKey: Self.key) }
    func markShown() { defaults.set(true, forKey: Self.key) }
    func reset() { defaults.removeObject(forKey: Self.key) }
}

/// Reads metadata flags the way the dashboard writes them (bool, "true", 1).
enum ExitOfferMetadata {
    static func isTrue(_ value: Any?) -> Bool {
        switch value {
        case let bool as Bool: return bool
        case let string as String: return ["true", "1", "yes"].contains(string.lowercased())
        case let number as NSNumber: return number.boolValue
        default: return false
        }
    }
}
