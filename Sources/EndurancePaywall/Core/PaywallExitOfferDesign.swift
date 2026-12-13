import Foundation
import SwiftUI

/// Native exit offer screen (0.6.0, opt-in): a full page drawn by the package
/// instead of the RevenueCat dashboard paywall. Brand gradient, a floating 🎁,
/// the offer price (StoreKit) with the regular price struck through, a yellow
/// "Unlock forever" button that buys the offer package with RevenueCat, the X
/// from the first frame and "Restore · Terms · Privacy".
///
/// Set it in `PaywallExitOffer(nativeDesign:)`. Without it (the default) the
/// exit offer is RevenueCat's `PaywallView`, exactly as in 0.4.0.
///
/// Prices come from the exit offering (placement `exit_offer`):
/// - offer: the package `offerPackageId`, else `$rc_lifetime`, else the first
///   package that isn't the reference one;
/// - regular (struck through): the package `regularPackageId`
///   (`$rc_custom_regular_lifetime`, not purchasable here), else the lifetime
///   package of the paywall that was closed. Shown only when it costs more.
/// If there is no offer price, the exit offer is skipped
/// (`exit_offer_skipped{reason: no_offer_package}`) and not marked as shown.
public struct PaywallExitOfferDesign: Sendable, Equatable {
    public var palette: Palette
    /// Title override (the app's own string catalog). `nil` = the package's
    /// "Before you go: Premium, forever", in 14 languages.
    public var title: LocalizedStringResource?
    /// Optional short benefit lines under the price (the app's strings). Empty = none.
    public var benefits: [LocalizedStringResource]
    public var termsURL: URL
    public var privacyURL: URL
    /// Package to sell. `nil` = `$rc_lifetime`, else the first non-reference package.
    public var offerPackageId: String?
    /// Reference package for the struck-through price (never sold here).
    public var regularPackageId: String

    /// `variant` parameter of every event of the native exit offer.
    public static let variant = "native_gift"
    public static let defaultRegularPackageId = "$rc_custom_regular_lifetime"

    public init(
        palette: Palette,
        title: LocalizedStringResource? = nil,
        benefits: [LocalizedStringResource] = [],
        termsURL: URL,
        privacyURL: URL,
        offerPackageId: String? = nil,
        regularPackageId: String = PaywallExitOfferDesign.defaultRegularPackageId
    ) {
        self.palette = palette
        self.title = title
        self.benefits = benefits
        self.termsURL = termsURL
        self.privacyURL = privacyURL
        self.offerPackageId = offerPackageId
        self.regularPackageId = regularPackageId
    }

    /// Colors of the screen. The background is a radial gradient: `top`
    /// (light, behind the gift) → `middle` (brand) → `bottom` (almost black).
    /// Same in light and dark mode: it's a brand page.
    public struct Palette: Sendable, Equatable {
        public var top: Color
        public var middle: Color
        public var bottom: Color
        public var button: Color
        public var buttonText: Color
        public var text: Color

        public static let defaultBottom = Color(paywallHex: 0x081A3D)
        public static let defaultButton = Color(paywallHex: 0xFFD45C)
        public static let defaultButtonText = Color(paywallHex: 0x1A1A1A)

        public init(
            top: Color,
            middle: Color,
            bottom: Color = Palette.defaultBottom,
            button: Color = Palette.defaultButton,
            buttonText: Color = Palette.defaultButtonText,
            text: Color = .white
        ) {
            self.top = top
            self.middle = middle
            self.bottom = bottom
            self.button = button
            self.buttonText = buttonText
            self.text = text
        }

        /// Same, from `0xRRGGBB` values: `Palette(topHex: 0x1F6FE5, middleHex: 0x1452B5)`.
        public init(topHex: UInt32, middleHex: UInt32, bottomHex: UInt32 = 0x081A3D) {
            self.init(top: Color(paywallHex: topHex), middle: Color(paywallHex: middleHex),
                      bottom: Color(paywallHex: bottomHex))
        }
    }
}

extension Color {
    /// `0xRRGGBB`, sRGB, opaque.
    public init(paywallHex hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}

// MARK: - Pure logic (tested without a store)

/// One package's product, without RevenueCat types.
struct ExitOfferProductInfo: Equatable, Sendable {
    let packageId: String
    let productId: String
    let price: Decimal
    let localizedPrice: String
}

/// What the native screen shows.
struct ExitOfferPricing: Equatable, Sendable {
    /// The package bought by the button.
    let offer: ExitOfferProductInfo
    /// Struck-through reference price; `nil` when unknown or not higher than the offer.
    let regular: ExitOfferProductInfo?
}

enum ExitOfferPricingRule {
    static let lifetimePackageId = "$rc_lifetime"

    /// - Parameters:
    ///   - exitPackages: the exit offering's packages, in order.
    ///   - fallbackRegular: the lifetime of the paywall that was closed.
    static func resolve(
        exitPackages: [ExitOfferProductInfo],
        fallbackRegular: ExitOfferProductInfo?,
        design: PaywallExitOfferDesign
    ) -> ExitOfferPricing? {
        let sellable = exitPackages.filter { $0.packageId != design.regularPackageId && isPriced($0) }
        let offer: ExitOfferProductInfo?
        if let wanted = design.offerPackageId {
            offer = sellable.first { $0.packageId == wanted }
        } else {
            offer = sellable.first { $0.packageId == lifetimePackageId } ?? sellable.first
        }
        guard let offer else { return nil }
        let reference = exitPackages.first { $0.packageId == design.regularPackageId && isPriced($0) }
            ?? fallbackRegular.flatMap { isPriced($0) ? $0 : nil }
        let regular = reference.flatMap { candidate -> ExitOfferProductInfo? in
            // Never a false strikethrough: only a different product that really costs more.
            candidate.productId != offer.productId && candidate.price > offer.price ? candidate : nil
        }
        return ExitOfferPricing(offer: offer, regular: regular)
    }

    private static func isPriced(_ product: ExitOfferProductInfo) -> Bool {
        product.price > 0 && !product.localizedPrice.isEmpty
    }
}

/// The gift's float: up 22 pt and back every 2.8 s (ease-in-out), rotating
/// from −4° to 3°, its shadow shrinking and fading while it rises. Still with
/// Reduce Motion.
struct ExitGiftPose: Equatable {
    let offset: CGFloat
    let rotation: Double
    let shadowScale: CGFloat
    let shadowOpacity: Double

    static let rest = ExitGiftPose(offset: 0, rotation: -4, shadowScale: 1, shadowOpacity: 0.45)
    static let lifted = ExitGiftPose(offset: -22, rotation: 3, shadowScale: 0.75, shadowOpacity: 0.25)
    /// One way (rest → lifted); the full cycle is twice this.
    static let halfCycle: TimeInterval = 1.4

    static func animates(reduceMotion: Bool) -> Bool { !reduceMotion }

    static func pose(lifted isLifted: Bool, reduceMotion: Bool) -> ExitGiftPose {
        animates(reduceMotion: reduceMotion) && isLifted ? .lifted : .rest
    }
}
