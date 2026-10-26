import Foundation
import Testing
import SwiftUI
import RevenueCat
@testable import EndurancePaywall

@Suite("Exit offer")
@MainActor
struct ExitOfferTests {
    let config = PaywallExitOffer()
    let closedOnboarding = PaywallOutcome(source: "onboarding", offeringId: "v3_standard_annual", reason: .close)
    let good = ExitOfferCandidate(offeringId: "exit_v1", packageCount: 1, isFlagged: true)

    func decide(
        configuration: PaywallExitOffer?? = .none,
        outcome: PaywallOutcome?? = .none,
        isPremium: Bool = false,
        alreadyShown: Bool = false,
        candidate: ExitOfferCandidate?? = .none
    ) -> ExitOfferDecision {
        ExitOfferPolicy.decide(
            configuration: configuration ?? config,
            outcome: outcome ?? closedOnboarding,
            isPremium: isPremium,
            alreadyShown: alreadyShown,
            candidate: candidate ?? good
        )
    }

    @Test func presentsAfterAnXCloseOnOnboarding() {
        #expect(decide() == .present)
    }

    @Test func offByDefaultAndOnlyForEnabledSourcesAndExplicitClose() {
        #expect(decide(configuration: .some(nil)) == .ignore)
        #expect(decide(outcome: .some(nil)) == .ignore)
        for source in ["settings", "automatic", "insights", PaywallSource.exitOffer] {
            #expect(decide(outcome: PaywallOutcome(source: source, offeringId: "o", reason: .close)) == .ignore)
        }
        for reason in [PaywallEvent.CloseReason.purchased, .restored, .swipe] {
            #expect(decide(outcome: PaywallOutcome(source: "onboarding", offeringId: "o", reason: reason)) == .ignore)
        }
        let custom = PaywallExitOffer(sources: ["onboarding", "settings"])
        #expect(decide(configuration: custom, outcome: PaywallOutcome(source: "settings", offeringId: "o", reason: .close)) == .present)
    }

    @Test func skipReasons() {
        #expect(decide(isPremium: true) == .skip(.premium))
        #expect(decide(alreadyShown: true) == .skip(.alreadyShown))
        #expect(decide(candidate: .some(nil)) == .skip(.noOffering))
        #expect(decide(candidate: ExitOfferCandidate(offeringId: "v3_standard_annual", packageCount: 2, isFlagged: true)) == .skip(.sameOffering))
        #expect(decide(candidate: ExitOfferCandidate(offeringId: "exit_v1", packageCount: 0, isFlagged: true)) == .skip(.noPackages))
        #expect(decide(candidate: ExitOfferCandidate(offeringId: "exit_v1", packageCount: 1, isFlagged: false)) == .skip(.notFlagged))
        let unchecked = PaywallExitOffer(requiredMetadataKey: nil)
        #expect(decide(configuration: unchecked, candidate: ExitOfferCandidate(offeringId: "exit_v1", packageCount: 1, isFlagged: false)) == .present)
    }

    @Test func storeIsOncePerInstall() {
        let store = ExitOfferStore(defaults: freshDefaults())
        #expect(!store.hasShown)
        store.markShown()
        #expect(store.hasShown)
        store.reset()
        #expect(!store.hasShown)
    }

    @Test func metadataFlagFormats() {
        #expect(ExitOfferMetadata.isTrue(true))
        #expect(ExitOfferMetadata.isTrue("true"))
        #expect(ExitOfferMetadata.isTrue("TRUE"))
        #expect(ExitOfferMetadata.isTrue(NSNumber(value: 1)))
        #expect(!ExitOfferMetadata.isTrue(false))
        #expect(!ExitOfferMetadata.isTrue("no"))
        #expect(!ExitOfferMetadata.isTrue(nil))
    }

    @Test func evaluateLogsSkipWithoutOfferingsAndDoesNotMarkShown() {
        let analytics = RecordingAnalytics()
        let store = ExitOfferStore(defaults: freshDefaults())
        let configuration = EndurancePaywallConfiguration(apiKey: nil, entitlementId: "premium",
                                                          premiumCache: nil, analytics: analytics, exitOffer: config)
        let request = ExitOfferCoordinator.evaluate(outcome: closedOnboarding, configuration: configuration,
                                                    isPremium: false, store: store, offerings: nil)
        #expect(request == nil)
        #expect(!store.hasShown)
        #expect(analytics.names == [.exitOfferSkipped])
        let event = analytics.events[0]
        #expect(event.source == "onboarding")
        #expect(event.offeringId == "v3_standard_annual")
        #expect(event.parameters["reason"] as? String == "no_offering")
    }

    @Test func evaluateIgnoresOtherSourcesSilently() {
        let analytics = RecordingAnalytics()
        let configuration = EndurancePaywallConfiguration(apiKey: nil, entitlementId: "premium",
                                                          premiumCache: nil, analytics: analytics, exitOffer: config)
        let outcome = PaywallOutcome(source: "settings", offeringId: "o", reason: .close)
        #expect(ExitOfferCoordinator.evaluate(outcome: outcome, configuration: configuration, isPremium: false,
                                              store: ExitOfferStore(defaults: freshDefaults()), offerings: nil) == nil)
        #expect(analytics.events.isEmpty)
    }

    @Test func withoutExitOfferTheAppDismissRunsSynchronously() {
        EndurancePaywall.configure(apiKey: nil, entitlementId: "premium", premiumCache: nil) { _ in }
        let recorder = PaywallOutcomeRecorder()
        recorder.record(closedOnboarding)
        var finished = 0
        var presented = 0
        ExitOfferCoordinator.mainPaywallDismissed(recorder: recorder, present: { _ in presented += 1 }, finish: { finished += 1 })
        #expect(finished == 1)
        #expect(presented == 0)
        #expect(recorder.outcome == nil)
    }

    @Test func withExitOfferButNothingToShowTheAppDismissRunsOnce() async throws {
        EndurancePaywall.configure(apiKey: nil, entitlementId: "premium", premiumCache: nil,
                                   exitOffer: PaywallExitOffer()) { _ in }
        defer { EndurancePaywall.configure(apiKey: nil, entitlementId: "premium", premiumCache: nil) { _ in } }
        let recorder = PaywallOutcomeRecorder()
        recorder.record(PaywallOutcome(source: "onboarding", offeringId: "o", reason: .purchased))
        var finished = 0
        var presented = 0
        ExitOfferCoordinator.mainPaywallDismissed(recorder: recorder, present: { _ in presented += 1 }, finish: { finished += 1 })
        try await Task.sleep(for: .milliseconds(300))
        #expect(finished == 1)
        #expect(presented == 0)
    }

    @Test func recorderKeepsTheLastOutcomeAndTakeClearsIt() {
        let recorder = PaywallOutcomeRecorder()
        recorder.record(nil)
        #expect(recorder.outcome == nil)
        recorder.record(closedOnboarding)
        recorder.record(nil)
        #expect(recorder.take() == closedOnboarding)
        #expect(recorder.take() == nil)
    }

    @Test func sessionCarriesTriggerSourceAndReportsOutcome() {
        let analytics = RecordingAnalytics()
        let session = PaywallSession(source: PaywallSource.exitOffer, triggerSource: "onboarding", analytics: analytics)
        #expect(session.outcome == nil)
        session.shown(offeringId: "exit_v1")
        session.closeRequested()
        session.ended()
        #expect(analytics.events.allSatisfy { $0.triggerSource == "onboarding" && $0.source == "exit_offer" })
        #expect(analytics.events[0].parameters["trigger_source"] as? String == "onboarding")
        #expect(session.outcome == PaywallOutcome(source: "exit_offer", offeringId: "exit_v1", reason: .close))
    }

    @Test func surveyEventParameters() {
        let event = PaywallEvent(name: .exitOfferSurveyAnswered, source: "exit_offer", offeringId: "exit_v1",
                                 triggerSource: "onboarding", answer: PaywallExitSurveyOption.tooExpensive.rawValue)
        #expect(event.name.rawValue == "exit_offer_survey_answered")
        #expect(event.parameters["answer"] as? String == "too_expensive")
        #expect(event.parameters["trigger_source"] as? String == "onboarding")
        #expect(PaywallEvent.Name.exitOfferSkipped.rawValue == "exit_offer_skipped")
        #expect(PaywallEvent.Name.exitOfferSurveyShown.rawValue == "exit_offer_survey_shown")
        #expect(PaywallEvent.Name.exitOfferSurveySkipped.rawValue == "exit_offer_survey_skipped")
    }

    @Test func feedbackIsCodableWithoutUserIds() throws {
        let feedback = PaywallExitFeedback(answer: "too_expensive", triggerSource: "onboarding", offeringId: "o",
                                           appVersion: "1.4", locale: "en_US", date: Date(timeIntervalSince1970: 0))
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(feedback)) as? [String: Any]
        #expect(Set((json ?? [:]).keys) == ["answer", "triggerSource", "offeringId", "appVersion", "locale", "date"])
    }

    @Test func publicFlagHelpers() {
        EndurancePaywall.resetExitOffer()
        #expect(!EndurancePaywall.hasShownExitOffer)
        ExitOfferStore().markShown()
        #expect(EndurancePaywall.hasShownExitOffer)
        EndurancePaywall.resetExitOffer()
        #expect(!EndurancePaywall.hasShownExitOffer)
    }

    @Test func surveyRendersWithoutRevenueCat() {
        let offering = Offering(identifier: "exit_v1", serverDescription: "", availablePackages: [], webCheckoutUrl: nil)
        let request = ExitOfferRequest(offering: offering, triggerSource: "onboarding", triggerOfferingId: "o",
                                       configuration: PaywallExitOffer(survey: PaywallExitSurvey()))
        let view = ExitOfferView(request: request).frame(width: 390, height: 844)
        #expect(ImageRenderer(content: view).uiImage != nil)
    }
}
