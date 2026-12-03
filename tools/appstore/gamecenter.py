"""Заводит Game Center для Sortelier в App Store Connect через API: две таблицы и 13 достижений
на всех языках, с картинками из appstore/gamecenter/ (их рисует gamecenter_art.py).

Идентификаторы те же, что в Sortelier/App/GameCenter.swift.
Запуск в CI (workflow "Game Center"): python3 tools/appstore/gamecenter.py
Ключ: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8. Повторный запуск безопасен: созданное пропускается, недостающее дозаполняется.
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
from iap import BUNDLE, LOCALES, call, errors, get_all, rel  # noqa: E402
import urllib.request  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ART = os.path.join(ROOT, "appstore", "gamecenter")
STRINGS = os.path.join(ROOT, "Sortelier", "Resources", "Strings")
L10N = json.load(open(os.path.join(os.path.dirname(__file__), "gamecenter_l10n.json"), encoding="utf-8"))
ALL_LOCALES = {"en": ["en-US", "en-GB"], "ru": ["ru"], **LOCALES}

BOARDS = [("sortelier.stars", "Kitchen stars", "board_stars"), ("sortelier.market", "Market stars", "board_market")]
KITCHENS = range(1, 11)
KITCHEN_POINTS = 50
MARKET = {100: 50, 300: 100, 600: 100}  # уровней -> очков (не больше 100 за достижение); всего 750 из 1000


def game_strings(lang):
    return json.load(open(os.path.join(STRINGS, lang + ".json"), encoding="utf-8"))


def achievements():
    """[(vendor id, reference name, points, image, {lang: (name, before, after)})]"""
    en = game_strings("en")
    out = []
    for b in KITCHENS:
        texts = {}
        for lang in ALL_LOCALES:
            kitchen = game_strings(lang).get(f"biome.{b}.name") or en[f"biome.{b}.name"]
            t = L10N[lang]
            texts[lang] = (kitchen, t["kitchen_before"].format(kitchen), t["kitchen_after"].format(kitchen))
        out.append((f"sortelier.kitchen{b}", f"Kitchen {b}", KITCHEN_POINTS, f"kitchen{b}.png", texts))
    for n, points in MARKET.items():
        texts = {}
        for lang in ALL_LOCALES:
            game = game_strings(lang).get("rail.market") or en["rail.market"]
            t = L10N[lang]
            texts[lang] = (t["market_name"].format(n, game), t["market_before"].format(n, game),
                           t["market_after"].format(n, game))
        out.append((f"sortelier.market{n}", f"Market {n}", points, f"market{n}.png", texts))
    return out


IMG = "gameCenterAchievementImages"


def upload_image(lid, path):
    """Резерв, загрузка частей и подтверждение. У картинок Game Center нет sourceFileChecksum."""
    data = open(path, "rb").read()
    r = call("POST", f"/v1/{IMG}", {"data": {"type": IMG,
             "attributes": {"fileName": os.path.basename(path), "fileSize": len(data)},
             "relationships": {"gameCenterAchievementLocalization": rel("gameCenterAchievementLocalizations", lid)}}})
    if not r:
        return
    for op in r["data"]["attributes"]["uploadOperations"]:
        req = urllib.request.Request(op["url"], data=data[op["offset"]:op["offset"] + op["length"]], method=op["method"],
                                     headers={h["name"]: h["value"] for h in op.get("requestHeaders", [])})
        urllib.request.urlopen(req).read()
    commit_image(r["data"]["id"])


def commit_image(iid):
    return call("PATCH", f"/v1/{IMG}/{iid}", {"data": {"type": IMG, "id": iid, "attributes": {"uploaded": True}}})


def ensure_image(lid, path):
    """Картинки нет - загружаем; готова - пропускаем; застряла (не подтверждена или сломана) - удаляем и заново."""
    img = call("GET", f"/v1/gameCenterAchievementLocalizations/{lid}/gameCenterAchievementImage")
    if img is None:
        errors.pop()  # 404 - картинки еще нет
    data = (img or {}).get("data")
    if not data:
        return upload_image(lid, path)
    state = ((data["attributes"].get("assetDeliveryState") or {}).get("state")) or ""
    if state in ("COMPLETE", "UPLOAD_COMPLETE"):
        return
    if state == "AWAITING_UPLOAD" and commit_image(data["id"]):
        return
    if state == "AWAITING_UPLOAD":
        errors.pop()  # ASC не дает подтвердить старую загрузку: заменяем картинку
    print("re-upload image", state, lid)
    call("DELETE", f"/v1/{IMG}/{data['id']}")
    upload_image(lid, path)


def ensure_detail(app):
    r = call("GET", f"/v1/apps/{app}/gameCenterDetail")
    if r and r.get("data"):
        return r["data"]["id"]
    if r is None:
        errors.pop()  # 404 здесь ожидаем: Game Center еще не включен
    r = call("POST", "/v1/gameCenterDetails", {"data": {"type": "gameCenterDetails",
             "relationships": {"app": rel("apps", app)}}})
    if not r:
        sys.exit("cannot enable Game Center for the app")
    print("Game Center enabled")
    return r["data"]["id"]


def ensure_boards(detail):
    have = {b["attributes"]["vendorIdentifier"]: b["id"]
            for b in get_all(f"/v1/gameCenterDetails/{detail}/gameCenterLeaderboards?limit=200")}
    for vid, ref, key in BOARDS:
        bid = have.get(vid)
        if not bid:
            r = call("POST", "/v1/gameCenterLeaderboards", {"data": {"type": "gameCenterLeaderboards",
                     "attributes": {"referenceName": ref, "vendorIdentifier": vid, "defaultFormatter": "INTEGER",
                                    "submissionType": "BEST_SCORE", "scoreSortType": "DESC"},
                     "relationships": {"gameCenterDetail": rel("gameCenterDetails", detail)}}})
            if not r:
                continue
            bid = r["data"]["id"]
            print("leaderboard", vid)
        locs = {l["attributes"]["locale"] for l in get_all(f"/v1/gameCenterLeaderboards/{bid}/localizations?limit=200")}
        for lang, locales in ALL_LOCALES.items():
            for loc in locales:
                if loc in locs:
                    continue
                call("POST", "/v1/gameCenterLeaderboardLocalizations", {"data": {
                     "type": "gameCenterLeaderboardLocalizations",
                     "attributes": {"locale": loc, "name": L10N[lang][key]},
                     "relationships": {"gameCenterLeaderboard": rel("gameCenterLeaderboards", bid)}}})


def ensure_achievements(detail):
    have = {a["attributes"]["vendorIdentifier"]: a["id"]
            for a in get_all(f"/v1/gameCenterDetails/{detail}/gameCenterAchievements?limit=200")}
    for vid, ref, points, image, texts in achievements():
        aid = have.get(vid)
        if not aid:
            r = call("POST", "/v1/gameCenterAchievements", {"data": {"type": "gameCenterAchievements",
                     "attributes": {"referenceName": ref, "vendorIdentifier": vid, "points": points,
                                    "showBeforeEarned": True, "repeatable": False},
                     "relationships": {"gameCenterDetail": rel("gameCenterDetails", detail)}}})
            if not r:
                continue
            aid = r["data"]["id"]
            print("achievement", vid)
        locs = {l["attributes"]["locale"]: l["id"]
                for l in get_all(f"/v1/gameCenterAchievements/{aid}/localizations?limit=200")}
        for lang, locales in ALL_LOCALES.items():
            name, before, after = texts[lang]
            for loc in locales:
                lid = locs.get(loc)
                if not lid:
                    r = call("POST", "/v1/gameCenterAchievementLocalizations", {"data": {
                             "type": "gameCenterAchievementLocalizations",
                             "attributes": {"locale": loc, "name": name,
                                            "beforeEarnedDescription": before,
                                            "afterEarnedDescription": after},
                             "relationships": {"gameCenterAchievement": rel("gameCenterAchievements", aid)}}})
                    if not r:
                        continue
                    lid = r["data"]["id"]
                ensure_image(lid, os.path.join(ART, image))


def main():
    app = get_all(f"/v1/apps?filter[bundleId]={BUNDLE}")[0]["id"]
    detail = ensure_detail(app)
    ensure_boards(detail)
    ensure_achievements(detail)
    if errors:
        print("\nerrors:", len(errors))
        for e in errors[:40]:
            print(" ", e)
        sys.exit(1)
    print("Game Center ready")


if __name__ == "__main__":
    main()
