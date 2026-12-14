import Foundation
import StoreKit
import FirebaseAnalytics
import FirebaseCore
import UserMessagingPlatform

/// Анонимная статистика через Google Analytics for Firebase (как в Habits).
///
/// - Все события игры идут через `Analytics.log(имя, параметры)`: имена и ключи приводятся к правилам Firebase
///   (буквы, цифры и _, до 40 символов, до 25 параметров, строки до 100 символов).
/// - Экономика монет - стандартные события Firebase `earn_virtual_currency` / `spend_virtual_currency`
///   с источником или покупкой, покупки за деньги - `purchase` с ценой и валютой.
/// - Без GoogleService-Info.plist (сборка для SideStore, локальная и отладочная сборка) ничего не отправляется.
///   В отладке сбор включается аргументом запуска -AnalyticsDebug (с -FIRDebugEnabled события видны в DebugView).
///
/// Личных данных нет: только номера уровней, звезды, монеты и т. п. IDFA Firebase не собирает (FirebaseAnalyticsCore,
/// без AdSupport), IDFV и рекламные сигналы выключены в Info.plist. Согласие: вне Европы статистика работает всегда,
/// даже если форма Google (UMP) недоступна. В Европе, пока игрок не дал согласие в форме (цель 1 TCF - хранение
/// на устройстве), Firebase работает без идентификатора (analytics_storage = denied). Рекламные виды согласия всегда denied.
enum Analytics {
    private static var configured = false

    /// Firebase настроен (есть GoogleService-Info.plist) и это не отладочная сборка.
    static var isAvailable: Bool {
        guard Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else { return false }
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-AnalyticsDebug")
        #else
        return true
        #endif
    }

    /// Вызывается при запуске (до рекламы: согласие UMP обновит consent).
    static func start() {
        if !configured, isAvailable,
           let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
           // испорченный plist уронил бы приложение в configure(), а так просто нет статистики
           let options = FirebaseOptions(contentsOfFile: path) {
            FirebaseApp.configure(options: options)
            configured = true
            // до первого события: DevDash и отчеты GA4 оставляют только build_type = appstore
            setBuildType(receiptBuildType)
            updateConsent()
            // в Info.plist сбор выключен (FIREBASE_ANALYTICS_COLLECTION_ENABLED = false), включаем после consent
            FirebaseAnalytics.Analytics.setAnalyticsCollectionEnabled(true)
            // еще раз: пока сбор выключен, Firebase может не сохранить свойство
            setBuildType(receiptBuildType)
            refineBuildType()
            refreshUser()
        }
        log("app_open")
        noteInstall()
        // экран мог появиться раньше, чем настроился Firebase
        if let name = pendingScreen {
            pendingScreen = nil
            screen(name)
        }
    }

    // MARK: Тип сборки

    /// User property build_type: по нему в GA4 и DevDash отсекаются свои устройства.
    enum BuildType: String {
        case debug, testflight, appstore
    }

    /// Тип сборки сразу, без ожидания: AppTransaction асинхронный, а свойство нужно до первого события.
    /// У TestFlight чек называется sandboxReceipt, у ad hoc и сборок из Xcode есть embedded.mobileprovision.
    /// На iOS 15 другого способа нет.
    private static var receiptBuildType: BuildType {
        #if DEBUG || targetEnvironment(simulator)
        return .debug
        #else
        if Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil { return .testflight }
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" ? .testflight : .appstore
        #endif
    }

    /// Уточняет тип сборки по AppTransaction (iOS 16+). Если Apple не ответил, остается тип по чеку.
    private static func refineBuildType() {
        #if !DEBUG && !targetEnvironment(simulator)
        guard #available(iOS 16, *) else { return }
        Task { @MainActor in
            guard let result = try? await AppTransaction.shared else { return }
            switch result {
            case .verified(let transaction), .unverified(let transaction, _):
                setBuildType(transaction.environment == .production ? .appstore : .testflight)
            }
        }
        #endif
    }

    private static func setBuildType(_ type: BuildType) {
        FirebaseAnalytics.Analytics.setUserProperty(type.rawValue, forName: "build_type")
    }

    // MARK: Согласие

    /// Согласие из формы Google (UMP). Вызывается при запуске и после каждого ответа в форме.
    static func updateConsent() {
        guard configured else { return }
        FirebaseAnalytics.Analytics.setConsent([
            .analyticsStorage: storageAllowed ? .granted : .denied,
            .adStorage: .denied,
            .adUserData: .denied,
            .adPersonalization: .denied,
        ])
    }

    /// Можно ли хранить идентификатор статистики. Анонимная статистика не зависит от рекламы:
    /// вне Европы - всегда да, в Европе - только если в форме Google дано согласие на цель 1 TCF.
    /// Если UMP не ответил (первый запуск, нет сети, Google недоступен), Европа определяется по региону устройства:
    /// раньше неответ UMP считался отказом, и у игроков без доступа к Google статистика пропадала целиком.
    static var storageAllowed: Bool {
        let defaults = UserDefaults.standard
        let purposeOne = (defaults.string(forKey: "IABTCF_PurposeConsents") ?? "").first == "1"
        switch ConsentInformation.shared.consentStatus {
        case .notRequired:
            return true
        case .obtained:
            guard defaults.integer(forKey: "IABTCF_gdprApplies") == 1 else { return true }
            return purposeOne
        case .required:
            // Европа, форма еще не заполнена
            return false
        default:
            // ответа UMP нет: в прошлые запуски форма могла быть заполнена, иначе решает регион
            if defaults.object(forKey: "IABTCF_gdprApplies") != nil {
                return defaults.integer(forKey: "IABTCF_gdprApplies") != 1 || purposeOne
            }
            return !isConsentRegion
        }
    }

    /// Регион устройства, где для идентификатора на устройстве нужно согласие: ЕЭЗ, Великобритания, Швейцария.
    static var isConsentRegion: Bool {
        let region: String?
        if #available(iOS 16, *) {
            region = Locale.current.region?.identifier
        } else {
            region = Locale.current.regionCode
        }
        // регион неизвестен - осторожно, как в Европе
        guard let region else { return true }
        return consentRegions.contains(region.uppercased())
    }

    private static let consentRegions: Set<String> = [
        "AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE", "IT", "LV", "LT",
        "LU", "MT", "NL", "PL", "PT", "RO", "SK", "SI", "ES", "SE", // ЕС
        "IS", "LI", "NO", // ЕЭЗ
        "GB", "CH",
    ]

    // MARK: События

    static func log(_ event: String, _ params: [String: Any] = [:]) {
        #if DEBUG
        print("[analytics]", event, params)
        #endif
        guard configured else { return }
        FirebaseAnalytics.Analytics.logEvent(firebaseName(event), parameters: firebaseParameters(params))
    }

    private static var pendingScreen: String?

    /// Показ основного экрана: стандартное событие screen_view с screen_name.
    static func screen(_ name: String) {
        guard configured else {
            pendingScreen = name
            return
        }
        log(AnalyticsEventScreenView, [AnalyticsParameterScreenName: name, AnalyticsParameterScreenClass: name])
    }

    private static var minigameStart: [String: Date] = [:]

    /// Игрок вошел в мини-игру (pantry, market, big_recipe, garden): screen_view и время входа.
    static func minigameOpen(_ name: String) {
        minigameStart[name] = Date()
        screen(name)
    }

    /// Игрок вышел из мини-игры: minigame_close с game и seconds (сколько играл).
    static func minigameClose(_ name: String) {
        guard let start = minigameStart.removeValue(forKey: name) else { return }
        log("minigame_close", ["game": name, "seconds": Int(Date().timeIntervalSince(start))])
    }

    /// Обучение - карточки на первых уровнях (basics на 1-м, patience на 2-м, recipes на 6-м).
    static let onboardingIntros = ["basics", "patience", "recipes"]

    /// Игрок впервые закрыл карточку обучения: onboarding_step, после последней - onboarding_completed.
    /// Пропустить обучение в игре нельзя, поэтому onboarding_skipped не отправляется.
    static func introSeen(_ kind: String) {
        guard let index = onboardingIntros.firstIndex(of: kind) else { return }
        log("onboarding_step", ["step": index + 1, "step_name": kind])
        if index == onboardingIntros.count - 1 { log("onboarding_completed") }
    }

    /// Отзыв действительно ушел к отправке: channel - mailto (письмо открылось в почте).
    static func feedbackSent(channel: String) {
        log("feedback_sent", ["channel": channel])
    }

    /// Ответ на "Откуда ты знаешь о Sortelier?": событие и свойство игрока acquisition_source
    /// (значения как в каталоге DevDash: app_store, youtube, tiktok, instagram, threads, bluesky, reddit, facebook, friend, other).
    static func acquisition(_ source: String) {
        log("acquisition_source", ["source": source])
        guard configured else { return }
        FirebaseAnalytics.Analytics.setUserProperty(source, forName: "acquisition_source")
    }

    private static let installedKey = "analytics.installed"

    /// app_installed из общего минимума: один раз, на первом запуске. Тем, кто обновился с прогрессом, не шлем.
    private static func noteInstall() {
        let defaults = UserDefaults.standard
        guard configured, !defaults.bool(forKey: installedKey) else { return }
        defaults.set(true, forKey: installedKey)
        if !PlayerProgress.shared.isPassed(1) { log("app_installed") }
    }

    /// Получены монеты. source - откуда: level_win, market_win, double_coins, chest, purchase...
    static func earned(_ coins: Int, source: String) {
        guard coins > 0 else { return }
        log(AnalyticsEventEarnVirtualCurrency, [AnalyticsParameterVirtualCurrencyName: "coins",
                                                AnalyticsParameterValue: coins, "source": source])
    }

    /// Потрачены монеты. item - на что: booster_hint, continue, m3_moves, kitchen_unlock...
    static func spent(_ coins: Int, item: String) {
        guard coins > 0 else { return }
        log(AnalyticsEventSpendVirtualCurrency, [AnalyticsParameterVirtualCurrencyName: "coins",
                                                 AnalyticsParameterValue: coins, AnalyticsParameterItemName: item])
    }

    /// Покупка за деньги: стандартное событие purchase с ценой и валютой (для дохода в Firebase).
    static func purchase(_ product: Product, item: String) {
        log(AnalyticsEventPurchase, [
            AnalyticsParameterValue: NSDecimalNumber(decimal: product.price).doubleValue,
            AnalyticsParameterCurrency: product.priceFormatStyle.currencyCode,
            AnalyticsParameterItemID: product.id,
            AnalyticsParameterItemName: item,
        ])
    }

    /// Свойства игрока для разрезов: до какого уровня дошел, VIP, открыт ли "3 в ряд".
    static func setUser(level: Int, vip: Bool, marketOpen: Bool) {
        guard configured else { return }
        FirebaseAnalytics.Analytics.setUserProperty(String(level), forName: "max_level")
        FirebaseAnalytics.Analytics.setUserProperty(vip ? "1" : "0", forName: "is_vip")
        FirebaseAnalytics.Analytics.setUserProperty(marketOpen ? "1" : "0", forName: "market_open")
    }

    /// Свойства игрока по текущему прогрессу: при запуске и после побед.
    static func refreshUser() {
        guard configured else { return }
        let p = PlayerProgress.shared
        setUser(level: p.currentLevel, vip: p.isVIP, marketOpen: p.marketUnlocked)
    }

    // MARK: Правила Firebase

    /// "levelWin" и "level.win" -> "level_win": Firebase разрешает только буквы, цифры и _, до 40 символов.
    static func firebaseName(_ name: String) -> String {
        var result = ""
        var previous: Character = "_"
        for char in name {
            defer { previous = char }
            if char == "." || char == "-" || char == " " {
                if !result.hasSuffix("_") { result.append("_") }
            } else if char.isUppercase {
                if !result.isEmpty && !result.hasSuffix("_") && (previous.isLowercase || previous.isNumber) { result.append("_") }
                result.append(contentsOf: char.lowercased())
            } else if char.isLetter || char.isNumber || char == "_" {
                result.append(char)
            }
        }
        // имя должно начинаться с буквы
        while let first = result.first, !first.isLetter { result.removeFirst() }
        return String(result.prefix(40))
    }

    /// Параметры для Firebase: не больше 25, строки до 100 символов, флаги как 0/1.
    static func firebaseParameters(_ payload: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in payload.sorted(by: { $0.key < $1.key }).prefix(25) {
            let name = firebaseName(key)
            switch value {
            case let flag as Bool: result[name] = flag ? 1 : 0
            case let number as Int: result[name] = number
            case let number as Double: result[name] = number
            case let text as String: result[name] = String(text.prefix(100))
            // другие типы не отправляем: их текстовое описание могло бы унести лишнее
            default: continue
            }
        }
        return result
    }
}
