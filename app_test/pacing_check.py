"""Source-derived pacing model; Flutter's construction_test.dart checks the real store.
Run: python app_test/pacing_check.py. No art, generated project, or network is touched.
"""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "app_src/civ.dart").read_text(encoding="utf-8")
COSTS = [int(n) for n in re.findall(r"\('[^']+', (\d+)\)", SOURCE.split('// Pacing lives here')[0])]
UPGRADES = re.findall(r"Upgrade\('([^']+)'", SOURCE)
STONE, LATER = map(int, re.search(r"stoneFactor = (\d+), laterFactor = (\d+)", SOURCE).groups())


def stable_hash(text):
    n = 1
    for c in text:
        n = (n * 31 + ord(c)) & 0x7fffffff
    for _ in range(2):
        n = ((n ^ (n >> 16)) * 0x45d9f3b) & 0x7fffffff
    return n ^ (n >> 16)


def simulate(later=LATER, upgrade_factor=.6):
    built, levels, offers = set(), dict.fromkeys(UPGRADES, 0), []
    stars, spare, site, sessions = 3, 0, None, 0
    completions, farm_day, waiting_rounds, max_wait = [], None, 0, 0
    work_day = 0

    def age():
        return next((a for a in range(7) if any(i not in built for i in range(a * 4, a * 4 + 4))), 6)

    def work(minutes, day):
        nonlocal site, spare, stars, offers, farm_day
        if site is None:
            spare = min(600, max(0, spare + minutes))
            return
        ident, left = site
        if minutes < left:
            site = ident, left - minutes
            return
        spare = min(600, spare + minutes - left)
        if ident.startswith('b'):
            built.add(int(ident[1:]))
        else:
            levels[ident] += 1
        stars += 1
        site, offers = None, []
        completions.append((day, work_day, ident))
        if farm_day is None and age() >= 1:
            farm_day = day + 1

    def choose(day):
        nonlocal stars, site, spare, offers, waiting_rounds, max_wait
        while site is None:
            a = age()
            if not offers:
                seed = stable_hash(','.join(map(str, sorted(built))) + '|' + ','.join(str(levels[u]) for u in UPGRADES))
                rank = lambda ids: sorted(ids, key=lambda ident: (stable_hash(f'{seed}|{ident}'), ident))
                buildings = rank([f'b{i}' for i in range(a * 4, a * 4 + 4) if i not in built])[:2]
                offers = buildings + rank([u for u in UPGRADES if levels[u] < 3])[:3 - len(buildings)]
            if not offers:
                return
            choices = []
            for ident in offers:
                building = ident.startswith('b')
                price = (0 if not built else 1 if a < 2 else 2 if a < 5 else 3) if building else 2 * (levels[ident] + 1)
                minutes = COSTS[int(ident[1:])] * (STONE if a == 0 else later) if building else max(60, int(sum(COSTS[a * 4:a * 4 + 4]) * (STONE if a == 0 else later) * upgrade_factor / 4 + .5))
                if stars >= price:
                    choices.append((minutes, ident, price))
            if not choices:
                return
            minutes, ident, price = min(choices)
            stars -= price
            site, offers = (ident, minutes), []
            saved, spare = spare, 0
            max_wait = max(max_wait, waiting_rounds)
            waiting_rounds = 0
            work(saved, day)

    for day in range(140):
        if day % 7 < 6:
            work_day += 1
        for minute in range(510, 1306, 5):
            busy = day % 7 < 6 and any(start <= minute < start + 25 for start in (540, 780, 1020))
            # Three 25-minute, phone-away rounds, six days a week. Four hours apart.
            if day % 7 < 6 and minute in (565, 805, 1045):
                sessions += 1
                stars += 1  # These separated rounds start new sets after their breaks expire.
                if site is None:
                    waiting_rounds += 1
                work(250 * (1 + levels['tools'] * .1), day)
                if sessions > 24:
                    work(100, day)
            if not busy:
                choose(day)
            if len(built) == 28 and all(n == 3 for n in levels.values()) and site is None:
                gaps = [b[1] - a[1] for a, b in zip(completions, completions[1:])]
                return dict(days=day + 1, weeks=round((day + 1) / 7, 2), farming_day=farm_day,
                            max_working_day_gap=max(gaps), max_waiting_rounds=max_wait,
                            buildings=len(built), upgrade_levels=sum(levels.values()), sessions=sessions)
    raise AssertionError('The village did not finish within 20 weeks')


if __name__ == '__main__':
    result = simulate()
    print(f'Factors {STONE}/{LATER}: {result}')
    assert result['farming_day'] <= 2, result
    assert result['max_working_day_gap'] <= 2, result
    assert result['max_waiting_rounds'] <= 3, result
    assert 6 <= result['weeks'] <= 14, result
