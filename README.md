# EndurancePaywall

One paywall for every Endurance Apptitude app: presented, resolved and measured the same way everywhere, so a change proven in one app can be carried to the rest.

- RevenueCatUI `PaywallView` (the paywall is designed in the RevenueCat dashboard), always **full page** (no swipe-to-dismiss), with the package's own X that fades in after 8 seconds. Never a dead end.
- Offering resolution: placement mapped from the `source` → **current** offering (so Experiments and Targeting work) → a fallback identifier.
- The same events in every app, with `source`, `offering_id` and `package_id`, through an injectable analytics protocol. The package does not depend on Firebase.
- Shared premium status (`@Observable` and `ObservableObject`), cached offline and optionally mirrored to an App Group for widgets.
- Rules for the automatic paywall: actions before showing, a cap and a cooldown.
- iOS 17+, Swift 6 strict concurrency. Depends only on RevenueCat `purchases-ios` (from 5.94.0).

## Install

In Xcode, go to File → Add Package Dependencies and use `https://github.com/luquidiaz/EndurancePaywall`. Add the `EndurancePaywall` product to the app target. If the app already depends on `purchases-ios`, keep the rule compatible (`from: 5.94.0`).

## Integration

### 1. Configure once at launch

```swift
import EndurancePaywall
import FirebaseAnalytics

EndurancePaywall.configure(
    apiKey: AppConfig.RevenueCat.apiKey,         // nil if the app configures Purchases itself
    entitlementId: "premium",
    fallbackOfferingId: "v2_annual_default",     // only used if there is no current offering
    placements: ["onboarding": "onboarding"],    // optional: source → RevenueCat placement
    premiumCache: PremiumCache(suiteName: "group.com.example.app"), // App Group for widgets
    closeButtonDelay: 8,                         // optional, 8 is the standard
    firebaseAppInstanceID: Analytics.appInstanceID(), // links RevenueCat ↔ Firebase (0.3.0)
    userProperty: { value, name in Analytics.setUserProperty(value, forName: name) } // premium_status (0.3.0)
) { event in
    // Nonisolated and @Sendable: may run off the main thread.
    Analytics.logEvent(event.name.rawValue, parameters: event.parameters)
}
```

Or build an `EndurancePaywallConfiguration` and pass your own `PaywallAnalytics` implementation (`setUserProperty(_:forName:)` is optional).

Configure Firebase before the paywall, so `Analytics.appInstanceID()` has a value.

### Link with Firebase (0.3.0)

- `firebaseAppInstanceID` (or `EndurancePaywall.setFirebaseAppInstanceID(_:)` later) sets RevenueCat's `$firebaseAppInstanceId` attribute. With the Firebase integration turned on in the RevenueCat dashboard, trials, conversions, renewals and cancellations reach the same GA4 user as the app events. If the app configures `Purchases` itself after `configure`, call `setFirebaseAppInstanceID` again.
- `userProperty` receives the `premium_status` user property (`free`, `trial`, `premium`; `PremiumStatus`) each time RevenueCat reports a different status. `EndurancePaywall.premium.status` has the same value (`nil` until RevenueCat answers).
- The package still doesn't import Firebase. Standard: `docs/specs/analytics-estandar.md` in the workspace.

### 2. Present it

Every modifier presents the paywall **full screen** (`fullScreenCover`) by default and the paywall disables interactive dismissal: only the X or a purchase closes it. `style: .sheet` still exists but is discouraged (portfolio standard, 2026-10-12).

```swift
// End of onboarding
OnboardingView(flow: flow) { _ in showPaywall = true }
    .endurancePaywall(isPresented: $showPaywall, source: PaywallSource.onboarding) {
        hasCompletedOnboarding = true
    }

// A locked feature
Button("Export") { if premium.isPremium { export() } else { showPaywall = true } }
    .endurancePaywall(isPresented: $showPaywall, source: "export")

// Several entry points, one presentation
.endurancePaywall(item: $paywallRequest)   // paywallRequest = PaywallRequest(source: "widget")
```

While RevenueCat isn't configured (no API key yet) the paywall shows a neutral "unavailable" screen. Pass `unconfigured:` to show your own view instead, for example a DEBUG mock. The package draws its X over it too, so the mock must not have its own:

```swift
.endurancePaywall(isPresented: $show, source: "settings", unconfigured: MockPaywallView())
```

### 3. Read premium

```swift
// @Observable apps
.environment(EndurancePaywall.premium)
@Environment(PremiumState.self) private var premium

// ObservableObject apps
@ObservedObject private var premium = EndurancePaywall.premium

premium.isPremium
await premium.restore()            // settings "Restore purchases" (logs restore_* with source settings)
premium.onChange = { isPremium in WidgetCenter.shared.reloadAllTimelines() }
#if DEBUG
premium.debugOverride = true       // screenshots; never cached
#endif
```

### 4. Automatic paywall (optional)

```swift
let trigger = PaywallTrigger(id: "birthday_added",
                             policy: PaywallTriggerPolicy(actionsBeforeShow: 2, maxShows: 3, cooldown: PaywallTriggerPolicy.days(3)))

func didAddBirthday() {
    if trigger.recordAction(isPremium: premium.isPremium, canPresent: !timerIsRunning) {
        showPaywall = true // .endurancePaywall(isPresented: $showPaywall, source: PaywallSource.automatic)
    }
}
```

The onboarding and locked features always show the paywall; only the automatic one goes through the trigger.

### 5. Exit offer (optional, 0.4.0)

Once per install, closing the **onboarding** paywall with the X opens a second paywall with the offering of the RevenueCat placement `exit_offer` (offering with metadata `{"exit_offer": true}`, different from the first one, dashboard paywall without a close button).

```swift
EndurancePaywall.configure(..., exitOffer: PaywallExitOffer())
// with the survey and the feedback API:
EndurancePaywall.configure(..., exitOffer: PaywallExitOffer(survey: PaywallExitSurvey(sink: FeedbackAPI())))
```

```swift
struct FeedbackAPI: PaywallFeedbackSink {
    func submit(_ feedback: PaywallExitFeedback) async { /* POST, see feedback-api.md */ }
}
```

Never after a purchase, never when premium, never stacked: it opens after the first cover finishes dismissing, its X is visible at once, and the app's `onDismiss` runs when it closes. Not available when embedding `EndurancePaywallView` directly. Debug: `EndurancePaywall.resetExitOffer()`.

#### Native exit offer screen (optional, 0.6.0)

Instead of the RevenueCat dashboard paywall, the package can draw the exit offer itself: brand radial gradient, a floating 🎁 (still with Reduce Motion), "Before you go: Premium, forever", the offer price from StoreKit with the regular price struck through "· one time", "No subscription. No renewals. It's yours.", a yellow "Unlock forever · {price}" button that buys the package with RevenueCat, the X from the first frame and "Restore · Terms · Privacy". 14 languages.

```swift
EndurancePaywall.configure(..., exitOffer: PaywallExitOffer(
    survey: PaywallExitSurvey(sink: FeedbackAPI()),          // optional, as before
    nativeDesign: PaywallExitOfferDesign(
        palette: .init(topHex: 0x1F6FE5, middleHex: 0x1452B5), // bottom, button (#FFD45C) and text have defaults
        title: nil,                                            // or LocalizedStringResource("exit.title") from the app
        benefits: [],                                          // optional LocalizedStringResource lines
        termsURL: AppConfig.Links.terms,
        privacyURL: AppConfig.Links.privacy
    )))
```

Prices come from the exit offering: the offer is `$rc_lifetime` (or `offerPackageId`, or the first non-reference package); the struck-through price is the package `$rc_custom_regular_lifetime` (never sold here), else the lifetime of the paywall that was closed, and only when it costs more. With no priced offer package the exit offer is skipped (`exit_offer_skipped{reason: no_offer_package}`) and not marked as shown. Same rules and events as the RevenueCat exit offer, plus `variant: native_gift`. Without `nativeDesign` nothing changes.

## Events

| Event | When | Extra parameters |
|-------|------|------------------|
| `paywall_shown` | Offering resolved (or load failed / RevenueCat not configured) | `paywall_revision` (v1 paywalls) |
| `paywall_closed` | The paywall left the screen | `reason`: `close`, `swipe` (closed without the X or a purchase, e.g. by the app), `purchased`, `restored` |
| `purchase_started` | A package was tapped | `package_id`, `product_id` |
| `purchase_completed` | Purchase finished | `package_id`, `product_id`, `is_premium` |
| `purchase_cancelled` | User cancelled the App Store sheet | `package_id`, `product_id` |
| `purchase_failed` | Purchase error | `package_id`, `product_id`, `error_code` |
| `restore_completed` | Restore finished | `is_premium` |
| `restore_failed` | Restore error | `error_code` |
| `exit_offer_skipped` | X close on an exit-offer source that didn't open it | `reason`: `already_shown`, `premium`, `no_offering`, `same_offering`, `no_packages`, `not_flagged`, `no_offer_package` (native screen, 0.6.0) |
| `exit_offer_survey_shown` / `_answered` / `_skipped` | Survey before the exit offer | `answer` (`too_expensive`, `just_trying`, `missing_feature`, `not_clear`, `other`), `trigger_source` |

All events carry `source` and, when known, `offering_id`. The exit offer's paywall events use `source: exit_offer` plus `trigger_source` (the closed paywall); the native exit offer screen (0.6.0) adds `variant: native_gift` to its events and to the survey's.

## The X

The package owns the X, in every phase: loading, failure, the "unavailable" screen, the `unconfigured:` placeholder and the dashboard paywall. Top right, 44 pt hit area, inside the safe area, light and dark, VoiceOver label "Close" in the 14 languages.

- Hidden (no taps, hidden from VoiceOver) for `closeButtonDelay` seconds, **8 by default**, then a 0.35 s fade-in. The delay starts when the paywall appears and doesn't restart when the offering finishes loading.
- Tapping it logs `paywall_closed` with `reason: close` and dismisses.
- Change the delay in the configuration (`closeButtonDelay:`), e.g. `0` in UI tests.
- Override it for one presentation (0.5.0) with `closeButton:` on any `.endurancePaywall` modifier or `PaywallRequest`: `.configured` (default, the configuration's delay), `.immediate` (X from the first frame) or `.delayed(3)`. Other presentations are unaffected.

```swift
.endurancePaywall(isPresented: $showPaywall, source: PaywallSource.onboarding, closeButton: .immediate)
```

**Dashboard paywalls must not have a close button.** The package can't delay RevenueCat's own close component, and the user would see two X. Remove it from the paywall in the RevenueCat dashboard (Paywalls v2). The package doesn't detect it; if one is left, it still works (it closes immediately, logged as `close`). Offerings without a dashboard paywall use RevenueCat's default paywall with its close button turned off.

## Concurrency

Nothing SwiftUI may evaluate while rendering is a `@MainActor`-typed closure, no `MainActor.assumeIsolated`, and no hand-made `Binding(get:set:)`. On iOS 26 SwiftUI can render on its async renderer, off the main thread, and such closures trap (the bug in EnduranceOnboarding 0.1.0). Analytics are nonisolated `@Sendable`.

## Develop

```sh
xcodebuild -scheme EndurancePaywall -destination 'generic/platform=iOS Simulator' build
xcodebuild test -scheme EndurancePaywall -destination 'platform=iOS Simulator,name=<your simulator>'
```

From the workspace root: `SIM_UDID=<udid> ./scripts/build.sh EndurancePaywall` (build + tests).

`swift build` doesn't work: the package is iOS only.
