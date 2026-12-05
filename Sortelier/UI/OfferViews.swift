import SwiftUI

/// Стартовый набор сам предлагается после первых побед: раньше он только лежал в магазине.
/// Первый раз - после уровня offer.starterLevel (5), второй - после offer.starterLevel2 (20), не раньше чем через 2 дня.
/// Уровни можно поменять удаленным конфигом.
enum StarterOffer {
    private static let defaults = UserDefaults.standard
    private static let shownKey = "starterOffer.shown"
    private static let lastKey = "starterOffer.at"

    static var levels: [Int] {
        let c = RemoteConfig.shared
        return [c.int("offer.starterLevel", 5), c.int("offer.starterLevel2", 20)]
    }

    /// После выхода из уровня на карту: пора ли показать окно.
    static func check() {
        #if DEBUG
        if UIDebug.demo { return }
        #endif
        let progress = PlayerProgress.shared
        let shown = defaults.integer(forKey: shownKey)
        guard !progress.starterBought, Store.shared.canPurchase, shown < levels.count,
              progress.isPassed(levels[shown]) else { return }
        if let last = defaults.object(forKey: lastKey) as? Date, Date().timeIntervalSince(last) < 2 * 86400 { return }
        defaults.set(shown + 1, forKey: shownKey)
        defaults.set(Date(), forKey: lastKey)
        Analytics.log("starter_offer", ["n": shown + 1, "level": progress.currentLevel])
        Analytics.log("paywall_shown", ["placement": "starter_offer", "product_id": ShopItem.starter.productId])
        withAnimation(.easeOut(duration: 0.2)) { Router.shared.starterOffer = true }
    }
}

struct StarterOfferPopup: View {
    let close: () -> Void
    @EnvironmentObject private var lang: Lang
    @ObservedObject private var store = Store.shared
    @State private var granted: Granted?
    @State private var shown = false

    var body: some View {
        ZStack {
            if let granted = granted {
                RewardPopup(title: lang.t("shop.thanks"), granted: granted, close: close)
            } else {
                Dim().onTapGesture(perform: close)
                PopupCard(title: lang.t("shop.item.starter"), close: close) {
                    VStack(spacing: 14) {
                        SpriteImage(name: "icon_gift", size: 88)
                            .scaleEffect(shown ? 1 : 0.4)
                            .rotationEffect(.degrees(shown ? 0 : -12))
                        Text(lang.t("offer.starter.text"))
                            .font(Theme.rounded(15, .semibold))
                            .foregroundColor(Theme.brown)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        RewardChips(reward: ShopItem.starter.reward, perRow: 4, tileWidth: 60)
                        Button(action: buy) {
                            ZStack {
                                if store.busy == .starter {
                                    ProgressView().tint(.white)
                                } else {
                                    Text(store.price(.starter))
                                }
                            }
                        }
                        .buttonStyle(GameButtonStyle(palette: .green))
                        .disabled(store.busy != nil)
                        .accessibilityIdentifier("offer.starter.buy")
                        Text(lang.t("shop.starter.once"))
                            .font(Theme.rounded(13, .heavy))
                            .foregroundColor(Theme.brownSoft)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .onAppear {
            Audio.shared.play(.chest)
            withAnimation(.spring(response: 0.45, dampingFraction: 0.55)) { shown = true }
        }
        .onDisappear { Analytics.log("paywall_closed", ["placement": "starter_offer", "product_id": ShopItem.starter.productId]) }
    }

    private func buy() {
        Task { @MainActor in
            switch await store.buy(.starter) {
            case let .done(result):
                Audio.shared.play(.chest)
                Haptics.success()
                Analytics.log("starter_offer_buy")
                if let result = result { granted = result } else { close() }
            case .pending:
                Toast.info(lang.t("shop.pending"), icon: "hourglass")
            case .cancelled:
                break
            case .unavailable:
                Toast.error(lang.t("shop.unavailable"))
            case .failed:
                Toast.error(lang.t("shop.failed"))
            }
        }
    }
}

/// В iCloud прогресс дальше, чем на этом устройстве: загрузить или оставить здешний.
struct CloudRestorePopup: View {
    let cloud: CloudSave.Summary
    let close: () -> Void
    @EnvironmentObject private var lang: Lang
    @EnvironmentObject private var progress: PlayerProgress

    var body: some View {
        ZStack {
            Dim()
            PopupCard(title: lang.t("cloud.title")) {
                VStack(spacing: 14) {
                    Image(systemName: "icloud.and.arrow.down.fill")
                        .font(.system(size: 54, weight: .bold))
                        .foregroundColor(Theme.orange)
                    Text(lang.t("cloud.text"))
                        .font(Theme.rounded(15, .semibold))
                        .foregroundColor(Theme.brown)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        column(lang.t("cloud.icloud"), levels: cloud.levels, stars: cloud.stars)
                        column(lang.t("cloud.device"), levels: local.levels, stars: local.stars)
                    }
                    Button(lang.t("cloud.load")) {
                        if CloudSave.restore() {
                            Toast.success(lang.t("cloud.loaded"))
                        } else {
                            Toast.error(lang.t("cloud.failed"))
                        }
                        close()
                    }
                    .buttonStyle(GameButtonStyle(palette: .green))
                    .accessibilityIdentifier("cloud.load")
                    Button(lang.t("cloud.keep")) {
                        CloudSave.decline(cloud)
                        close()
                    }
                    .buttonStyle(GameButtonStyle(palette: .paper, height: 44, fontSize: 17))
                }
            }
        }
    }

    private var local: CloudSave.Summary { CloudSave.summary(of: progress.data) }

    private func column(_ title: String, levels: Int, stars: Int) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(Theme.rounded(14, .black))
                .foregroundColor(Theme.brownSoft)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(lang.t("cloud.levels", String(levels)))
                .font(Theme.rounded(16, .black))
                .foregroundColor(Theme.brown)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(spacing: 4) {
                Image(systemName: "star.fill").foregroundColor(Theme.orange)
                Text("\(stars)").font(Theme.rounded(16, .black)).foregroundColor(Theme.brown).monospacedDigit()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(InsetBackground())
    }
}
