import Foundation
import Testing
import SwiftUI
import RevenueCat
@testable import EndurancePaywall

@Suite("Native exit offer")
@MainActor
struct NativeExitOfferTests {
    let design = PaywallExitOfferDesign(
        palette: .init(topHex: 0x1F6FE5, middleHex: 0x1452B5),
        termsURL: URL(string: "https://example.com/terms")!,
        privacyURL: URL(string: "https://example.com/privacy")!
    )
    let exitLifetime = ExitOfferProductInfo(packageId: "$rc_lifetime", productId: "fasting_lifetime_exit_399",
                                            price: 3.99, localizedPrice: "$3.99")
    let reference = ExitOfferProductInfo(packageId: "$rc_custom_regular_lifetime", productId: "fasting_lifetime_599",
                                         price: 5.99, localizedPrice: "$5.99")
    let mainLifetime = ExitOfferProductInfo(packageId: "$rc_lifetime", productId: "fasting_lifetime_599",
                                            price: 5.99, localizedPrice: "$5.99")

    // MARK: Prices

    @Test func offerIsTheLifetimeAndRegularIsTheReferencePackage() {
        let pricing = ExitOfferPricingRule.resolve(exitPackages: [reference, exitLifetime], fallbackRegular: nil, design: design)
        #expect(pricing?.offer == exitLifetime)
        #expect(pricing?.regular == reference)
    }

    @Test func regularFallsBackToTheClosedPaywallsLifetime() {
        let pricing = ExitOfferPricingRule.resolve(exitPackages: [exitLifetime], fallbackRegular: mainLifetime, design: design)
        #expect(pricing?.offer == exitLifetime)
        #expect(pricing?.regular == mainLifetime)
    }

    @Test func noFalseStrikethrough() {
        let cheaper = ExitOfferProductInfo(packageId: "$rc_custom_regular_lifetime", productId: "x", price: 2.99, localizedPrice: "$2.99")
        let same = ExitOfferProductInfo(packageId: "$rc_lifetime", productId: "fasting_lifetime_exit_399", price: 9.99, localizedPrice: "$9.99")
        #expect(ExitOfferPricingRule.resolve(exitPackages: [cheaper, exitLifetime], fallbackRegular: nil, design: design)?.regular == nil)
        #expect(ExitOfferPricingRule.resolve(exitPackages: [exitLifetime], fallbackRegular: same, design: design)?.regular == nil)
        #expect(ExitOfferPricingRule.resolve(exitPackages: [exitLifetime], fallbackRegular: nil, design: design)?.regular == nil)
    }

    @Test func theReferencePackageIsNeverSold() {
        #expect(ExitOfferPricingRule.resolve(exitPackages: [reference], fallbackRegular: nil, design: design) == nil)
        #expect(ExitOfferPricingRule.resolve(exitPackages: [], fallbackRegular: mainLifetime, design: design) == nil)
    }

    @Test func offerPackageChoice() {
        let monthly = ExitOfferProductInfo(packageId: "$rc_monthly", productId: "m", price: 1.99, localizedPrice: "$1.99")
        // Without $rc_lifetime: the first non-reference package.
        #expect(ExitOfferPricingRule.resolve(exitPackages: [reference, monthly], fallbackRegular: nil, design: design)?.offer == monthly)
        // $rc_lifetime wins over order.
        #expect(ExitOfferPricingRule.resolve(exitPackages: [monthly, exitLifetime], fallbackRegular: nil, design: design)?.offer == exitLifetime)
        // An explicit id must exist.
        var explicit = design
        explicit.offerPackageId = "$rc_monthly"
        #expect(ExitOfferPricingRule.resolve(exitPackages: [exitLifetime, monthly], fallbackRegular: nil, design: explicit)?.offer == monthly)
        explicit.offerPackageId = "$rc_annual"
        #expect(ExitOfferPricingRule.resolve(exitPackages: [exitLifetime, monthly], fallbackRegular: nil, design: explicit) == nil)
    }

    @Test func unpricedProductsDontCount() {
        let unpriced = ExitOfferProductInfo(packageId: "$rc_lifetime", productId: "p", price: 0, localizedPrice: "")
        #expect(ExitOfferPricingRule.resolve(exitPackages: [unpriced, reference], fallbackRegular: nil, design: design) == nil)
    }

    // MARK: When to show

    @Test func skipsWhenTheNativeDesignHasNothingToSell() {
        let config = PaywallExitOffer(nativeDesign: design)
        let closed = PaywallOutcome(source: "onboarding", offeringId: "v4_weekly_lifetime", reason: .close)
        let noOffer = ExitOfferCandidate(offeringId: "exit_v2_lifetime", packageCount: 2, isFlagged: true, hasOfferPackage: false)
        let ok = ExitOfferCandidate(offeringId: "exit_v2_lifetime", packageCount: 2, isFlagged: true, hasOfferPackage: true)
        #expect(ExitOfferPolicy.decide(configuration: config, outcome: closed, isPremium: false, alreadyShown: false, candidate: noOffer) == .skip(.noOfferPackage))
        #expect(ExitOfferPolicy.decide(configuration: config, outcome: closed, isPremium: false, alreadyShown: false, candidate: ok) == .present)
        // The existing rules still come first.
        #expect(ExitOfferPolicy.decide(configuration: config, outcome: closed, isPremium: true, alreadyShown: false, candidate: noOffer) == .skip(.premium))
        #expect(ExitOfferPolicy.decide(configuration: config, outcome: closed, isPremium: false, alreadyShown: true, candidate: ok) == .skip(.alreadyShown))
        let purchased = PaywallOutcome(source: "onboarding", offeringId: "v4_weekly_lifetime", reason: .purchased)
        #expect(ExitOfferPolicy.decide(configuration: config, outcome: purchased, isPremium: false, alreadyShown: false, candidate: ok) == .ignore)
        #expect(PaywallExitOfferSkipReason.noOfferPackage.rawValue == "no_offer_package")
    }

    @Test func offByDefault() {
        #expect(PaywallExitOffer().nativeDesign == nil)
        #expect(PaywallExitOffer(nativeDesign: design) != PaywallExitOffer())
    }

    @Test func nativeOfferIsNilForAnOfferingWithoutPackages() {
        let empty = Offering(identifier: "exit_v2_lifetime", serverDescription: "", availablePackages: [], webCheckoutUrl: nil)
        #expect(ExitOfferCoordinator.nativeOffer(design: design, exitOffering: empty, closedOffering: nil) == nil)
    }

    // MARK: Reduce Motion

    @Test func giftFloatsUnlessReduceMotion() {
        #expect(ExitGiftPose.animates(reduceMotion: false))
        #expect(!ExitGiftPose.animates(reduceMotion: true))
        #expect(ExitGiftPose.pose(lifted: true, reduceMotion: false) == .lifted)
        #expect(ExitGiftPose.pose(lifted: false, reduceMotion: false) == .rest)
        #expect(ExitGiftPose.pose(lifted: true, reduceMotion: true) == .rest)
        #expect(ExitGiftPose.lifted.offset == -22)
        #expect(ExitGiftPose.rest.rotation == -4 && ExitGiftPose.lifted.rotation == 3)
        #expect(ExitGiftPose.lifted.shadowScale < ExitGiftPose.rest.shadowScale)
        #expect(ExitGiftPose.lifted.shadowOpacity < ExitGiftPose.rest.shadowOpacity)
        #expect(ExitGiftPose.halfCycle * 2 == 2.8)
    }

    // MARK: Events

    @Test func sessionEventsCarryTheVariant() {
        let analytics = RecordingAnalytics()
        let session = PaywallSession(source: PaywallSource.exitOffer, triggerSource: "onboarding",
                                     variant: PaywallExitOfferDesign.variant, analytics: analytics)
        session.shown(offeringId: "exit_v2_lifetime")
        session.purchaseStarted(packageId: "$rc_lifetime", productId: "fasting_lifetime_exit_399")
        session.purchaseCancelled()
        session.closeRequested()
        session.ended()
        #expect(analytics.names == [.paywallShown, .purchaseStarted, .purchaseCancelled, .paywallClosed])
        for event in analytics.events {
            #expect(event.parameters["variant"] as? String == "native_gift")
            #expect(event.parameters["source"] as? String == "exit_offer")
            #expect(event.parameters["offering_id"] as? String == "exit_v2_lifetime")
            #expect(event.parameters["trigger_source"] as? String == "onboarding")
        }
        #expect(analytics.events.last?.parameters["reason"] as? String == "close")
    }

    @Test func noVariantParameterByDefault() {
        #expect(PaywallEvent(name: .paywallShown, source: "onboarding").parameters["variant"] == nil)
    }

    // MARK: Render

    @Test func contentRendersWithAndWithoutRegularPrice() {
        for regular in ["$5.99", nil] {
            let view = ExitOfferNativeContent(design: design, offerPrice: "$3.99", regularPrice: regular, isBusy: false,
                                              isCloseButtonVisible: true, onPurchase: {}, onRestore: {}, onClose: {})
                .frame(width: 402, height: 874)
            #expect(ImageRenderer(content: view).uiImage != nil)
        }
    }

    @Test func colorFromHex() {
        let palette = PaywallExitOfferDesign.Palette(topHex: 0x1F6FE5, middleHex: 0x1452B5)
        #expect(palette.middle == Color(.sRGB, red: 0x14 / 255.0, green: 0x52 / 255.0, blue: 0xB5 / 255.0, opacity: 1))
        #expect(palette.button == PaywallExitOfferDesign.Palette.defaultButton)
    }
}
