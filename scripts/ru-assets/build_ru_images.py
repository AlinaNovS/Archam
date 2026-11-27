"""
Rebuilds Russian card-image coverage for the upstream-rebase repo, using the
new per-language digest mechanism (frontend/src/arkham/helpers.ts's imgHelper
+ digestLoaders) instead of the old ru-remote.json static-manifest approach
the pre-rebase branch used.

Source material: the Mac's own ~/Downloads/Arkham_Horror_LCG/ Hobby World
scan tree (the VM that used to host the fuller pipeline output is currently
unreachable). Covers: cycles 00-11 (core + 10 expansions + revised core),
SI_/PI_ side-story packs, SA_ standalone adventures, and the 5 Return-to
campaigns -- i.e. "Chapter 1" classic content: investigator cards, player
cards, and scenario/encounter cards.

For each matched code: copies the raw scan, rotates landscape types
(act/agenda/investigator b-side) via ffmpeg transpose, then encodes to AVIF
with libsvtav1 (fast enough for a full-catalog run, unlike libaom-av1) at the
exact path frontend/src/arkham/helpers.ts expects: cards/<code>.avif under
`public/img/arkham/ru/`. Writes the matching flat-array digest to
frontend/src/digests/ru.json.
"""
import json
import re
import subprocess
from collections import defaultdict
from pathlib import Path

FRONTEND = Path('/Users/alinanovikova/ArkhamHorror-git/frontend')
CARDS_EN = FRONTEND / 'public/cards_en.json'
RU_AVIF_DIR = FRONTEND / 'public/img/arkham/ru/cards'
RU_DIGEST = FRONTEND / 'src/digests/ru.json'
RU_AVIF_DIR.mkdir(parents=True, exist_ok=True)

SRC = Path('/Users/alinanovikova/Downloads/Arkham_Horror_LCG')
CYCLES_ROOT = SRC / '1. Циклы'

STANDALONE_TARGETS = [
    ('Nathaniel Cho', SRC / '4. Отдельные Сыщики/SI_01 Натаниэль Чо (Hobby World)/Покарточная Сборка'),
    ('Harvey Walters', SRC / '4. Отдельные Сыщики/SI_02 Харви Уолтерс (Hobby World)/Покарточная Сборка'),
    ('Winifred Habbamock', SRC / '4. Отдельные Сыщики/SI_03 Уинифред Хаббамок (Hobby World)/Покарточная Сборка'),
    ('Jacqueline Fine', SRC / '4. Отдельные Сыщики/SI_04 Жаклин Файн (Hobby World)/Покарточная Сборка'),
    ('Stella Clark', SRC / '4. Отдельные Сыщики/SI_05 Стелла Кларк (Hobby World)/Покарточная Сборка'),

    ('Read or Die', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_01 Прочти или Умри (Hobby World)/Покарточная Сборка'),
    ('All or Nothing', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_02 Всё или Ничего (Hobby World)/Покарточная Сборка'),
    ('Bad Blood', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_03 Кровная Вражда (Hobby World)/Покарточная Сборка'),
    ('By the Book', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_04 По Букве Закона (Hobby World)/Покарточная Сборка'),
    ('Red Tide Rising', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_05 Алый Прилив (Любительский Перевод)/Покарточная Сборка'),
    ('On the Road Again', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_06 Снова в Пути (Любительский Перевод)/Покарточная Сборка'),
    ('Laid to Rest', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_07 Упокоение (Любительский Перевод)/Покарточная Сборка'),
    ('Path of the Righteous', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_08 Путь Праведных (Любительский Перевод)/Покарточная Сборка'),
    ('Relics of the Past', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_09 Реликвии Прошлого (Любительский Перевод)/Покарточная Сборка'),
    ('Hunting for Answers', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_10 Поиск Ответов (Любительский перевод)/Покарточная Сборка'),
    ('Aura of Faith', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_11 Аура Веры (Любительский перевод)/Покарточная Сборка'),
    ('Pistols and Pearls', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_12 Пистолеты и Жемчуг (Любительский перевод)/Покарточная Сборка'),
    ('Enthralling Encore', SRC / '4. Отдельные Сыщики/PI Альтернативные Сыщики и Сценарии/PI_13 Увлекательный Бис (Любительский перевод)/Покарточная Сборка'),

    ('Curse of the Rougarou', SRC / '3. Отдельные Приключения/SA_01 Проклятие Ругару (Hobby World)/Покарточная Сборка'),
    ('Carnevale of Horrors', SRC / '3. Отдельные Приключения/SA_02 Карнавал Ужасов (Hobby World)/Покарточная Сборка'),
    ('The Labyrinths of Lunacy', SRC / '3. Отдельные Приключения/SA_03 Лабиринты Безумия (Hobby World)/Покарточная Сборка'),
    ('Guardians of the Abyss', SRC / '3. Отдельные Приключения/SA_04 Стражи Бездны (Hobby World)/Покарточная Сборка'),
    ('Murder at the Excelsior Hotel', SRC / '3. Отдельные Приключения/SA_05 Убийство в Отеле Эксельсиор (Hobby World)/Покарточная Сборка'),
    ('The Blob That Ate Everything', SRC / '3. Отдельные Приключения/SA_06_01 Капля, Поглотившая Всё (Hobby World)/Покарточная Сборка'),
    ('The Blob That Ate Everything ELSE!', SRC / '3. Отдельные Приключения/SA_06_02 Капля, Поглотившая Всё Остальное! (Любительский Перевод)/Покарточная Сборка'),
    ('War of the Outer Gods', SRC / '3. Отдельные Приключения/SA_07 Война Внешних Богов (Hobby World)/Покарточная Сборка'),
    ('Machinations Through Time', SRC / '3. Отдельные Приключения/SA_08 Махинации Сквозь Время (Hobby World)/Покарточная Сборка'),
    ('Fortune and Folly', SRC / '3. Отдельные Приключения/SA_09 Фортуна и Безрассудство (Hobby World)/Покарточная Сборка'),

    ('Return to the Night of the Zealot', SRC / '2. Возвращения/01R Возвращение в Ночь Фанатички (Hobby World)/Покарточная Сборка'),
    ('Return to the Dunwich Legacy', SRC / '2. Возвращения/02R Возвращение в Наследие Данвича (Hobby World)/Покарточная Сборка'),
    ('Return to the Path to Carcosa', SRC / '2. Возвращения/03R Возвращение в Путь в Каркозу (Hobby World)/Покарточная Сборка'),
    ('Return to the Forgotten Age', SRC / '2. Возвращения/04R Возвращение в Забытую Эпоху (Hobby World)/Покарточная Сборка'),
    ('Return to the Circle Undone', SRC / '2. Возвращения/05R Возвращение в Нарушенный Круг (Hobby World)/Покарточная Сборка'),
]

FIXED_PREFIX_PACKS = {name: ('900', 2) for name in [
    'Read or Die', 'All or Nothing', 'Bad Blood', 'By the Book', 'Red Tide Rising',
    'On the Road Again', 'Laid to Rest', 'Path of the Righteous', 'Relics of the Past',
    'Hunting for Answers', 'Aura of Faith', 'Pistols and Pearls', 'Enthralling Encore',
]}

SUBFOLDER_OFFSETS = {
    'Хемлок-Вейл Кампания': 500,
    'Краю Земли Кампания': 500,
    'Алые Ключи Кампания': 500,
}

cards = json.load(CARDS_EN.open(encoding='utf-8'))
OFFICIAL = {str(c['code']) for c in cards if c.get('code')}
TYPE_BY_CODE = {str(c['code']): c.get('type_code') for c in cards if c.get('code')}
by_pack = defaultdict(list)
for c in cards:
    if c.get('pack_name'):
        by_pack[c['pack_name']].append(c['code'])


def landscape_transpose(code):
    base = re.sub(r'[ab]$', '', code)
    is_back = code.endswith('b')
    t = TYPE_BY_CODE.get(code) or TYPE_BY_CODE.get(base)
    if t in ('act', 'agenda', 'investigator'):
        return 2 if is_back else 1
    return None


def get_wh(path):
    try:
        r = subprocess.run(
            ['ffprobe', '-v', 'error', '-select_streams', 'v:0',
             '-show_entries', 'stream=width,height', '-of', 'csv=p=0', str(path)],
            capture_output=True, text=True,
        )
        w, h = r.stdout.strip().split(',')
        return int(w), int(h)
    except Exception:
        return None


def rank_source(path):
    stem = path.stem.lower()
    copy_match = re.fullmatch(r'.*-(\d+)$', stem)
    copy_num = int(copy_match.group(1)) if copy_match else 0
    ext_score = {'.png': 0, '.jpg': 1, '.jpeg': 1, '.webp': 2, '.avif': 3}.get(path.suffix.lower(), 9)
    rel = str(path).lower()
    old_penalty = 5 if '/old/' in rel else 0
    hidden_penalty = 2 if 'сокрытые карты' in rel else 0
    return (old_penalty, hidden_penalty, copy_num, ext_score, len(path.name))


def best_code(prefix, n, side):
    base = f'{prefix}{n:03d}'
    if side == 'a':
        return f'{base}a' if f'{base}a' in OFFICIAL else (base if base in OFFICIAL else f'{base}a')
    if side == 'b':
        return f'{base}b'
    if base in OFFICIAL:
        return base
    if f'{base}a' in OFFICIAL:
        return f'{base}a'
    return base


def offset_for(path: Path) -> int:
    s = str(path)
    for key, off in SUBFOLDER_OFFSETS.items():
        if key in s:
            return off
    return 0


def map_stem_cyclical(prefix, stem, offset=0):
    stem = stem.lower()
    if stem.endswith('-mini'):
        return []
    m = re.fullmatch(r'(\d{1,3})([ab])-(\d{1,3})([ab])', stem)
    if m:
        a, s1, b, s2 = m.groups()
        a, b = int(a) + offset, int(b) + offset
        return [best_code(prefix, i, s1) for i in range(a, b + 1)] if s1 == s2 and a <= b else []
    m = re.fullmatch(r'(\d{1,3})([ab]?)-(\d+)', stem)
    if m:
        n, side, _copy = m.groups()
        return [best_code(prefix, int(n) + offset, side)]
    m = re.fullmatch(r'(\d{1,3})([ab]?)', stem)
    if m:
        n, side = m.groups()
        return [best_code(prefix, int(n) + offset, side)]
    return []


def base_num(code):
    m = re.match(r'^(\d+)', code)
    return int(m.group(1)) if m else -1


def build_slots(pack_name):
    groups = defaultdict(list)
    for code in by_pack.get(pack_name, []):
        groups[base_num(code)].append(code)
    slots = []
    for base in sorted(groups.keys()):
        entry = groups[base]
        plain = [c for c in entry if not re.search(r'[ab]$', c)]
        slots.append({
            'plain': plain[0] if plain else None,
            'a': next((c for c in entry if c.endswith('a')), None),
            'b': next((c for c in entry if c.endswith('b')), None),
        })
    return slots


def map_stem_positional(stem):
    stem = stem.lower()
    if stem.endswith('-mini'):
        return []
    m = re.fullmatch(r'(\d{1,3})([ab])-(\d{1,3})([ab])', stem)
    if m:
        a, s1, b, s2 = m.groups()
        a, b = int(a), int(b)
        return [(i, s1) for i in range(a, b + 1)] if s1 == s2 and a <= b else []
    m = re.fullmatch(r'(\d{1,3})([ab]?)-(\d+)', stem)
    if m:
        n, side, _copy = m.groups()
        return [(int(n), side or None)]
    m = re.fullmatch(r'(\d{1,3})([ab]?)', stem)
    if m:
        n, side = m.groups()
        return [(int(n), side or None)]
    return []


def fixed_code(prefix, width, n, side):
    base = f'{prefix}{n:0{width}d}'
    if side == 'a':
        return f'{base}a' if f'{base}a' in OFFICIAL else base
    if side == 'b':
        return f'{base}b'
    return base


mapping = {}  # code -> src path

# 1) Cyclical (cycles 00-11)
for cycle_dir in sorted(p for p in CYCLES_ROOT.iterdir() if p.is_dir()):
    m = re.match(r'^(\d{2})', cycle_dir.name)
    if not m:
        continue
    prefix = m.group(1)
    raw_folder = cycle_dir / 'Покарточная Сборка'
    if not raw_folder.exists():
        continue
    for p in raw_folder.rglob('*'):
        if not p.is_file() or p.suffix.lower() not in {'.png', '.jpg', '.jpeg', '.webp'}:
            continue
        for code in map_stem_cyclical(prefix, p.stem, offset_for(p)):
            if code not in OFFICIAL and not code.endswith('b'):
                continue
            cur = mapping.get(code)
            if cur is None or rank_source(p) < rank_source(cur):
                mapping[code] = p

cyclical_count = len(mapping)

# 2) Positional / fixed-prefix (SI/PI/SA/Returns)
report = []
for pack_name, folder in STANDALONE_TARGETS:
    if not folder.exists():
        report.append((pack_name, 'MISSING_FOLDER', 0))
        continue
    fixed = FIXED_PREFIX_PACKS.get(pack_name)
    slots = None if fixed else build_slots(pack_name)
    if not fixed and not slots:
        report.append((pack_name, 'NO_CARDS_IN_JSON', 0))
        continue
    candidates = defaultdict(list)
    for p in folder.rglob('*'):
        if not p.is_file() or p.suffix.lower() not in {'.png', '.jpg', '.jpeg', '.webp'}:
            continue
        for n, side in map_stem_positional(p.stem):
            if fixed:
                prefix, width = fixed
                code = fixed_code(prefix, width, n, side)
            else:
                if n < 1 or n > len(slots):
                    continue
                slot = slots[n - 1]
                code = (slot['a'] or slot['plain']) if side == 'a' else (slot['b'] if side == 'b' else (slot['plain'] or slot['a']))
            if code:
                candidates[code].append(p)
    mapped_here = 0
    for code, paths in candidates.items():
        if code not in OFFICIAL and not code.endswith('b'):
            continue
        mapping[code] = sorted(paths, key=rank_source)[0]
        mapped_here += 1
    report.append((pack_name, 'OK', mapped_here))

print('=== standalone/returns report ===')
for name, status, n in report:
    print(f'{name:40s} {status:16s} mapped={n}')
print(f'cyclical mapped: {cyclical_count}, total mapped: {len(mapping)}')

# 3) Convert: copy -> rotate -> AVIF encode, straight to the final path.
import tempfile

converted = 0
failed = []
for i, (code, src) in enumerate(sorted(mapping.items()), 1):
    dst = RU_AVIF_DIR / f'{code}.avif'
    if dst.exists() and dst.stat().st_mtime >= src.stat().st_mtime:
        continue
    with tempfile.TemporaryDirectory() as td:
        work = Path(td) / f'work{src.suffix}'
        work.write_bytes(src.read_bytes())
        transpose = landscape_transpose(code)
        if transpose is not None:
            wh = get_wh(work)
            if wh and wh[1] > wh[0]:
                rotated = Path(td) / f'rot{src.suffix}'
                r = subprocess.run(
                    ['ffmpeg', '-y', '-i', str(work), '-vf', f'transpose={transpose}', '-q:v', '2', str(rotated)],
                    capture_output=True,
                )
                if r.returncode == 0:
                    work = rotated
        r = subprocess.run(
            ['ffmpeg', '-y', '-i', str(work), '-c:v', 'libsvtav1', '-crf', '35', '-pix_fmt', 'yuv420p', str(dst)],
            capture_output=True,
        )
        if r.returncode != 0:
            failed.append(code)
            continue
    converted += 1
    if i % 500 == 0:
        print(f'...{i}/{len(mapping)} processed ({converted} converted)')

print(f'converted {converted} new/updated files, {len(failed)} failed')
if failed:
    print('failed codes (first 20):', failed[:20])

ru_paths = sorted(f'cards/{p.stem}.avif' for p in RU_AVIF_DIR.glob('*.avif'))
RU_DIGEST.write_text(json.dumps(ru_paths, ensure_ascii=False, indent=2), encoding='utf-8')
print(f'digest written: {len(ru_paths)} entries -> {RU_DIGEST}')
