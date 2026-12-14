import SwiftUI

@main
struct SortelierApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var progress = PlayerProgress.shared
    @StateObject private var lang = Lang.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        UIDebug.prepare()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(progress)
                .environmentObject(lang)
                .environment(\.layoutDirection, lang.direction)
                .statusBarHidden()
                .onAppear {
                    Analytics.start()
                    Acquisition.noteLaunch()
                    RemoteConfig.shared.refresh(force: true)
                    Audio.shared.start()
                    Store.shared.start()
                    PlayerProgress.shared.ensureWelcomeStart()
                    Ads.shared.start()
                    GameCenter.start()
                    CloudSave.start()
                }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                Audio.shared.resume()
                RemoteConfig.shared.refresh()
                Notifications.clearDelivered()
            case .background:
                PlayerProgress.shared.flushSave()
                Notifications.reschedule()
            default:
                break
            }
        }
    }
}

struct LevelLaunch: Identifiable {
    let id = UUID()
    let level: LevelData
    var mode: PlayMode = .main
}

struct RootView: View {
    @State private var launch: LevelLaunch?
    @State private var splash = RootView.showsSplash
    @ObservedObject private var router = Router.shared
    @EnvironmentObject private var progress: PlayerProgress
    @EnvironmentObject private var lang: Lang

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                switch router.tab {
                case .map: MapView(play: play).onAppear { Analytics.screen("map") }
                case .shop: ShopScreen().onAppear { Analytics.screen("shop") }
                case .events: EventsHub(play: play).onAppear { Analytics.screen("events") }
                case .album: AlbumScreen().onAppear { Analytics.screen("album") }
                case .kitchen: KitchenHub().onAppear { Analytics.screen("kitchen") }
                }
            }
            .transition(.opacity)
            .fullScreenCover(isPresented: $router.merge) {
                MergeView(close: { router.merge = false })
                    .onAppear { Analytics.minigameOpen("pantry") }
                    .onDisappear { Analytics.minigameClose("pantry") }
                    .statusBarHidden()
                    .environmentObject(PlayerProgress.shared)
                    .environmentObject(Lang.shared).environment(\.layoutDirection, Lang.shared.direction)
            }
            Color.clear
                .fullScreenCover(isPresented: $router.market) {
                    MarketMapView(close: { router.market = false })
                        .onAppear { Analytics.minigameOpen("market") }
                    .onDisappear { Analytics.minigameClose("market") }
                        .statusBarHidden()
                        .environmentObject(PlayerProgress.shared)
                        .environmentObject(Lang.shared).environment(\.layoutDirection, Lang.shared.direction)
                }
            Color.clear
                .fullScreenCover(isPresented: $router.recipe) {
                    BigRecipeView(close: { router.recipe = false })
                        .onAppear { Analytics.minigameOpen("big_recipe") }
                    .onDisappear { Analytics.minigameClose("big_recipe") }
                        .statusBarHidden()
                        .environmentObject(PlayerProgress.shared)
                        .environmentObject(Lang.shared).environment(\.layoutDirection, Lang.shared.direction)
                }
            Color.clear
                .fullScreenCover(isPresented: $router.garden) {
                    GardenView(close: { router.garden = false })
                        .onAppear { Analytics.minigameOpen("garden") }
                    .onDisappear { Analytics.minigameClose("garden") }
                        .statusBarHidden()
                        .environmentObject(PlayerProgress.shared)
                        .environmentObject(Lang.shared).environment(\.layoutDirection, Lang.shared.direction)
                }
            MainTabBar()
            if router.jar {
                JarPopup { router.jar = false }.zIndex(6)
            }
            if router.settings {
                SettingsScreen()
                    .onAppear { Analytics.screen("settings") }
                    .transition(.move(edge: .trailing))
                    .zIndex(5)
            }
            // на рынке окно жизней показывает сам экран рынка (он открыт поверх)
            if router.lives && !router.market {
                LivesPopup { router.lives = false }.zIndex(6)
            }
            if router.streak {
                StreakPopup { router.streak = false }.zIndex(6)
            }
            if router.starterOffer {
                StarterOfferPopup { withAnimation(.easeOut(duration: 0.2)) { router.starterOffer = false } }.zIndex(7)
            }
            if router.acquisition && !splash {
                AcquisitionPopup { withAnimation(.easeOut(duration: 0.2)) { router.acquisition = false } }.zIndex(7)
            }
            if let cloud = router.cloudOffer, !splash {
                CloudRestorePopup(cloud: cloud) { router.cloudOffer = nil }.zIndex(8)
            }
            if splash {
                SplashView(hold: RootView.holdsSplash) {
                    splash = false
                    openPendingPush()
                }
                .zIndex(50)
            }
        }
        .environmentObject(router)
        .fullScreenCover(item: $launch) { item in
            LevelHost(level: item.level, mode: item.mode, close: {
                launch = nil
                Audio.shared.setTrack(Biomes.music(PlayerProgress.shared.mapBiome))
                // окно стартового набора - уже на карте, после того как уровень закрылся
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    StarterOffer.check()
                    // вопрос "Откуда ты знаешь о Sortelier?" - только если окно набора не открылось
                    Acquisition.check()
                }
            })
                .statusBarHidden()
                .environmentObject(PlayerProgress.shared)
                .environmentObject(Lang.shared).environment(\.layoutDirection, Lang.shared.direction)
                .environmentObject(Router.shared)
        }
        .onAppear {
            #if DEBUG
            UIDebug.apply(router)
            if let launch = UIDebug.levelLaunch() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { play(launch.level, launch.mode) }
            }
            if let route = UIDebug.value("uiPush").flatMap(PushRoute.init(rawValue:)) {
                router.pendingPush = route
            }
            #endif
            openPendingPush()
        }
        .onChange(of: router.pendingPush) { _ in openPendingPush() }
    }

    /// Переход по напоминанию: после заставки и только если игрок не посреди уровня
    /// (уровни основной игры и рынка открыты поверх всего, их не прерываем).
    private func openPendingPush() {
        guard !splash, let route = router.pendingPush else { return }
        router.pendingPush = nil
        guard launch == nil, !router.market else { return }
        router.show(route)
    }

    /// Заставка при запуске. В отладочной сборке для снимков CI ее нет, если не попросили -uiSplash.
    static var showsSplash: Bool {
        #if DEBUG
        let args = UIDebug.args
        if args.contains("-uiSplash") { return true }
        return !args.contains { $0.hasPrefix("-ui") }
        #else
        return true
        #endif
    }

    static var holdsSplash: Bool {
        #if DEBUG
        return UIDebug.flag("uiSplash")
        #else
        return false
        #endif
    }

    private func play(_ level: LevelData, _ mode: PlayMode) {
        launch = LevelLaunch(level: level, mode: mode)
    }
}
