import GameKit
import UIKit

/// Game Center: две таблицы (звезды основной игры и звезды "3 в ряд") и достижения за кухни и рынок.
/// Вход тихий: окно входа iOS не всплывает при запуске, его покажет кнопка Game Center в настройках.
/// Идентификаторы совпадают с tools/appstore/gamecenter.py (там они заводятся в App Store Connect).
enum GameCenter {
    enum Board {
        static let stars = "sortelier.stars"
        static let market = "sortelier.market"
        static let all = [stars, market]
    }

    /// Достижения "3 в ряд": пройдено уровней рынка.
    static let marketMilestones = [100, 300, 600]

    static func kitchenAchievement(_ biome: Int) -> String { "sortelier.kitchen\(biome)" }
    static func marketAchievement(_ levels: Int) -> String { "sortelier.market\(levels)" }

    private static var signInController: UIViewController?
    private static let defaults = UserDefaults.standard
    private static let reportedKey = "gc.reported"

    static var isSignedIn: Bool { GKLocalPlayer.local.isAuthenticated }

    /// Вызывается при запуске. Если игрок не вошел, iOS отдает окно входа: держим его до нажатия кнопки.
    static func start() {
        #if DEBUG
        if UIDebug.demo { return }
        #endif
        GKLocalPlayer.local.authenticateHandler = { controller, error in
            if let controller = controller {
                signInController = controller
                return
            }
            signInController = nil
            if GKLocalPlayer.local.isAuthenticated {
                Analytics.log("gc_signed_in")
                sync(force: true)
            } else if let error = error {
                Analytics.log("gc_auth_fail", ["code": (error as NSError).code])
            }
        }
    }

    /// Кнопка в настройках: вошел - открываем Game Center, нет - окно входа (или настройки, если iOS окно не дала).
    static func open() {
        Analytics.log("gc_open", ["signed_in": isSignedIn ? 1 : 0])
        guard let top = topController() else { return }
        if isSignedIn {
            let vc = GKGameCenterViewController(state: .dashboard)
            vc.gameCenterDelegate = Dismisser.shared
            top.present(vc, animated: true)
        } else if let controller = signInController {
            top.present(controller, animated: true)
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    /// Текущие значения: очки таблиц и проценты достижений.
    static func values() -> [String: Int] {
        let progress = PlayerProgress.shared
        let levels = LevelStore.shared.levels
        let marketLevels = MarketCatalog.shared.levels
        let marketPassed = marketLevels.filter { progress.marketPassed($0.id) }.count
        var values: [String: Int] = [
            Board.stars: levels.reduce(0) { $0 + progress.stars($1.id) },
            Board.market: marketLevels.reduce(0) { $0 + progress.marketStars($1.id) },
        ]
        for biome in 1...Biomes.playable {
            let ids = levels.filter { $0.biome == biome }.map(\.id)
            guard !ids.isEmpty else { continue }
            values[kitchenAchievement(biome)] = ids.filter { progress.isPassed($0) }.count * 100 / ids.count
        }
        for milestone in marketMilestones {
            values[marketAchievement(milestone)] = min(100, marketPassed * 100 / milestone)
        }
        return values
    }

    /// Отправить очки и достижения: только то, что выросло с прошлой отправки (force - все заново, после входа).
    static func sync(force: Bool = false) {
        guard GKLocalPlayer.local.isAuthenticated else { return }
        let current = values()
        let reported = force ? [:] : (defaults.dictionary(forKey: reportedKey) as? [String: Int] ?? [:])
        let changed = current.filter { $0.value > 0 && reported[$0.key] != $0.value }
        guard !changed.isEmpty else { return }

        for board in Board.all {
            guard let score = changed[board] else { continue }
            GKLeaderboard.submitScore(score, context: 0, player: GKLocalPlayer.local, leaderboardIDs: [board]) { _ in }
        }
        let achievements = changed.filter { !Board.all.contains($0.key) }.map { id, percent -> GKAchievement in
            let a = GKAchievement(identifier: id)
            a.percentComplete = Double(percent)
            a.showsCompletionBanner = percent >= 100
            return a
        }
        if !achievements.isEmpty {
            GKAchievement.report(achievements) { _ in }
        }
        defaults.set(reported.merging(changed) { $1 }, forKey: reportedKey)
    }

    private static func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    private final class Dismisser: NSObject, GKGameCenterControllerDelegate {
        static let shared = Dismisser()
        func gameCenterViewControllerDidFinish(_ controller: GKGameCenterViewController) {
            controller.dismiss(animated: true)
        }
    }
}
