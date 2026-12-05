import SwiftUI

/// "Откуда ты знаешь о Sortelier?": один необязательный вопрос, чтобы понять, какие площадки приводят игроков.
/// Ответ - один из вариантов ниже, уходит в статистику как acquisition_source (событие и свойство игрока).
/// Спрашиваем один раз: после обучения (пройден уровень askLevel) и не в первый день игры. Ответ или
/// "Не сейчас" - больше не спрашиваем.
enum Acquisition {
    private static let defaults = UserDefaults.standard
    /// Ответил или пропустил: окно больше не появляется.
    static let doneKey = "acquisition.asked"
    /// Когда эта версия впервые запустилась: отсчет "не в первый день".
    static let firstSeenKey = "acquisition.firstSeen"
    /// Обучение заканчивается на 6-м уровне (карточка рецептов), спрашиваем после 8-го.
    static let askLevel = 8
    static let delayDays = 1

    /// Стабильные значения для статистики, их не переводим.
    enum Source: String, CaseIterable, Identifiable {
        case appStore = "app_store", youtube, tiktok, instagram, threads, bluesky, reddit, facebook, friend, other
        var id: String { rawValue }

        func label(_ lang: Lang) -> String {
            switch self {
            case .appStore: lang.t("acq.appStore")
            case .youtube: "YouTube"
            case .tiktok: "TikTok"
            case .instagram: "Instagram"
            case .threads: "Threads"
            case .bluesky: "Bluesky"
            case .reddit: "Reddit"
            case .facebook: "Facebook"
            case .friend: lang.t("acq.friend")
            case .other: lang.t("acq.other")
            }
        }
    }

    /// При запуске: запомнить первый день, от него считаем задержку.
    static func noteLaunch(now: Date = .now) {
        if defaults.object(forKey: firstSeenKey) == nil { defaults.set(now, forKey: firstSeenKey) }
    }

    /// Пора ли спросить: обучение пройдено, с первого запуска прошел хотя бы день и вопрос еще не задан.
    static func shouldAsk(passedAskLevel: Bool, firstSeen: Date?, done: Bool, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard passedAskLevel, !done, let firstSeen else { return false }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: firstSeen), to: calendar.startOfDay(for: now)).day ?? 0
        return days >= delayDays
    }

    /// После выхода из уровня на карту (если не показано окно стартового набора).
    static func check() {
        #if DEBUG
        if UIDebug.demo { return }
        #endif
        let router = Router.shared
        guard !router.starterOffer, router.cloudOffer == nil, !router.acquisition else { return }
        guard shouldAsk(passedAskLevel: PlayerProgress.shared.isPassed(askLevel),
                        firstSeen: defaults.object(forKey: firstSeenKey) as? Date,
                        done: defaults.bool(forKey: doneKey)) else { return }
        withAnimation(.easeOut(duration: 0.2)) { router.acquisition = true }
    }

    static func answer(_ source: Source?) {
        defaults.set(true, forKey: doneKey)
        if let source { Analytics.acquisition(source.rawValue) }
    }
}

struct AcquisitionPopup: View {
    let close: () -> Void
    @EnvironmentObject private var lang: Lang

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        ZStack {
            Dim()
            PopupCard(title: lang.t("acq.title")) {
                VStack(spacing: 12) {
                    Text(lang.t("acq.text"))
                        .font(Theme.rounded(14, .semibold))
                        .foregroundColor(Theme.brownSoft)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(Acquisition.Source.allCases) { source in
                            Button(source.label(lang)) { pick(source) }
                                .buttonStyle(GameButtonStyle(palette: .paper, height: 40, fontSize: 15, radius: 12))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .accessibilityIdentifier("acq.\(source.rawValue)")
                        }
                    }
                    Button(lang.t("acq.skip")) { pick(nil) }
                        .buttonStyle(GameButtonStyle(palette: .gray, height: 42, fontSize: 16))
                        .accessibilityIdentifier("acq.skip")
                }
            }
        }
    }

    private func pick(_ source: Acquisition.Source?) {
        Acquisition.answer(source)
        if source != nil { Toast.success(lang.t("acq.thanks")) }
        close()
    }
}
