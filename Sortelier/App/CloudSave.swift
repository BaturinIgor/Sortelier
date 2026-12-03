import Foundation

/// Копия прогресса в iCloud (key-value хранилище, до 1 МБ): прогресс не теряется при смене телефона или переустановке.
/// Файл сохранения сжимается и кладется под ключ "save", рядом краткая сводка: сколько пройдено и когда.
/// В облако пишем, только если здесь пройдено не меньше, чем там: копию, где игрок ушел дальше, не затираем.
/// Если в облаке прогресс больше, игра спрашивает, загрузить ли его (Router.cloudOffer -> CloudRestorePopup).
enum CloudSave {
    struct Summary: Equatable {
        var levels: Int
        var market: Int
        var stars: Int
        var playerId: String
        var savedAt: Double

        /// Сравниваем по пройденным уровням обеих игр, при равенстве по звездам.
        func isAhead(of other: Summary) -> Bool { (levels + market, stars) > (other.levels + other.market, other.stars) }

        var dict: [String: Any] {
            ["levels": levels, "market": market, "stars": stars, "playerId": playerId, "savedAt": savedAt]
        }

        init(levels: Int, market: Int, stars: Int, playerId: String, savedAt: Double) {
            self.levels = levels
            self.market = market
            self.stars = stars
            self.playerId = playerId
            self.savedAt = savedAt
        }

        init?(_ dict: [String: Any]?) {
            guard let d = dict, let levels = d["levels"] as? Int, let playerId = d["playerId"] as? String else { return nil }
            self.init(levels: levels, market: d["market"] as? Int ?? 0, stars: d["stars"] as? Int ?? 0,
                      playerId: playerId, savedAt: d["savedAt"] as? Double ?? 0)
        }
    }

    private static let store = NSUbiquitousKeyValueStore.default
    private static let saveKey = "save"
    private static let summaryKey = "summary"
    private static let declinedKey = "cloud.declinedPlayer"
    /// iCloud уже ответил на этой установке (или прошло 5 минут с первого запуска): можно писать.
    /// Иначе свежая установка запишет почти пустой прогресс раньше, чем скачается копия со старого телефона,
    /// и в хранилище победит последняя запись.
    private static let readyKey = "cloud.ready"
    private static let firstStartKey = "cloud.firstStart"
    private static let readyDelay: TimeInterval = 300
    private static let pushInterval: TimeInterval = 60
    private static let lock = NSLock()
    private static var lastPush = Date.distantPast
    private static var observer: NSObjectProtocol?

    static func summary(of data: SaveData) -> Summary {
        Summary(levels: data.stars.values.filter { $0 > 0 }.count,
                market: data.market.stars.values.filter { $0 > 0 }.count,
                stars: data.stars.values.reduce(0, +) + data.market.stars.values.reduce(0, +),
                playerId: data.playerId,
                savedAt: Date().timeIntervalSince1970)
    }

    static var cloudSummary: Summary? { Summary(store.dictionary(forKey: summaryKey)) }

    private static var enabled: Bool {
        #if DEBUG
        return !UIDebug.demo
        #else
        return true
        #endif
    }

    /// При запуске: подписка на изменения из iCloud и первая проверка.
    static func start() {
        guard enabled else { return }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
            ) { _ in
                markReady()
                check()
            }
        }
        if UserDefaults.standard.object(forKey: firstStartKey) == nil {
            UserDefaults.standard.set(Date(), forKey: firstStartKey)
        }
        store.synchronize()
        if cloudSummary != nil { markReady() }
        check()
    }

    /// Положить сохранение в облако. Без force - не чаще раза в минуту (сохранения идут после каждого хода).
    /// Вызывается и с очереди сохранения, поэтому под замком.
    static func push(_ data: SaveData, force: Bool = false) {
        guard enabled else { return }
        lock.lock()
        defer { lock.unlock() }
        guard force || Date().timeIntervalSince(lastPush) >= pushInterval, isReady else { return }
        let local = summary(of: data)
        if let cloud = cloudSummary, cloud.isAhead(of: local) { return }
        guard let raw = try? JSONEncoder().encode(data),
              let packed = try? (raw as NSData).compressed(using: .zlib) as Data,
              packed.count < 900_000 else { return }
        store.set(packed, forKey: saveKey)
        store.set(local.dict, forKey: summaryKey)
        lastPush = Date()
    }

    private static func markReady() { UserDefaults.standard.set(true, forKey: readyKey) }

    private static var isReady: Bool {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: readyKey) { return true }
        guard let first = defaults.object(forKey: firstStartKey) as? Date,
              Date().timeIntervalSince(first) > readyDelay else { return false }
        markReady()
        return true
    }

    /// В облаке ушли дальше, чем здесь, и игрок еще не отказался от этой копии: предлагаем загрузить.
    static func check() {
        guard enabled, let cloud = cloudSummary, store.data(forKey: saveKey) != nil else { return }
        let local = summary(of: PlayerProgress.shared.data)
        guard cloud.isAhead(of: local),
              UserDefaults.standard.string(forKey: declinedKey) != cloud.playerId else { return }
        DispatchQueue.main.async {
            guard Router.shared.cloudOffer == nil else { return }
            Analytics.log("cloud_offer", ["cloud_levels": cloud.levels, "local_levels": local.levels])
            Router.shared.cloudOffer = cloud
        }
    }

    /// Загрузить прогресс из облака. Настройки звука и язык остаются здешние.
    @discardableResult
    static func restore() -> Bool {
        guard let packed = store.data(forKey: saveKey),
              let raw = try? (packed as NSData).decompressed(using: .zlib) as Data,
              var restored = try? JSONDecoder().decode(SaveData.self, from: raw) else {
            Analytics.log("cloud_restore_fail")
            return false
        }
        let progress = PlayerProgress.shared
        restored.settings = progress.data.settings
        restored.language = progress.data.language
        progress.data = restored
        progress.save()
        progress.flushSave()
        Analytics.log("cloud_restore", ["levels": summary(of: restored).levels])
        GameCenter.sync()
        Notifications.reschedule()
        return true
    }

    /// Игрок оставил прогресс на этом устройстве: про прогресс этого игрока из облака больше не спрашиваем.
    static func decline(_ cloud: Summary) {
        UserDefaults.standard.set(cloud.playerId, forKey: declinedKey)
        Analytics.log("cloud_decline", ["cloud_levels": cloud.levels])
    }
}
