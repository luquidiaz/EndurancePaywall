import RevenueCat
import SwiftUI

/// How the paywall of a presentation ended. Reference type so the modifier
/// reads what the presented view wrote in `onDisappear` (never during rendering).
@MainActor
final class PaywallOutcomeRecorder {
    private(set) var outcome: PaywallOutcome?

    nonisolated init() {}

    func record(_ outcome: PaywallOutcome?) {
        if let outcome { self.outcome = outcome }
    }

    /// Returns the outcome and forgets it (each presentation decides once).
    func take() -> PaywallOutcome? {
        defer { outcome = nil }
        return outcome
    }
}

/// An exit offer ready to present.
struct ExitOfferRequest: Identifiable {
    let id = UUID()
    let offering: Offering
    /// The paywall that was closed.
    let triggerSource: String
    let triggerOfferingId: String?
    let configuration: PaywallExitOffer
    /// Set when the native design is on and its offer package was found.
    var native: ExitOfferNativeOffer? = nil
}

/// The native screen's package and prices, resolved before presenting.
struct ExitOfferNativeOffer {
    let design: PaywallExitOfferDesign
    /// Bought by the button.
    let package: Package
    let pricing: ExitOfferPricing
}

/// Glue between the presentation modifiers, the pure `ExitOfferPolicy`,
/// RevenueCat's cached offerings and the "shown once" flag.
@MainActor
enum ExitOfferCoordinator {

    /// Called from the first paywall's `onDismiss`. Without `exitOffer`
    /// configured, `finish` (the app's `onDismiss`) runs right away, exactly as
    /// before 0.4.0. Otherwise the decision waits a turn of the main queue (the
    /// view's `onDisappear` records the outcome) and either presents the exit
    /// offer after `presentationDelay` (the app's `onDismiss` then runs when it
    /// closes) or calls `finish`.
    static func mainPaywallDismissed(
        recorder: PaywallOutcomeRecorder,
        present: @escaping (ExitOfferRequest) -> Void,
        finish: @escaping () -> Void
    ) {
        guard EndurancePaywall.configuration.exitOffer != nil else {
            _ = recorder.take()
            finish()
            return
        }
        Task { @MainActor in
            var outcome = recorder.take()
            if outcome == nil {
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(100))
                outcome = recorder.take()
            }
            guard let request = evaluate(outcome: outcome) else {
                finish()
                return
            }
            let delay = request.configuration.presentationDelay
            if delay > 0 {
                try? await Task.sleep(for: .milliseconds(Int64((delay * 1000).rounded())))
            }
            present(request)
        }
    }

    /// Decides, logs `exit_offer_skipped` and marks the flag when presenting.
    static func evaluate(
        outcome: PaywallOutcome?,
        configuration: EndurancePaywallConfiguration = EndurancePaywall.configuration,
        isPremium: Bool = EndurancePaywall.premium.isPremium,
        store: ExitOfferStore = ExitOfferStore(),
        offerings: Offerings? = Purchases.isConfigured ? Purchases.shared.cachedOfferings : nil
    ) -> ExitOfferRequest? {
        guard let exitOffer = configuration.exitOffer else { return nil }
        let offering = offerings.flatMap { resolve(exitOffer, in: $0) }
        let native: ExitOfferNativeOffer? = exitOffer.nativeDesign.flatMap { design in
            offering.flatMap { offering in
                nativeOffer(design: design, exitOffering: offering,
                            closedOffering: closedOffering(outcome: outcome, in: offerings))
            }
        }
        let candidate = offering.map { offering in
            ExitOfferCandidate(
                offeringId: offering.identifier,
                packageCount: offering.availablePackages.count,
                isFlagged: exitOffer.requiredMetadataKey.map { ExitOfferMetadata.isTrue(offering.metadata[$0]) } ?? true,
                hasOfferPackage: exitOffer.nativeDesign == nil || native != nil
            )
        }
        let decision = ExitOfferPolicy.decide(
            configuration: exitOffer,
            outcome: outcome,
            isPremium: isPremium,
            alreadyShown: store.hasShown,
            candidate: candidate
        )
        switch decision {
        case .ignore:
            return nil
        case .skip(let reason):
            if let outcome {
                configuration.analytics.track(PaywallEvent(
                    name: .exitOfferSkipped, source: outcome.source, offeringId: outcome.offeringId, skipReason: reason
                ))
            }
            return nil
        case .present:
            guard let offering, let outcome else { return nil }
            store.markShown()
            return ExitOfferRequest(
                offering: offering,
                triggerSource: outcome.source,
                triggerOfferingId: outcome.offeringId,
                configuration: exitOffer,
                native: native
            )
        }
    }

    /// The offering of the paywall that was closed (for the fallback regular price).
    private static func closedOffering(outcome: PaywallOutcome?, in offerings: Offerings?) -> Offering? {
        guard let offerings else { return nil }
        if let id = outcome?.offeringId, let offering = offerings.offering(identifier: id) { return offering }
        return offerings.current
    }

    /// Offer package and prices for the native screen; `nil` = nothing to sell.
    static func nativeOffer(design: PaywallExitOfferDesign, exitOffering: Offering,
                            closedOffering: Offering?) -> ExitOfferNativeOffer? {
        let infos = exitOffering.availablePackages.map(productInfo)
        let fallback = closedOffering?.lifetime.map(productInfo)
        guard let pricing = ExitOfferPricingRule.resolve(exitPackages: infos, fallbackRegular: fallback, design: design),
              let package = exitOffering.availablePackages.first(where: { $0.identifier == pricing.offer.packageId })
        else { return nil }
        return ExitOfferNativeOffer(design: design, package: package, pricing: pricing)
    }

    private static func productInfo(_ package: Package) -> ExitOfferProductInfo {
        ExitOfferProductInfo(
            packageId: package.identifier,
            productId: package.storeProduct.productIdentifier,
            price: package.storeProduct.price,
            localizedPrice: package.storeProduct.localizedPriceString
        )
    }

    /// Placement, then the fallback identifier. Never the current offering.
    static func resolve(_ exitOffer: PaywallExitOffer, in offerings: Offerings) -> Offering? {
        if let offering = offerings.currentOffering(forPlacement: exitOffer.placement) {
            return offering
        }
        return exitOffer.fallbackOfferingId.flatMap { offerings.offering(identifier: $0) }
    }
}

extension View {
    /// The exit offer's own cover, a sibling of the first paywall's (never on top of it).
    func exitOfferCover(
        item: Binding<ExitOfferRequest?>,
        style: PaywallPresentationStyle,
        onDismiss: (() -> Void)?
    ) -> some View {
        modifier(ExitOfferCoverModifier(item: item, style: style, onDismiss: onDismiss))
    }
}

struct ExitOfferCoverModifier: ViewModifier {
    @Binding var item: ExitOfferRequest?
    let style: PaywallPresentationStyle
    let onDismiss: (() -> Void)?

    func body(content: Content) -> some View {
        switch style {
        case .sheet:
            content.sheet(item: $item, onDismiss: onDismiss) { ExitOfferView(request: $0) }
        case .fullScreen:
            content.fullScreenCover(item: $item, onDismiss: onDismiss) { ExitOfferView(request: $0) }
        }
    }
}

/// The exit offer: the optional survey, then the paywall for the exit offering
/// (`source: exit_offer`, every event with `trigger_source`).
struct ExitOfferView: View {
    let request: ExitOfferRequest

    @State private var isSurveyDone: Bool

    init(request: ExitOfferRequest) {
        self.request = request
        _isSurveyDone = State(initialValue: request.configuration.survey == nil)
    }

    var body: some View {
        if isSurveyDone, let native = request.native {
            ExitOfferNativeView(request: request, native: native)
        } else if isSurveyDone {
            EndurancePaywallView<Never>(
                source: PaywallSource.exitOffer,
                placeholder: nil,
                closeButtonTimer: PaywallCloseButtonTimer(delay: request.configuration.closeButtonDelay),
                offering: request.offering,
                triggerSource: request.triggerSource
            )
        } else {
            ExitOfferSurveyView(request: request, isDone: $isSurveyDone)
        }
    }
}

/// "What stopped you?" One question; "Skip" and the X are always visible.
struct ExitOfferSurveyView: View {
    let request: ExitOfferRequest
    @Binding var isDone: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var didLogShown = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("paywall.exit.survey.title", bundle: .module)
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("paywall.exit.survey.question", bundle: .module)
                    .font(.body)
                    .foregroundStyle(.secondary)
                VStack(spacing: 10) {
                    ForEach(request.configuration.survey?.options ?? []) { option in
                        Button {
                            answered(option)
                        } label: {
                            Text(LocalizedStringKey(option.titleKey), bundle: .module)
                                .font(.body)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 14)
                                .padding(.horizontal, 16)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Color(uiColor: .secondarySystemBackground)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("paywall.exit.survey.\(option.rawValue)")
                    }
                }
                Button {
                    skipped()
                    isDone = true
                } label: {
                    Text("paywall.exit.survey.skip", bundle: .module)
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .accessibilityIdentifier("paywall.exit.survey.skip")
            }
            .padding(.horizontal, 24)
            .padding(.top, 64)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            PaywallCloseButton(isVisible: true) {
                skipped()
                dismiss()
            }
        }
        .interactiveDismissDisabled()
        .onAppear {
            guard !didLogShown else { return }
            didLogShown = true
            track(.exitOfferSurveyShown)
        }
    }

    private func answered(_ option: PaywallExitSurveyOption) {
        var event = event(.exitOfferSurveyAnswered)
        event.answer = option.rawValue
        EndurancePaywall.configuration.analytics.track(event)
        if let sink = request.configuration.survey?.sink {
            let feedback = PaywallExitFeedback(
                answer: option.rawValue,
                triggerSource: request.triggerSource,
                offeringId: request.triggerOfferingId,
                appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                locale: Locale.current.identifier,
                date: Date()
            )
            Task.detached { await sink.submit(feedback) }
        }
        isDone = true
    }

    private func skipped() {
        track(.exitOfferSurveySkipped)
    }

    private func track(_ name: PaywallEvent.Name) {
        EndurancePaywall.configuration.analytics.track(event(name))
    }

    private func event(_ name: PaywallEvent.Name) -> PaywallEvent {
        PaywallEvent(name: name, source: PaywallSource.exitOffer,
                     offeringId: request.offering.identifier, triggerSource: request.triggerSource,
                     variant: request.native == nil ? nil : PaywallExitOfferDesign.variant)
    }
}
