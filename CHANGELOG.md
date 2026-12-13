# Changelog

## 0.6.0 - 2026-12-13

Native exit offer screen, opt-in (design approved by Lucas on 2026-12-13). Additive: with `nativeDesign` unset (the default) the exit offer is still RevenueCat's `PaywallView`, and nothing else changes.

- `PaywallExitOffer(nativeDesign:)` with `PaywallExitOfferDesign`: `palette` (`top`, `middle`, `bottom`, `button`, `buttonText`, `text`; `Palette(topHex:middleHex:bottomHex:)`), optional `title` and `benefits` (`LocalizedStringResource` from the app), `termsURL`, `privacyURL`, `offerPackageId` (default `$rc_lifetime`) and `regularPackageId` (default `$rc_custom_regular_lifetime`). `Color(paywallHex:)`.
- The screen: full page, brand radial gradient, floating 🎁 (22 pt, 2.8 s, −4° to 3°, shadow; still with Reduce Motion), title, offer price from StoreKit, regular price struck through only when it is higher, yellow "Unlock forever · {price}" that buys with RevenueCat, X from the first frame (the exit offer's `closeButtonDelay`), "Restore · Terms · Privacy", alerts for failed purchase/restore. 14 languages.
- Prices are resolved before presenting; with no priced offer package it is skipped with `exit_offer_skipped{reason: no_offer_package}` (new `PaywallExitOfferSkipReason.noOfferPackage`) and not marked as shown.
- Same events as the RevenueCat exit offer (`paywall_shown`, `paywall_closed`, `purchase_*`, `restore_*`, `source: exit_offer`, `offering_id`, `trigger_source`) plus `variant: native_gift` (new `PaywallEvent.variant`, also on the survey events of a native exit offer).

## 0.5.0 - 2026-12-10

Per-presentation control of the X timing. Additive: the default keeps the configured delay (8 s), so no call site changes behavior.

- `PaywallCloseButtonTiming`: `.configured` (default, uses `EndurancePaywallConfiguration.closeButtonDelay`), `.immediate` (X from the first frame) and `.delayed(seconds)`.
- `closeButton:` parameter on the three `.endurancePaywall` modifiers, on `PaywallRequest(source:closeButton:)` and on `EndurancePaywallView.init`. It affects that presentation only; the global `closeButtonDelay` and the exit offer's own `closeButtonDelay` are untouched.

## 0.4.0 - 2026-10-25

Exit offer: a second paywall with a better offer, shown **once per install** when the user closes the onboarding paywall with the X without buying (spec: `docs/specs/paywall-exit-offer.md` in the workspace). Additive and opt-in: with `exitOffer` unset (the default) nothing changes, including the timing of `onDismiss`.

- `EndurancePaywallConfiguration.exitOffer` / `configure(apiKey:...exitOffer:)` with `PaywallExitOffer` (placement `exit_offer`, `fallbackOfferingId`, `sources` = onboarding, `requiredMetadataKey` = `exit_offer`, `presentationDelay` 0.4 s, `closeButtonDelay` 0: the X shows from the first frame).
- The offering comes from the placement (then the fallback id), never from the current offering, and must differ from the closed one, have packages and carry the metadata flag. Otherwise nothing is shown: removing the placement in RevenueCat turns it off without a release.
- Presented by `.endurancePaywall(isPresented:)` and `.endurancePaywall(item:)` as a sibling cover after the first one finishes dismissing (never stacked). Only after `reason: close`; never after a purchase/restore or when premium. The app's `onDismiss` runs once, when the exit offer closes.
- Optional one-question survey (`PaywallExitSurvey`, 5 options + Skip, 14 languages) before the offer; answers go to analytics and to `PaywallFeedbackSink` (`PaywallExitFeedback`, no user ids, called detached, no retries).
- `PaywallSource.exitOffer`; events `exit_offer_skipped` (`reason`), `exit_offer_survey_shown`, `exit_offer_survey_answered` (`answer`), `exit_offer_survey_skipped`; every event of the exit paywall has `source: exit_offer` and `trigger_source`. New `PaywallEvent` fields `triggerSource`, `skipReason`, `answer`. New `PaywallEvent.Name` cases: switch with `default`.
- `EndurancePaywall.hasShownExitOffer` and `resetExitOffer()` for debug menus and UI tests.
- RevenueCat's own dashboard exit offers don't apply: they only fire with `presentPaywall`/`presentPaywallIfNeeded`, and the package embeds `PaywallView`.

## 0.3.0 - 2026-10-21

Link the paywall with Firebase Analytics, so funnels and retention can be split by subscription status. Additive: no call site has to change.

- `firebaseAppInstanceID` in `EndurancePaywallConfiguration` and in `EndurancePaywall.configure(apiKey:...)`, plus `EndurancePaywall.setFirebaseAppInstanceID(_:)`: sets RevenueCat's `$firebaseAppInstanceId` (`Purchases.shared.attribution.setFirebaseAppInstanceID`) once `Purchases` is configured. The package still has no Firebase dependency: the app passes `Analytics.appInstanceID()`.
- `PremiumStatus` (`free`, `trial`, `premium`) and `PremiumState.status` (`nil` until RevenueCat reports; ignores the DEBUG override).
- `premium_status` user property: `PaywallAnalytics.setUserProperty(_:forName:)` (new requirement with a default no-op implementation), `ClosurePaywallAnalytics(_:userProperty:)` and `userProperty:` in `configure(apiKey:...)`. Set only when the status changes.

## 0.2.0 - 2026-10-12

Portfolio standard (Lucas, 2026-10-12): the paywall is always a full page and the X fades in after 8 seconds. Default behavior changes; source compatible.

- **Full screen by default**: every `.endurancePaywall` modifier defaults to `style: .fullScreen` (new `PaywallPresentationStyle.standard`). `.sheet` is kept but discouraged.
- `EndurancePaywallView` applies `.interactiveDismissDisabled()`: no swipe-to-dismiss, also when presented as a sheet or embedded.
- **The package owns the X** in every phase (loading, failure, "unavailable", `unconfigured:` placeholder and the dashboard paywall). Hidden for `closeButtonDelay` seconds, then a 0.35 s fade-in; tapping it logs `paywall_closed` (`reason: close`).
- New `EndurancePaywallConfiguration.closeButtonDelay` (default `EndurancePaywallConfiguration.defaultCloseButtonDelay` = 8 s), also on `EndurancePaywall.configure(apiKey:...)`.
- Dashboard paywalls must not have their own close button (the package can't delay it). RevenueCat's default paywall (offering without a dashboard paywall) no longer shows its close button. The `has_close_button` offering metadata is no longer read.
- Placeholders passed as `unconfigured:` get the package's X: remove the mock's own X.

## 0.1.1 - 2026-10-11

- Strings in six more languages: zh-Hans, zh-Hant, nl, sv, pl, tr (informal register). The fallback close button and "unavailable" screen no longer fall back to English there. No API changes.

## 0.1.0 - 2026-10-11

First release.

- `EndurancePaywall.configure` (RevenueCat key, entitlement, fallback offering, source → placement map, premium cache, analytics).
- `EndurancePaywallView` around RevenueCatUI with a fallback X while loading, after a failure and when the offering says it has none.
- `.endurancePaywall(isPresented:source:style:onDismiss:)`, `.endurancePaywall(item:)` and the `unconfigured:` placeholder variant.
- Offering resolution: placement → current → fallback identifier.
- Standard events: `paywall_shown`, `paywall_closed` (with `reason`), `purchase_started/completed/cancelled/failed`, `restore_completed/failed`, with `source`, `offering_id`, `package_id` and `product_id`. Analytics through the nonisolated `PaywallAnalytics` protocol.
- `PremiumState` (`@Observable` + `ObservableObject`), offline cache and App Group flag for widgets, `restore()`, DEBUG override.
- `PaywallTrigger` / `PaywallTriggerPolicy`: actions before showing, cap and cooldown.
- Strings in en, es, pt-BR, de, fr, it, ja, ko.
