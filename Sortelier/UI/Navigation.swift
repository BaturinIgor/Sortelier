import SwiftUI

/// Вкладки нижней панели.
enum AppTab: String, CaseIterable, Identifiable {
    case shop, events, map, album, kitchen

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .shop: return "coins_bag"
        case .events: return "icon_ticket"
        case .map: return "icon_map"
        case .album: return "icon_cards"
        case .kitchen: return "icon_book"
        }
    }
}

/// Разделы вкладки "Ивенты".
enum EventsSection: String, CaseIterable, Identifiable {
    case events, challenges, quests
    var id: String { rawValue }
}

/// Разделы магазина: выгодные предложения, монеты, бустеры основной игры, бустеры мини-игры "3 в ряд".
enum ShopSection: String, CaseIterable, Identifiable {
    case offers, coins, boosters, market
    var id: String { rawValue }
}

/// Разделы вкладки "Кухня".
enum KitchenSection: String, CaseIterable, Identifiable {
    case book, achievements, backgrounds
    var id: String { rawValue }
}

/// Куда смотрит игрок: вкладка, раздел внутри нее и открытые поверх экраны.
final class Router: ObservableObject {
    static let shared = Router()

    @Published var tab: AppTab = .map
    @Published var eventsSection: EventsSection = .events
    @Published var kitchenSection: KitchenSection = .book
    @Published var shopSection: ShopSection = .offers
    @Published var settings = false
    @Published var lives = false
    @Published var streak = false
    @Published var merge = false
    @Published var market = false
    @Published var recipe = false
    @Published var garden = false
    @Published var jar = false
    @Published var language = false
    /// Сколько окон открыто поверх экрана: нижняя панель затемняется.
    @Published var modalCount = 0
    /// Напоминание, по которому открыли игру: ждет, пока уйдет заставка.
    @Published var pendingPush: PushRoute?
    /// В iCloud прогресс дальше, чем здесь: окно с вопросом, загрузить ли его.
    @Published var cloudOffer: CloudSave.Summary?
    /// Предложение стартового набора после первых побед.
    @Published var starterOffer = false
    /// 1.3.1: вопрос "Откуда ты знаешь о Sortelier?" (один раз).
    @Published var acquisition = false

    func open(_ tab: AppTab) {
        guard tab != self.tab else { return }
        Audio.shared.play(.button, volume: 0.5)
        withAnimation(.easeInOut(duration: 0.18)) { self.tab = tab }
    }

    func open(_ section: EventsSection) {
        eventsSection = section
        open(AppTab.events)
    }

    func open(_ section: KitchenSection) {
        kitchenSection = section
        open(AppTab.kitchen)
    }

    /// Открыть экран, о котором напоминание. Окна поверх карты закрываем; полноэкранный огород
    /// показываем чуть позже, если перед ним закрылся другой полноэкранный экран.
    func show(_ route: PushRoute) {
        let hadCover = merge || recipe || garden
        settings = false
        language = false
        lives = false
        streak = false
        jar = false
        merge = false
        recipe = false
        garden = false
        switch route {
        case .map:
            tab = .map
        case .streak:
            tab = .map
            streak = true
        case .challenges:
            eventsSection = .challenges
            tab = .events
        case .happyHour:
            eventsSection = .events
            tab = .events
        case .garden:
            tab = .map
            guard PlayerProgress.shared.marketUnlocked else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + (hadCover ? 0.6 : 0.1)) { self.garden = true }
        }
    }

    func open(_ section: ShopSection) {
        shopSection = section
        open(AppTab.shop)
    }

    /// Ведет туда, где выполняется задание на этот счетчик: карта, испытания, кладовая, рынок и так далее.
    func go(to stat: Stat) {
        let route = TaskRoute.of(stat)
        if route.needsMarket && !PlayerProgress.shared.marketUnlocked {
            Toast.info(Lang.shared.t("task.go.locked", MarketBalance.unlockLevel), icon: "lock.fill")
            open(AppTab.map)
            return
        }
        settings = false
        lives = false
        streak = false
        jar = false
        switch route {
        case .map: open(AppTab.map)
        case .challenges: open(EventsSection.challenges)
        case .events: open(EventsSection.events)
        case .album: open(AppTab.album)
        case .book: open(KitchenSection.book)
        case .backgrounds: open(KitchenSection.backgrounds)
        case .pantry: merge = true
        case .market: market = true
        case .recipe: recipe = true
        case .garden: garden = true
        }
    }
}

/// Где выполняется задание или ачивка на счетчик.
enum TaskRoute {
    case map, challenges, events, album, book, backgrounds, pantry, market, recipe, garden

    static func of(_ stat: Stat) -> TaskRoute {
        switch stat {
        case .levelsWon, .served, .tips, .dishes, .triples, .threeStars, .maxCombo, .boostersUsed,
             .gourmets, .coinsEarned, .chefBest, .streakBest, .reviews:
            return .map
        case .dailyDone, .weeklyDone, .weeklyLevels, .medals: return .challenges
        case .eventRewards, .raceWins: return .events
        case .chests, .albumCards, .booksDone, .rareCards: return .album
        case .cards: return .book
        case .kitchens: return .backgrounds
        case .merges, .mergeOrders: return .pantry
        case .marketWins: return .market
        case .recipeSteps: return .recipe
        case .harvests: return .garden
        }
    }

    /// Рынок, Большой рецепт и огород открываются вместе с рынком.
    var needsMarket: Bool { self == .market || self == .recipe || self == .garden }
}

// MARK: - Нижняя панель

struct MainTabBar: View {
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var progress: PlayerProgress
    @EnvironmentObject private var lang: Lang

    static let height: CGFloat = 70

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppTab.allCases) { tab in item(tab) }
        }
        .padding(.horizontal, 6)
        .frame(height: Self.height)
        .background(
            WoodBackground()
                .overlay(Rectangle().fill(Theme.woodDark).frame(height: 4), alignment: .top)
                .ignoresSafeArea(edges: .bottom)
                .shadow(color: .black.opacity(0.3), radius: 6, y: -2)
        )
        .overlay(
            Color.black.opacity(router.modalCount > 0 ? 0.5 : 0)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(router.modalCount > 0)
                .animation(.easeInOut(duration: 0.2), value: router.modalCount > 0)
        )
    }

    private func item(_ tab: AppTab) -> some View {
        let active = router.tab == tab
        return Button { router.open(tab) } label: {
            VStack(spacing: 1) {
                SpriteImage(name: tab.icon, size: active ? 52 : 40)
                    .offset(y: active ? -14 : 0)
                    .padding(.bottom, active ? -14 : 0)
                StrokeText(text: lang.t("tab." + tab.rawValue), size: 11, weight: .heavy, color: active ? .white : Color(red: 1.0, green: 0.91, blue: 0.76),
                           stroke: Theme.woodDark, width: 1.2, drop: 1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.height - 6)
            .background(
                Group {
                    if active {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.woodDark).offset(y: 3)
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(RadialGradient(colors: [Color(red: 1.0, green: 0.85, blue: 0.45), Color(red: 0.95, green: 0.64, blue: 0.23)],
                                                     center: .init(x: 0.5, y: 0.35), startRadius: 2, endRadius: 50))
                            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.woodEdge, lineWidth: 3)
                        }
                        .padding(.top, -8)
                    }
                }
            )
            .overlay(alignment: .topTrailing) {
                badge(tab).offset(x: -6, y: active ? -10 : 2)
            }
        }
        .buttonStyle(PressScaleStyle())
    }

    @ViewBuilder
    private func badge(_ tab: AppTab) -> some View {
        switch tab {
        case .shop:
            if progress.shopNudge { BadgeDot() }
        case .events:
            if progress.eventsClaimable || (progress.welcomeActive && progress.questsClaimable) || !progress.dailyDone() {
                BadgeDot()
            }
        case .map:
            EmptyView()
        case .album:
            if progress.chestsWaiting > 0 {
                CountBadge(count: progress.chestsWaiting)
            } else if progress.albumClaimable {
                BadgeDot()
            }
        case .kitchen:
            if progress.achievementsClaimable || progress.bookClaimable { BadgeDot() }
        }
    }
}

/// Кружок с числом: сундуки к открытию.
struct CountBadge: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(Theme.rounded(12, .black))
            .foregroundColor(.white)
            .padding(.horizontal, 6)
            .frame(minWidth: 22, minHeight: 22)
            .background(Capsule().fill(Theme.red))
            .overlay(Capsule().strokeBorder(Color.white, lineWidth: 2))
    }
}

// MARK: - Экран с шапкой

/// Деревянная шапка: назад, заголовок, монеты. Закреплена и не уезжает при прокрутке.
struct ScreenHeader: View {
    let title: String
    var back: (() -> Void)?
    var coins = true
    @EnvironmentObject private var router: Router

    var body: some View {
        HStack(spacing: 10) {
            if let back = back {
                Button {
                    Audio.shared.play(.button, volume: 0.6)
                    back()
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.woodDark).offset(y: 3)
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 1.0, green: 0.91, blue: 0.76))
                        RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.woodEdge, lineWidth: 3)
                        BackArrowShape()
                            .stroke(Theme.woodEdge, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                            .frame(width: 14, height: 18)
                            .flipsForRightToLeftLayoutDirection(true)
                    }
                    .frame(width: 42, height: 42)
                }
                .buttonStyle(PressScaleStyle())
            }
            StrokeText(text: title, size: 25, weight: .black, color: Color(red: 1.0, green: 0.96, blue: 0.86),
                       stroke: Theme.woodDark, width: 2, drop: 3, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
            if coins {
                Button { router.open(ShopSection.coins) } label: { CoinsPill() }
                    .buttonStyle(PressScaleStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .background(
            WoodBackground()
                .overlay(Rectangle().fill(Theme.woodDark).frame(height: 4), alignment: .bottom)
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                .ignoresSafeArea(edges: .top)
        )
    }
}

/// Экран меню: размытый фон кухни, закрепленная шапка, прокрутка, отступ под нижнюю панель.
struct ScreenScaffold<Content: View>: View {
    let title: String
    var back: (() -> Void)?
    var coins = true
    var tabBar = true
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            KitchenBackground(blurred: true)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        content
                        Color.clear.frame(height: 1).id("screenBottom")
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 14)
                    .padding(.bottom, tabBar ? MainTabBar.height + 40 : 30)
                }
                .onAppear {
                    #if DEBUG
                    if UIDebug.value("uiScroll") == "bottom" {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { proxy.scrollTo("screenBottom", anchor: .bottom) }
                    }
                    #endif
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                ScreenHeader(title: title, back: back, coins: coins)
            }
        }
    }
}

// MARK: - Переключатель разделов

/// Разделы внутри вкладки: бумажные кнопки на деревянной полке, выбранная оранжевая.
struct SegmentPicker<ID: Hashable>: View {
    struct Item {
        let id: ID
        let title: String
        var icon: String?
        var badge = false
    }

    let items: [Item]
    @Binding var selection: ID

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                let on = item.id == selection
                Button {
                    Audio.shared.play(.button, volume: 0.5)
                    withAnimation(.easeInOut(duration: 0.18)) { selection = item.id }
                } label: {
                    HStack(spacing: 4) {
                        if let icon = item.icon { SpriteImage(name: icon, size: 26) }
                        // длинные названия ("Мастерская шефа") переносятся на вторую строку, а не обрезаются
                        Text(item.title)
                            .font(Theme.rounded(14, .black))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundColor(on ? .white : Theme.brown)
                    .modifier(Outline(color: on ? ButtonPalette.orange.dark : .clear, width: 1))
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(on ? LinearGradient(colors: [ButtonPalette.orange.top, ButtonPalette.orange.bottom], startPoint: .top, endPoint: .bottom)
                                         : LinearGradient(colors: [Theme.card, Theme.cream], startPoint: .top, endPoint: .bottom))
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(on ? ButtonPalette.orange.dark : Theme.chipBorder, lineWidth: 2.5)
                        }
                    )
                    .overlay(alignment: .topTrailing) {
                        if item.badge { BadgeDot().offset(x: 4, y: -4) }
                    }
                }
                .buttonStyle(PressScaleStyle())
            }
        }
        .padding(6)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.woodDark).offset(y: 3)
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(LinearGradient(colors: [Theme.woodLight, Theme.woodMid],
                                                                                          startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.woodDark, lineWidth: 2.5)
            }
        )
    }
}

// MARK: - Горизонтальная лента ступеней

/// Лента наград по ступеням: карточки одной ширины, следующая видна наполовину,
/// при открытии лента сама прокручивается к текущей ступени.
struct StepTrack<Cell: View>: View {
    let count: Int
    let current: Int
    var cellWidth: CGFloat = 104
    @ViewBuilder let cell: (Int) -> Cell

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(0..<count, id: \.self) { i in
                        cell(i).frame(width: cellWidth).id(i)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 8)
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    withAnimation(.easeOut(duration: 0.35)) { proxy.scrollTo(min(max(0, current), max(0, count - 1)), anchor: .center) }
                }
            }
        }
    }
}
