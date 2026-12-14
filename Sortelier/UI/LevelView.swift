import SwiftUI
import SpriteKit

/// Держит уровень и позволяет перейти к следующему без возврата на карту.
struct LevelHost: View {
    @State private var level: LevelData
    @State private var mode: PlayMode
    @State private var token = UUID()
    let close: () -> Void

    init(level: LevelData, mode: PlayMode = .main, close: @escaping () -> Void) {
        _level = State(initialValue: level)
        _mode = State(initialValue: mode)
        self.close = close
    }

    var body: some View {
        LevelScreen(level: level, mode: mode, next: { next, nextMode in
            level = next
            mode = nextMode
            token = UUID()
        }, close: close)
        .id(token)
        .onAppear { Analytics.screen("level") }
    }
}

final class LevelModel: ObservableObject {
    let session: GameSession
    let scene: GameScene

    init(level: LevelData, mode: PlayMode) {
        session = GameSession(level: level, mode: mode)
        scene = GameScene(session: session)
    }
}

struct LevelScreen: View {
    @StateObject private var model: LevelModel
    let next: (LevelData, PlayMode) -> Void
    let close: () -> Void

    init(level: LevelData, mode: PlayMode, next: @escaping (LevelData, PlayMode) -> Void, close: @escaping () -> Void) {
        _model = StateObject(wrappedValue: LevelModel(level: level, mode: mode))
        self.next = next
        self.close = close
    }

    var body: some View {
        LevelContent(session: model.session, scene: model.scene, next: next, close: close)
    }
}

struct LevelContent: View {
    @ObservedObject var session: GameSession
    let scene: GameScene
    let next: (LevelData, PlayMode) -> Void
    let close: () -> Void

    @EnvironmentObject private var progress: PlayerProgress
    @EnvironmentObject private var lang: Lang
    @State private var paused = false
    @State private var showIntro = false
    @State private var buyBooster: Booster?
    @State private var ruleIntro: String?
    @State private var criticBanner = false

    private var overlayVisible: Bool {
        paused || showIntro || ruleIntro != nil || session.newDish != nil || session.phase != .playing || buyBooster != nil || criticBanner
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                KitchenBackground(style: eventStyle ?? progress.background(forBiome: session.level.biome))
                StableSpriteView(scene: scene)
                    .equatable()
                    .ignoresSafeArea()
                VStack(spacing: 4) {
                    topBar
                    StarProgress(points: session.orderCoins, thresholds: session.level.stars)
                    Spacer()
                    if session.boostersAllowed {
                        boosterBar
                    } else {
                        Text(lang.t("rule.noboosters.bar"))
                            .font(Theme.rounded(15, .black))
                            .foregroundColor(Color(red: 1.0, green: 0.93, blue: 0.8))
                            .outlined(Theme.woodDark, width: 1)
                            .padding(.horizontal, 20)
                            .frame(height: 58)
                            .background(woodTray)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
                overlays
            }
            .onAppear {
                Audio.shared.setTrack(eventStyle == nil ? Biomes.music(session.level.biome) : Biomes.music(1))
                scene.hudHeight = geo.safeAreaInsets.top + 96
                scene.bottomReserved = geo.safeAreaInsets.bottom + 96
                if let intro = session.level.intro, !progress.seenIntro(intro) {
                    showIntro = true
                } else if progress.criticHere {
                    criticBanner = true
                    Audio.shared.play(.customer, volume: 0.7)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { withAnimation { criticBanner = false } }
                }
                if let rule = session.level.rule, case let .weekly(_, index) = session.mode, index == 0 {
                    ruleIntro = rule
                }
            }
        }
        .onChange(of: overlayVisible) { visible in
            scene.isPaused = visible
        }
    }

    // MARK: - Панели

    private var topBar: some View {
        HStack(spacing: 10) {
            CircleIconButton(symbol: "pause.fill", size: 42) { paused = true }
            VStack(alignment: .leading, spacing: 0) {
                StrokeText(text: title, size: 19, weight: .black, color: Color(red: 1.0, green: 0.95, blue: 0.84),
                           stroke: Theme.woodDark, width: 1.5, drop: 2, alignment: .leading)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if session.level.hard && session.mode == .main {
                    Text(lang.t("map.hard"))
                        .font(Theme.rounded(12, .black))
                        .foregroundColor(Color(red: 1.0, green: 0.55, blue: 0.45))
                        .outlined(Theme.woodDark, width: 1)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(woodTray)
            Spacer()
        }
        .padding(.top, 6)
        .frame(height: 52)
    }

    /// Уровни ивента идут на фоне темы ивента.
    private var eventStyle: String? {
        if case let .event(_, theme, _) = session.mode { return theme }
        return nil
    }

    private var title: String {
        switch session.mode {
        case .main: return lang.t("level.title", session.level.id)
        case .daily: return lang.t("challenge.daily.title")
        case let .weekly(_, index): return lang.t("challenge.weekly.level", index + 1)
        case let .event(_, theme, index): return lang.t("event.level", lang.t("event.season." + theme), index + 1)
        }
    }

    /// Все бустеры видны всегда: которых нет, покупаются прямо на уровне по "+".
    /// Пауза терпения на уровнях без терпения бледная и при нажатии объясняет, почему не работает.
    private var boosterBar: some View {
        HStack(spacing: 10) {
            boosterButton(.undo) { session.undo() }
            boosterButton(.hint) { session.hint() }
            boosterButton(.shuffle) { session.shuffle() }
            boosterButton(.shelf) { session.useExtraShelf() }
            boosterButton(.pause, enabled: session.pauseAvailable) { session.pausePatience() }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background(woodTray)
    }

    /// Деревянная подложка панелей уровня.
    private var woodTray: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.woodDark).offset(y: 4)
            WoodBackground().clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.woodDark, lineWidth: 3)
        }
    }

    private func boosterButton(_ booster: Booster, enabled: Bool = true, use: @escaping () -> Bool) -> some View {
        let count = progress.count(booster)
        return Button {
            guard session.phase == .playing else { return }
            if !enabled {
                Toast.info(lang.t("booster.pause.none"))
            } else if count > 0 {
                if !use() { Toast.error(lang.t("booster.cant")) }
            } else {
                buyBooster = booster
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Theme.woodDark).offset(y: 3)
                    RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Theme.card)
                    RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.paperBorder, lineWidth: 2.5)
                    SpriteImage(name: booster.icon, size: 44)
                }
                .frame(width: 54, height: 54)
                Text(count > 0 ? "\(count)" : "+")
                    .font(Theme.rounded(14, .black))
                    .foregroundColor(.white)
                    .outlined(count > 0 ? ButtonPalette.green.dark : ButtonPalette.orange.dark, width: 1)
                    .frame(minWidth: 24, minHeight: 24)
                    .background(
                        ZStack {
                            Circle().fill(count > 0 ? Theme.green : Theme.orange)
                            Circle().strokeBorder(Color.white, lineWidth: 2)
                        }
                    )
                    .offset(x: 6, y: -6)
            }
            .saturation(enabled ? 1 : 0)
            .opacity(enabled ? 1 : 0.55)
        }
        .buttonStyle(PressScaleStyle())
    }


    // MARK: - Окна

    @ViewBuilder
    private var overlays: some View {
        if criticBanner {
            CriticArrivalView().transition(.opacity)
        } else if let dish = session.newDish {
            DishUnlockView(dish: dish) { session.newDish = nil }
                .transition(.opacity)
        } else if session.phase == .won {
            WinView(session: session, next: goNext, restart: restart, close: close)
        } else if session.phase == .stuck {
            StuckView(session: session, restart: restart, giveUp: {
                session.abandon()
                close()
            })
        } else if showIntro, let intro = session.level.intro {
            IntroView(kind: intro) {
                if !progress.seenIntro(intro) { Analytics.introSeen(intro) }
                progress.markIntro(intro)
                showIntro = false
            }
        } else if let rule = ruleIntro {
            IntroView(kind: "rule." + rule) { ruleIntro = nil }
        } else if paused {
            PauseView(session: session, resume: { paused = false }, restart: restart, exit: {
                session.abandon()
                close()
            })
        } else if let booster = buyBooster {
            BuyBoosterView(booster: booster, close: { buyBooster = nil })
        }
    }

    private func restart() {
        session.abandon()
        if !session.costsLife || progress.hasLife {
            next(session.level, session.mode)
        } else {
            close()
        }
    }

    private func goNext() {
        guard let target = session.nextLevel else {
            close()
            return
        }
        if target.mode != .main || progress.isPassed(target.level.id) || progress.hasLife {
            next(target.level, target.mode)
        } else {
            close()
        }
    }
}

// MARK: - Окна поверх уровня

struct PauseView: View {
    @ObservedObject var session: GameSession
    let resume: () -> Void
    let restart: () -> Void
    let exit: () -> Void
    @EnvironmentObject private var lang: Lang

    var body: some View {
        ZStack {
            Dim()
            PopupCard(title: lang.t("pause.title"), close: resume, maxWidth: 300) {
                VStack(spacing: 12) {
                    if session.costsLife && session.hasMoves {
                        Text(lang.t("pause.lifewarning"))
                            .font(Theme.rounded(14, .semibold))
                            .foregroundColor(Theme.red)
                            .multilineTextAlignment(.center)
                    }
                    Button(lang.t("pause.resume"), action: resume).buttonStyle(GameButtonStyle(palette: .green))
                    Button(lang.t("pause.restart"), action: restart).buttonStyle(GameButtonStyle(palette: .orange))
                    Button(lang.t("pause.exit"), action: exit).buttonStyle(GameButtonStyle(palette: .paper))
                }
            }
        }
    }
}

struct StuckView: View {
    @ObservedObject var session: GameSession
    let restart: () -> Void
    let giveUp: () -> Void
    @EnvironmentObject private var lang: Lang
    @EnvironmentObject private var progress: PlayerProgress

    var body: some View {
        ZStack {
            Dim()
            PopupCard(title: lang.t("stuck.title"), maxWidth: 320) {
                VStack(spacing: 12) {
                    // с кнопками бустеров окно выше: картинку уменьшаем, чтобы все влезло на маленький экран
                    SpriteImage(name: progress.goldShelves ? "shelf_gold" : "shelf", size: hasOwned ? 72 : 110)
                    Text(lang.t("stuck.text"))
                        .font(Theme.rounded(15, .semibold))
                        .foregroundColor(Theme.brown)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    // свои бустеры предлагаем раньше покупки: раньше окно тупика их не видело
                    if session.boostersAllowed && progress.count(.shelf) > 0 {
                        ownedBooster(.shelf) { session.useExtraShelf() }
                    }
                    if session.boostersAllowed && session.canUndo && progress.count(.undo) > 0 {
                        ownedBooster(.undo) { session.undo() }
                    }
                    Button {
                        if !session.continueWithCoins() { Toast.error(lang.t("common.nocoins")) }
                    } label: {
                        HStack(spacing: 6) { Text(lang.t("stuck.shelf")); CoinIcon(size: 24); Text("\(session.continuePrice)") }
                    }
                    .buttonStyle(GameButtonStyle(palette: .orange))
                    if !session.adContinueUsed && progress.adButtonsVisible {
                        Button {
                            session.continueWithAd { _ in }
                        } label: {
                            HStack { AdIcon(); Text(lang.t("stuck.ad")) }
                        }
                        .buttonStyle(BigButtonStyle(color: Theme.green))
                        AdsLeftLabel()
                    }
                    HStack(spacing: 10) {
                        Button(lang.t(session.costsLife ? "stuck.giveup" : "stuck.giveup.replay"), action: giveUp)
                            .buttonStyle(GameButtonStyle(palette: .paper, fontSize: 16))
                        // заново: та же цена, что у "Начать заново" в паузе (жизнь за новый уровень)
                        Button(lang.t("pause.restart"), action: restart)
                            .buttonStyle(GameButtonStyle(palette: .paper, fontSize: 16))
                    }
                }
            }
        }
    }

    private var hasOwned: Bool {
        session.boostersAllowed && (progress.count(.shelf) > 0 || (session.canUndo && progress.count(.undo) > 0))
    }

    /// Кнопка бустера из запаса игрока: иконка, название и сколько осталось.
    private func ownedBooster(_ booster: Booster, use: @escaping () -> Bool) -> some View {
        Button {
            if !use() { Toast.error(lang.t("booster.cant")) }
        } label: {
            HStack(spacing: 6) {
                SpriteImage(name: booster.icon, size: 30)
                Text(lang.t("booster." + booster.rawValue))
                Text("×\(progress.count(booster))")
            }
        }
        .buttonStyle(GameButtonStyle(palette: .green))
    }
}

struct WinView: View {
    @EnvironmentObject private var progress: PlayerProgress
    @ObservedObject var session: GameSession
    let next: () -> Void
    let restart: () -> Void
    let close: () -> Void
    @EnvironmentObject private var lang: Lang
    @State private var shown = 0

    var body: some View {
        ZStack {
            Dim()
            if let result = session.result {
                PopupCard(title: lang.t("win.title"), maxWidth: 330) {
                    VStack(spacing: 12) {
                        // награды прокручиваются, кнопки всегда на экране
                        FitScroll(reserved: (result.reward.coinsAdded > 0 && !session.doubled ? 340 : 250) + (session.nextLevel != nil ? 56 : 0)) {
                            summary(result).padding(.top, 10)
                        }
                        if result.reward.coinsAdded > 0 && !session.doubled && progress.adButtonsVisible {
                            Button {
                                session.doubleCoins { _ in }
                            } label: {
                                HStack { AdIcon(); Text(lang.t("win.double")) }
                            }
                            .buttonStyle(GameButtonStyle(palette: .green))
                            AdsLeftLabel()
                        }
                        WinButtons(hasNext: session.nextLevel != nil, map: close, restart: restart, next: next)
                    }
                }
                .onAppear {
                    Audio.shared.play(.win, volume: 0.8)
                    ReviewPrompt.noteWin(great: result.stars >= 3)
                    GameCenter.sync()
                    for i in 1...result.stars {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 + 0.3 * Double(i)) {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.45)) { shown = i }
                            Audio.shared.play(i == 1 ? .star1 : (i == 2 ? .star2 : .star3))
                            Haptics.light()
                        }
                    }
                }
            }
        }
    }

    /// Звезды, монеты крупно, разбивка монет одной строкой и все награды сеткой значков.
    private func summary(_ result: GameSession.Result) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    SpriteImage(name: "icon_star", size: i == 1 ? 78 : 62, silhouette: i >= shown)
                        .scaleEffect(i < shown ? 1 : 0.7)
                        .offset(y: i == 1 ? -8 : 0)
                }
            }
            VStack(spacing: 4) {
                WinCoins(total: result.coins)
                Text(breakdown(result))
                    .font(Theme.rounded(12, .heavy))
                    .foregroundColor(Theme.brownSoft)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if session.isReplay {
                    Text(result.reward.coinsAdded > 0 ? lang.t("win.record", result.reward.coinsAdded) : lang.t("win.norecord"))
                        .font(Theme.rounded(12, .heavy))
                        .foregroundColor(Theme.brownSoft)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            let rewards = [result.streak, result.chef, result.challenge, result.gourmetGift].compactMap { $0?.reward }
            let list = badges(result)
            if !list.isEmpty || rewards.contains(where: { !$0.isEmpty }) {
                WinRewardsGrid(rewards: rewards, badges: list)
            }
            if let review = result.critic {
                CriticReviewCard(review: review)
            }
        }
    }

    /// "Заказы 120 · Чаевые 15 · Серии 10 · Ходы 30": только то, что не ноль.
    private func breakdown(_ result: GameSession.Result) -> String {
        var parts = ["\(lang.t("win.orders")) \(Balance.levelCoins(result.served * Balance.coinsPerOrder))"]
        if result.tips > 0 { parts.append("\(lang.t("win.tips")) \(Balance.levelCoins(result.tips))") }
        if result.comboCoins > 0 { parts.append("\(lang.t("win.combo")) \(Balance.levelCoins(result.comboCoins))") }
        if result.efficiency > 0 { parts.append("\(lang.t("win.moves")) \(Balance.levelCoins(result.efficiency))") }
        return parts.joined(separator: " · ")
    }

    /// Стрик, серия шефа, испытание, ивенты и фоновые бонусы: значок с числом, полный текст по тапу.
    private func badges(_ result: GameSession.Result) -> [WinBadge] {
        var list: [WinBadge] = []
        if result.reward.lifeReturned {
            list.append(WinBadge(icon: "icon_heart", value: "+1", caption: lang.t("win.b.life"), detail: lang.t("win.life")))
        }
        if let day = result.streakDay, result.streak != nil {
            list.append(WinBadge(icon: "icon_flame", value: lang.t("win.b.day", day), caption: lang.t("win.b.streak"),
                                 detail: lang.t("win.streak", day)))
        }
        if session.mode == .main && !session.isReplay && result.chefSeries > 1 {
            list.append(WinBadge(icon: "icon_crown", value: "×\(result.chefSeries)", caption: lang.t("win.b.chef"),
                                 detail: lang.t("win.chef", result.chefSeries)))
        }
        if result.challenge != nil {
            list.append(WinBadge(icon: "icon_calendar", value: "✓", caption: lang.t("win.b.challenge"),
                                 detail: lang.t(challengeTitle)))
        }
        list += result.events.map { WinBadge.event($0, lang: lang) }
        if result.doubleBonus > 0 {
            list.append(WinBadge(icon: "coin_icon", value: "+\(result.doubleBonus)", caption: lang.t("win.b.double"),
                                 detail: lang.t("event.double.bonus", result.doubleBonus)))
        }
        if result.vipBonus > 0 {
            list.append(WinBadge(icon: "icon_crown", value: "+\(result.vipBonus)", caption: "VIP",
                                 detail: lang.t("win.vip", result.vipBonus)))
        }
        if let gift = result.gourmetGift {
            list.append(WinBadge(icon: "customer_10_happy", value: "", caption: lang.t("win.b.gourmet"),
                                 detail: lang.t(gift.reward.background != nil ? "win.gourmet.bg" : "win.gourmet")))
        }
        list += WinBadge.background(recipe: result.recipeSteps, jar: result.jar, happy: false, lang: lang)
        return list
    }

    private var challengeTitle: String {
        switch session.mode {
        case .daily: return "win.daily"
        case .weekly: return "win.weekly"
        case .main, .event: return ""
        }
    }
}

struct IntroView: View {
    let kind: String
    let close: () -> Void
    @EnvironmentObject private var lang: Lang
    @EnvironmentObject private var progress: PlayerProgress

    var body: some View {
        ZStack {
            Dim()
            Panel(padding: 22) {
                VStack(spacing: 16) {
                    illustration
                    Text(lang.t("intro.\(kind).title"))
                        .font(Theme.rounded(24, .heavy))
                        .foregroundColor(Theme.brown)
                        .multilineTextAlignment(.center)
                    Text(lang.t("intro.\(kind).text"))
                        .font(Theme.rounded(16, .semibold))
                        .foregroundColor(Theme.brownSoft)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(lang.t("intro.go"), action: close).buttonStyle(BigButtonStyle())
                }
                .frame(maxWidth: 310)
            }
        }
    }

    @ViewBuilder
    private var illustration: some View {
        switch kind {
        case "recipes":
            HStack(spacing: 4) {
                SpriteImage(name: "bun", size: 50)
                Text("+").font(Theme.rounded(22, .heavy)).foregroundColor(Theme.brownSoft)
                SpriteImage(name: "patty", size: 50)
                Text("+").font(Theme.rounded(22, .heavy)).foregroundColor(Theme.brownSoft)
                SpriteImage(name: "lettuce", size: 50)
                Text("=").font(Theme.rounded(22, .heavy)).foregroundColor(Theme.brownSoft)
                SpriteImage(name: "dish_burger", size: 64)
            }
        case "patience":
            HStack(spacing: 10) {
                SpriteImage(name: "customer_1_happy", size: 70)
                VStack(alignment: .leading, spacing: 6) {
                    patienceBar(0.9, Theme.green)
                    patienceBar(0.45, Theme.gold)
                    patienceBar(0.15, Theme.red)
                }
                SpriteImage(name: "customer_1_upset", size: 70)
            }
        case "hidden":
            ZStack {
                Circle().fill(Color(red: 0.45, green: 0.30, blue: 0.20)).frame(width: 64, height: 64)
                Text("?").font(Theme.rounded(36, .heavy)).foregroundColor(.white)
            }
        case "onigiri":
            HStack(spacing: 4) {
                SpriteImage(name: "rice", size: 46)
                SpriteImage(name: "rice", size: 46)
                SpriteImage(name: "rice", size: 46)
                Text("=").font(Theme.rounded(22, .heavy)).foregroundColor(Theme.brownSoft)
                SpriteImage(name: "dish_onigiri", size: 64)
            }
        case "juice":
            HStack(spacing: 4) {
                SpriteImage(name: "grapes", size: 46)
                SpriteImage(name: "grapes", size: 46)
                SpriteImage(name: "grapes", size: 46)
                Text("=").font(Theme.rounded(22, .heavy)).foregroundColor(Theme.brownSoft)
                SpriteImage(name: "dish_juice", size: 64)
            }
        case "dough":
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    SpriteImage(name: "flour", size: 40)
                    SpriteImage(name: "flour", size: 40)
                    SpriteImage(name: "flour", size: 40)
                    Image(systemName: "arrow.right").font(.system(size: 18, weight: .heavy)).foregroundColor(Theme.orange)
                    SpriteImage(name: "dough", size: 50)
                }
                HStack(spacing: 4) {
                    SpriteImage(name: "dough", size: 40)
                    Text("+").font(Theme.rounded(18, .heavy)).foregroundColor(Theme.brownSoft)
                    SpriteImage(name: "tomato", size: 40)
                    Text("+").font(Theme.rounded(18, .heavy)).foregroundColor(Theme.brownSoft)
                    SpriteImage(name: "mozzarella", size: 40)
                    Text("=").font(Theme.rounded(18, .heavy)).foregroundColor(Theme.brownSoft)
                    SpriteImage(name: "dish_pizza", size: 56)
                }
            }
        case "ice":
            ZStack(alignment: .topTrailing) {
                SpriteImage(name: "fish", size: 70)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(red: 0.72, green: 0.90, blue: 1.0).opacity(0.5))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white, lineWidth: 2))
                    .frame(width: 72, height: 74)
                Text("2")
                    .font(Theme.rounded(15, .heavy))
                    .foregroundColor(.white)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color(red: 0.20, green: 0.55, blue: 0.90)))
                    .offset(x: 8, y: -8)
            }
        case "gourmet":
            ZStack(alignment: .topLeading) {
                SpriteImage(name: "customer_10_happy", size: 90)
                SpriteImage(name: "icon_crown", size: 34).offset(x: 0, y: -4)
            }
        case "lock":
            ZStack {
                SpriteImage(name: progress.goldShelves ? "shelf_gold" : "shelf", size: 120)
                    .overlay(Color.black.opacity(0.25).clipShape(RoundedRectangle(cornerRadius: 10)))
                SpriteImage(name: "icon_lock", size: 50)
            }
        case "masa":
            chainRecipe(raw: "masa", made: "tortilla", with: ["beef", "salsa"], dish: "dish_taco")
        case "bakery":
            chainRecipe(raw: "flour", made: "dough", with: ["butter", "egg"], dish: "dish_croissant")
        case "limeade":
            threeOf("lime", dish: "dish_limeade")
        case "truffles":
            threeOf("chocolate", dish: "dish_truffles")
        case "tofu":
            chainRecipe(raw: "soybeans", made: "tofu", with: ["chili", "leek"], dish: "dish_mapo_tofu")
        case "lassi":
            threeOf("mango", dish: "dish_lassi")
        case "kimchi":
            chainRecipe(raw: "cabbage", made: "kimchi", with: ["egg", "leek"], dish: "dish_kimchi_pancake")
        case "orange":
            threeOf("orange", dish: "dish_orange_juice")
        case "spanakopita":
            chainRecipe(raw: "flour", made: "dough", with: ["spinach", "feta"], dish: "dish_spanakopita")
        case "key":
            ZStack {
                SpriteImage(name: progress.goldShelves ? "shelf_gold" : "shelf", size: 120)
                    .overlay(Color.black.opacity(0.25).clipShape(RoundedRectangle(cornerRadius: 10)))
                SpriteImage(name: "icon_lock", size: 54).offset(x: -26)
                ZStack {
                    Circle().fill(Theme.cream).frame(width: 52, height: 52)
                    Circle().strokeBorder(Theme.gold, lineWidth: 3).frame(width: 52, height: 52)
                    SpriteImage(name: "nachos", size: 40)
                }
                .offset(x: 26)
            }
        case "chain":
            HStack(spacing: 0) {
                SpriteImage(name: progress.goldShelves ? "shelf_gold" : "shelf", size: 96)
                ZStack {
                    ForEach(0..<4, id: \.self) { i in
                        Capsule()
                            .stroke(Color(red: 0.42, green: 0.58, blue: 0.86), lineWidth: 3)
                            .frame(width: 16, height: 10)
                            .offset(x: CGFloat(i) * 11 - 16)
                    }
                }
                .frame(width: 30)
                SpriteImage(name: progress.goldShelves ? "shelf_gold" : "shelf", size: 96)
                    .overlay(Color(red: 0.16, green: 0.12, blue: 0.2).opacity(0.4).clipShape(RoundedRectangle(cornerRadius: 10)))
            }
        case "conflict":
            HStack(spacing: 6) {
                SpriteImage(name: "baguette", size: 56)
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 22, weight: .bold)).foregroundColor(Theme.orange)
                SpriteImage(name: "dish_sub", size: 64)
            }
        case "rule.noboosters":
            ZStack {
                HStack(spacing: 8) {
                    ForEach(Booster.allCases) { b in
                        SpriteImage(name: b.icon, size: 48).saturation(0.3)
                    }
                }
                Rectangle().fill(Theme.red).frame(width: 190, height: 5).rotationEffect(.degrees(-12))
            }
        case "rule.hidden":
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { _ in
                    ZStack {
                        Circle().fill(Color(red: 0.45, green: 0.30, blue: 0.20)).frame(width: 52, height: 52)
                        Text("?").font(Theme.rounded(30, .heavy)).foregroundColor(.white)
                    }
                }
            }
        case "rule.recipes":
            HStack(spacing: 4) {
                SpriteImage(name: "dish_burger", size: 60)
                SpriteImage(name: "dish_hotdog", size: 60)
                SpriteImage(name: "dish_pancakes", size: 60)
            }
        default:
            HStack(spacing: 2) {
                SpriteImage(name: "donut", size: 54)
                SpriteImage(name: "donut", size: 54)
                SpriteImage(name: "donut", size: 54)
            }
        }
    }
}

/// Три одинаковых продукта дают блюдо (онигири, лимонад, трюфели).
private func threeOf(_ item: String, dish: String) -> some View {
    HStack(spacing: 4) {
        SpriteImage(name: item, size: 46)
        SpriteImage(name: item, size: 46)
        SpriteImage(name: item, size: 46)
        Text("=").font(Theme.rounded(22, .heavy)).foregroundColor(Theme.brownSoft)
        SpriteImage(name: dish, size: 64)
    }
}

/// Цепочка (три сырых - одно) и рецепт из получившегося продукта.
private func chainRecipe(raw: String, made: String, with others: [String], dish: String) -> some View {
    VStack(spacing: 6) {
        HStack(spacing: 4) {
            SpriteImage(name: raw, size: 40)
            SpriteImage(name: raw, size: 40)
            SpriteImage(name: raw, size: 40)
            Image(systemName: "arrow.right").font(.system(size: 18, weight: .heavy)).foregroundColor(Theme.orange)
            SpriteImage(name: made, size: 50)
        }
        HStack(spacing: 4) {
            SpriteImage(name: made, size: 40)
            ForEach(others, id: \.self) { item in
                Text("+").font(Theme.rounded(18, .heavy)).foregroundColor(Theme.brownSoft)
                SpriteImage(name: item, size: 40)
            }
            Text("=").font(Theme.rounded(18, .heavy)).foregroundColor(Theme.brownSoft)
            SpriteImage(name: dish, size: 56)
        }
    }
}

private func patienceBar(_ fraction: CGFloat, _ color: Color) -> some View {
    ZStack(alignment: .leading) {
        Capsule().fill(Theme.brown.opacity(0.7)).frame(width: 64, height: 10)
        Capsule().fill(color).frame(width: 64 * fraction, height: 8).padding(.leading, 1)
    }
}

/// Монеты уровня и пороги звезд: 1 звезда за прохождение, 2 и 3 - по монетам.
/// Звезды считаются в очках уровня, а показываются монетами (Balance.levelCoins).
struct StarProgress: View {
    let points: Int
    let thresholds: [Int]

    var body: some View {
        let p2 = thresholds.first ?? 1
        let p3 = thresholds.count > 1 ? thresholds[1] : p2
        let coins = Balance.levelCoins(points)
        let s2 = Balance.levelCoins(p2)
        let s3 = Balance.levelCoins(p3)
        let top = max(1, Double(s3) * 1.12)
        HStack(spacing: 8) {
            CoinIcon(size: 20)
            Text("\(coins)")
                .font(Theme.rounded(17, .heavy))
                .foregroundColor(Theme.brown)
                .monospacedDigit()
                .frame(minWidth: 30, alignment: .leading)
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.brown.opacity(0.14)).frame(height: 10)
                    Capsule().fill(LinearGradient(colors: [Theme.gold, Theme.orange], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(10, w * CGFloat(min(1, Double(coins) / top))), height: 10)
                        .animation(.easeOut(duration: 0.3), value: coins)
                    marker(stars: 2, value: s2, x: w * CGFloat(Double(s2) / top), reached: points >= p2)
                    marker(stars: 3, value: s3, x: w * CGFloat(Double(s3) / top), reached: points >= p3)
                }
                .frame(height: geo.size.height)
            }
            .frame(height: 34)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .background(Capsule().fill(Theme.card.opacity(0.95)).shadow(color: Theme.brown.opacity(0.15), radius: 4, y: 2))
    }

    private func marker(stars: Int, value: Int, x: CGFloat, reached: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<stars, id: \.self) { _ in
                    Image(systemName: "star.fill").font(.system(size: 8, weight: .bold))
                }
            }
            .foregroundColor(reached ? Theme.gold : Theme.brownSoft.opacity(0.7))
            Rectangle().fill(Theme.brown.opacity(0.35)).frame(width: 2, height: 12)
            Text("\(value)")
                .font(Theme.rounded(9, .heavy))
                .foregroundColor(reached ? Theme.orange : Theme.brownSoft)
        }
        .fixedSize()
        .position(x: x, y: 17)
    }
}

/// Сколько рекламы осталось на сегодня.
struct AdsLeftLabel: View {
    @EnvironmentObject private var lang: Lang
    @EnvironmentObject private var progress: PlayerProgress

    var body: some View {
        if progress.isVIP {
            HStack(spacing: 4) {
                SpriteImage(name: "icon_crown", size: 18)
                Text(lang.t("vip.noads")).font(Theme.rounded(12, .heavy)).foregroundColor(Theme.brownSoft)
            }
        } else {
            Text(lang.t("ads.left", progress.adsLeftToday, Balance.adDailyLimit))
                .font(Theme.rounded(12, .semibold))
                .foregroundColor(Theme.brownSoft)
        }
    }
}

struct BuyBoosterView: View {
    let booster: Booster
    let close: () -> Void
    @EnvironmentObject private var lang: Lang
    @EnvironmentObject private var progress: PlayerProgress

    var body: some View {
        ZStack {
            Dim().onTapGesture(perform: close)
            PopupCard(title: lang.t("booster." + booster.rawValue), close: close, maxWidth: 310) {
                VStack(spacing: 14) {
                    SpriteImage(name: booster.icon, size: 96)
                    Text(lang.t("booster." + booster.rawValue + ".text"))
                        .font(Theme.rounded(15, .semibold))
                        .foregroundColor(Theme.brown)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        if progress.buy(booster) { close() } else { Toast.error(lang.t("common.nocoins")) }
                    } label: {
                        HStack(spacing: 6) { Text(lang.t("booster.buy")); CoinIcon(size: 24); Text("\(booster.price)") }
                    }
                    .buttonStyle(GameButtonStyle(palette: .green))
                }
            }
        }
    }
}

/// Кнопки под экраном победы (сортировка и 3 в ряд): "Дальше" крупно, ниже "На карту" и "Начать заново".
struct WinButtons: View {
    let hasNext: Bool
    let map: () -> Void
    let restart: () -> Void
    let next: () -> Void
    @EnvironmentObject private var lang: Lang

    var body: some View {
        VStack(spacing: 10) {
            if hasNext {
                Button(lang.t("win.next")) { leave(next) }.buttonStyle(GameButtonStyle(palette: .orange))
            }
            HStack(spacing: 10) {
                Button(lang.t("win.map")) { leave(map) }.buttonStyle(GameButtonStyle(palette: .paper, height: 46, fontSize: 18))
                Button(lang.t("pause.restart")) { leave(restart) }.buttonStyle(GameButtonStyle(palette: .paper, height: 46, fontSize: 18))
            }
        }
    }

    /// Окно победы закрывается: тут же, если момент удачный, iOS спросит оценку.
    private func leave(_ action: () -> Void) {
        action()
        ReviewPrompt.askIfPending()
    }
}
