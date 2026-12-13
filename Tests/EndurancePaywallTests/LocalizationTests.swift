import Foundation
import Testing
@testable import EndurancePaywall

@Suite("Localization")
struct LocalizationTests {

    static let languages = [
        "en", "es", "pt-BR", "de", "fr", "it", "ja", "ko",
        "zh-Hans", "zh-Hant", "nl", "sv", "pl", "tr"
    ]
    static let keys = ["paywall.close", "paywall.unavailable.title", "paywall.unavailable.message",
                       "paywall.exit.survey.title", "paywall.exit.survey.question", "paywall.exit.survey.skip"]
        + PaywallExitSurveyOption.allCases.map(\.titleKey)
        + ["paywall.exit.native.title", "paywall.exit.native.one_time", "paywall.exit.native.one_time_purchase",
           "paywall.exit.native.subtitle", "paywall.exit.native.cta", "paywall.exit.native.restore",
           "paywall.exit.native.terms", "paywall.exit.native.privacy", "paywall.exit.native.price_a11y",
           "paywall.exit.native.error.title", "paywall.exit.native.error.purchase",
           "paywall.exit.native.error.restore", "paywall.exit.native.restore_none", "paywall.exit.native.ok"]

    @Test(arguments: languages)
    func everyPackageStringIsTranslated(language: String) throws {
        let path = try #require(
            Bundle.module.path(forResource: language, ofType: "lproj")
                ?? Bundle.module.path(forResource: language.replacingOccurrences(of: "-", with: "_"), ofType: "lproj"),
            "missing \(language).lproj"
        )
        let bundle = try #require(Bundle(path: path))
        for key in Self.keys {
            let value = bundle.localizedString(forKey: key, value: "__missing__", table: nil)
            #expect(value != "__missing__" && value != key, "\(language): \(key)")
        }
    }
}
