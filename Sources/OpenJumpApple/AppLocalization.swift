#if os(iOS)
import Foundation
import SwiftUI
import OpenJumpCore

struct AppText {
    static let supported = ["es", "es-419", "en", "fr", "de", "pt-BR", "pt-PT", "it", "tr", "pl", "ja", "ko", "hi", "zh-Hans"]
    static func string(_ key: String, language: AppLanguage) -> String {
        let preferred: String
        if let identifier = language.localeIdentifier { preferred = identifier }
        else {
            preferred = Bundle.preferredLocalizations(from: supported, forPreferences: Locale.preferredLanguages).first
                ?? Locale.current.language.languageCode?.identifier ?? "en"
        }
        let exact = bundle(preferred)
        let base = bundle(String(preferred.split(separator: "-").first ?? "en"))
        let english = bundle("en")
        for candidate in [exact, base, english].compactMap({ $0 }) {
            let value = candidate.localizedString(forKey: key, value: nil, table: nil)
            if value != key { return value }
        }
        return english?.localizedString(forKey: "metric.generic", value: "Recorded metric", table: nil) ?? "Recorded metric"
    }
    private static func bundle(_ identifier: String) -> Bundle? {
        guard let path = Bundle.main.path(forResource: identifier, ofType: "lproj")
            ?? Bundle.module.path(forResource: identifier, ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }
}

extension View {
    func appLocale(_ language: AppLanguage) -> some View {
        environment(\.locale, language.localeIdentifier.map(Locale.init(identifier:)) ?? .current)
    }
}

extension SavedProtocol {
    var titleKey: String { "protocol.\(rawValue)" }
}

func displayError(_ error: Error, language: AppLanguage) -> String {
    if StorageFailureClassifier.isOutOfSpace(error) {
        return AppText.string("error.storageFull", language: language)
    }
    if let store = error as? StoreError {
        switch store {
        case .lastActiveAthlete: return AppText.string("error.lastAthlete", language: language)
        case .inactiveOwner: return AppText.string("error.archivedAthlete", language: language)
        case .notFound: return AppText.string("error.notFound", language: language)
        default: return AppText.string("error.save", language: language)
        }
    }
    if let model = error as? AppModelError, model == .invalidAnthropometrics {
        return AppText.string("error.invalidNumber", language: language)
    }
    return AppText.string("error.save", language: language)
}

func metricName(_ key: String, language: AppLanguage) -> String {
    let keys = ["HEIGHT_CM", "JUMP_HEIGHT", "FLIGHT_TIME_MS", "TAKEOFF_VELOCITY_MPS", "MEAN_HORIZONTAL_VELOCITY_MPS", "TIME_TO_TAKEOFF_MS", "CONTACT_TIME_MS", "RSI_MOD", "RSI", "DISTANCE_M", "DISTANCE_CM", "ASYMMETRY_PERCENT", "BEST_FIVE_RSI_MEAN", "ESTIMATED_PEAK_POWER_SAYERS_W", "ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG", "ESTIMATED_POTENTIAL_ENERGY_J", "ESTIMATED_TAKEOFF_KINETIC_ENERGY_J", "ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS", "RELATIVE_JUMP_HEIGHT_PERCENT", "RELATIVE_HORIZONTAL_DISTANCE_PERCENT", "SAYERS_POWER_W", "POWER"]
    let normalized = key.uppercased()
    return AppText.string(keys.contains(normalized) ? "metric.\(normalized)" : "metric.generic", language: language)
}

#endif
