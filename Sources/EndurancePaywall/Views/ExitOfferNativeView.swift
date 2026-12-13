import RevenueCat
import SwiftUI

/// The native exit offer (0.6.0): buys the offer package with RevenueCat and
/// logs the standard events (`paywall_shown`, `paywall_closed`, `purchase_*`,
/// `restore_*`) with `source: exit_offer`, the exit offering, `trigger_source`
/// and `variant: native_gift`.
struct ExitOfferNativeView: View {
    let request: ExitOfferRequest
    let native: ExitOfferNativeOffer

    @Environment(\.dismiss) private var dismiss
    @State private var session: PaywallSession
    @State private var isBusy = false
    @State private var isCloseButtonVisible: Bool
    @State private var isAlertPresented = false
    @State private var alert: ExitOfferAlert = .purchaseFailed
    private let closeButtonTimer: PaywallCloseButtonTimer

    init(request: ExitOfferRequest, native: ExitOfferNativeOffer, analytics: (any PaywallAnalytics)? = nil) {
        self.request = request
        self.native = native
        let timer = PaywallCloseButtonTimer(delay: request.configuration.closeButtonDelay)
        closeButtonTimer = timer
        _isCloseButtonVisible = State(initialValue: timer.isVisibleImmediately)
        _session = State(initialValue: PaywallSession(
            source: PaywallSource.exitOffer,
            triggerSource: request.triggerSource,
            variant: PaywallExitOfferDesign.variant,
            analytics: analytics ?? EndurancePaywall.configuration.analytics
        ))
    }

    var body: some View {
        ExitOfferNativeContent(
            design: native.design,
            offerPrice: native.pricing.offer.localizedPrice,
            regularPrice: native.pricing.regular?.localizedPrice,
            isBusy: isBusy,
            isCloseButtonVisible: isCloseButtonVisible,
            onPurchase: purchase,
            onRestore: restore,
            onClose: close
        )
        .interactiveDismissDisabled()
        .task { session.shown(offeringId: request.offering.identifier) }
        .task { await revealCloseButton() }
        .onChange(of: EndurancePaywall.premium.isPremium) { _, isPremium in
            guard isPremium else { return }
            session.premiumUnlocked()
            dismiss()
        }
        .onDisappear { session.ended() }
        .alert(Text("paywall.exit.native.error.title", bundle: .module), isPresented: $isAlertPresented) {
            Button {
            } label: {
                Text("paywall.exit.native.ok", bundle: .module)
            }
        } message: {
            Text(LocalizedStringKey(alert.messageKey), bundle: .module)
        }
    }

    private func revealCloseButton() async {
        guard !isCloseButtonVisible else { return }
        guard await closeButtonTimer.waitUntilVisible() else { return }
        withAnimation(.easeIn(duration: PaywallCloseButtonTimer.fadeInDuration)) {
            isCloseButtonVisible = true
        }
    }

    private func close() {
        session.closeRequested()
        dismiss()
    }

    private func show(_ alert: ExitOfferAlert) {
        self.alert = alert
        isAlertPresented = true
    }

    private func purchase() {
        guard !isBusy, Purchases.isConfigured else { return }
        isBusy = true
        let package = native.package
        session.purchaseStarted(packageId: package.identifier, productId: package.storeProduct.productIdentifier)
        Task {
            defer { isBusy = false }
            do {
                let result = try await Purchases.shared.purchase(package: package)
                if result.userCancelled {
                    session.purchaseCancelled()
                    return
                }
                EndurancePaywall.premium.update(with: result.customerInfo)
                let isPremium = EndurancePaywall.premium.isPremium
                session.purchaseCompleted(isPremium: isPremium)
                if isPremium {
                    session.premiumUnlocked()
                    dismiss()
                }
            } catch {
                let code = (error as NSError).code
                if code == ErrorCode.purchaseCancelledError.rawValue {
                    session.purchaseCancelled()
                } else {
                    session.purchaseFailed(errorCode: code)
                    show(.purchaseFailed)
                }
            }
        }
    }

    private func restore() {
        guard !isBusy, Purchases.isConfigured else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let info = try await Purchases.shared.restorePurchases()
                EndurancePaywall.premium.update(with: info)
                let isPremium = EndurancePaywall.premium.isPremium
                session.restoreCompleted(isPremium: isPremium)
                if isPremium {
                    dismiss()
                } else {
                    show(.nothingToRestore)
                }
            } catch {
                session.restoreFailed(errorCode: (error as NSError).code)
                show(.restoreFailed)
            }
        }
    }
}

enum ExitOfferAlert {
    case purchaseFailed
    case restoreFailed
    case nothingToRestore

    var messageKey: String {
        switch self {
        case .purchaseFailed: "paywall.exit.native.error.purchase"
        case .restoreFailed: "paywall.exit.native.error.restore"
        case .nothingToRestore: "paywall.exit.native.restore_none"
        }
    }
}

/// The screen itself, with no RevenueCat types (previews, render tests).
/// Matches the approved mockup (Lucas, 2026-12-13): brand radial gradient,
/// floating 🎁, title, huge offer price, regular price struck through
/// "· one time", "No subscription...", yellow button, X from the first frame,
/// "Restore · Terms · Privacy".
struct ExitOfferNativeContent: View {
    let design: PaywallExitOfferDesign
    let offerPrice: String
    let regularPrice: String?
    let isBusy: Bool
    let isCloseButtonVisible: Bool
    let onPurchase: () -> Void
    let onRestore: () -> Void
    let onClose: () -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var priceSize: CGFloat = 96

    private var palette: PaywallExitOfferDesign.Palette { design.palette }

    var body: some View {
        // Fits without scrolling on every iPhone at default text sizes; scrolls with large Dynamic Type.
        ViewThatFits(in: .vertical) {
            column
            ScrollView { column }
                .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 14) {
                purchaseButton
                footer
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 8)
        }
        .foregroundStyle(palette.text)
        .background { ExitOfferBackground(palette: palette).ignoresSafeArea() }
        .overlay(alignment: .topTrailing) {
            PaywallCloseButton(isVisible: isCloseButtonVisible, onDark: true, action: onClose)
        }
        .environment(\.colorScheme, .dark)
    }

    private var column: some View {
        VStack(spacing: 0) {
            ExitGiftStage()
                .padding(.top, 28)
            title
                .padding(.top, 8)
            priceBlock
                .padding(.top, 28)
            Text("paywall.exit.native.subtitle", bundle: .module)
                .font(.body)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(palette.text.opacity(0.85))
                .padding(.top, 16)
            if !design.benefits.isEmpty {
                benefits
                    .padding(.top, 20)
            }
            Spacer(minLength: 24)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }

    private var title: some View {
        Group {
            if let custom = design.title {
                Text(custom)
            } else {
                Text("paywall.exit.native.title", bundle: .module)
            }
        }
        .font(.system(.largeTitle, weight: .heavy))
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
    }

    private var priceBlock: some View {
        VStack(spacing: 6) {
            Text(verbatim: offerPrice)
                .font(.system(size: priceSize, weight: .black))
                .tracking(-2)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .accessibilityIdentifier("paywall.exit.native.price")
            HStack(spacing: 6) {
                if let regularPrice {
                    Text(verbatim: regularPrice)
                        .strikethrough()
                        .foregroundStyle(palette.text.opacity(0.55))
                        .accessibilityIdentifier("paywall.exit.native.regular_price")
                    Text(verbatim: "·")
                    Text("paywall.exit.native.one_time", bundle: .module)
                } else {
                    Text("paywall.exit.native.one_time_purchase", bundle: .module)
                }
            }
            .font(.title)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(priceAccessibilityLabel)
    }

    private var priceAccessibilityLabel: Text {
        if let regularPrice {
            let format = String(localized: "paywall.exit.native.price_a11y", bundle: .module)
            return Text(verbatim: String(format: format, offerPrice, regularPrice))
        }
        return Text(verbatim: "\(offerPrice), \(String(localized: "paywall.exit.native.one_time_purchase", bundle: .module))")
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(design.benefits.enumerated()), id: \.offset) { _, benefit in
                Label {
                    Text(benefit)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(palette.button)
                }
                .font(.callout.weight(.medium))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
    }

    private var purchaseButton: some View {
        Button(action: onPurchase) {
            ZStack {
                Text(verbatim: String(format: String(localized: "paywall.exit.native.cta", bundle: .module), offerPrice))
                    .font(.title3.weight(.heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .opacity(isBusy ? 0 : 1)
                if isBusy {
                    ProgressView().tint(palette.buttonText)
                }
            }
            .foregroundStyle(palette.buttonText)
            .frame(maxWidth: .infinity, minHeight: 30)
            .padding(.vertical, 18)
            .background(Capsule().fill(palette.button))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .accessibilityIdentifier("paywall.exit.native.purchase")
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button(action: onRestore) {
                Text("paywall.exit.native.restore", bundle: .module)
            }
            .disabled(isBusy)
            .accessibilityIdentifier("paywall.exit.native.restore")
            Text(verbatim: "·").accessibilityHidden(true)
            Link(destination: design.termsURL) {
                Text("paywall.exit.native.terms", bundle: .module)
            }
            Text(verbatim: "·").accessibilityHidden(true)
            Link(destination: design.privacyURL) {
                Text("paywall.exit.native.privacy", bundle: .module)
            }
        }
        .buttonStyle(.plain)
        .font(.footnote)
        .foregroundStyle(palette.text.opacity(0.7))
        .padding(.vertical, 6)
    }
}

/// Radial brand gradient: light behind the gift, brand in the middle, almost black at the bottom.
struct ExitOfferBackground: View {
    let palette: PaywallExitOfferDesign.Palette

    var body: some View {
        GeometryReader { proxy in
            RadialGradient(
                stops: [
                    .init(color: palette.top, location: 0),
                    .init(color: palette.middle, location: 0.45),
                    .init(color: palette.bottom, location: 1)
                ],
                center: UnitPoint(x: 0.5, y: 0.25),
                startRadius: 0,
                endRadius: max(proxy.size.height, proxy.size.width) * 0.8
            )
        }
    }
}

/// The 🎁 floating over its soft shadow. Decorative (hidden from VoiceOver).
struct ExitGiftStage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isLifted = false

    var body: some View {
        let pose = ExitGiftPose.pose(lifted: isLifted, reduceMotion: reduceMotion)
        ZStack(alignment: .top) {
            Ellipse()
                .fill(Color.black.opacity(pose.shadowOpacity))
                .frame(width: 120, height: 18)
                .blur(radius: 6)
                .scaleEffect(pose.shadowScale)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 14)
            Text(verbatim: "🎁")
                .font(.system(size: 150))
                .shadow(color: .black.opacity(0.35), radius: 15, y: 14)
                .rotationEffect(.degrees(pose.rotation))
                .offset(y: pose.offset)
                .padding(.top, 22)
        }
        .frame(height: 240)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
        .onAppear(perform: updateFloating)
        .onChange(of: reduceMotion) { _, _ in updateFloating() }
    }

    private func updateFloating() {
        guard ExitGiftPose.animates(reduceMotion: reduceMotion) else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { isLifted = false }
            return
        }
        isLifted = false
        withAnimation(.easeInOut(duration: ExitGiftPose.halfCycle).repeatForever(autoreverses: true)) {
            isLifted = true
        }
    }
}

#if DEBUG
#Preview("Native exit offer") {
    ExitOfferNativeContent(
        design: PaywallExitOfferDesign(
            palette: .init(topHex: 0x2B7CFF, middleHex: 0x1452B5),
            termsURL: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!,
            privacyURL: URL(string: "https://www.enduranceapptitude.com")!
        ),
        offerPrice: "$3.99",
        regularPrice: "$5.99",
        isBusy: false,
        isCloseButtonVisible: true,
        onPurchase: {},
        onRestore: {},
        onClose: {}
    )
}
#endif
