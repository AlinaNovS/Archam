"""
Secondary RU card-image source: Chr1Z93/SCED-downloads (GitHub releases), the
Tabletop Simulator "SCED" mod's community-maintained Russian scan bags.

Ports the proven technique from the old (pre-rebase) pipeline's
prepare_ru_sced_cards.py to the new per-language-digest mechanism (see
build_ru_images.py / project_arkham_rclone memory): download
russian_campaigns.json + russian_playercards.json, match official-content
codes via GMNotes.id (a plain arkhamdb numeric string for official cards),
crop per-code from shared TTS atlas sheets using the CustomDeck
NumWidth/NumHeight + CardID formula, rotate act/agenda/investigator-front
codes (transpose=2 -- confirmed direction for THIS source, independent of
the Mac-scan pipeline's own front/back rule), encode to AVIF, and merge into
frontend/src/digests/ru.json + frontend/public/img/arkham/ru/cards/.

Only fills codes missing from the current digest -- never overwrites a code
already covered by the Mac-scan pass (build_ru_images.py), which is always
the higher-quality source when both exist.

Usage: python3 scripts/ru-assets/build_ru_images_sced.py [--release latest|vX.Y.Z]
"""
import argparse
import json
import re
import subprocess
import urllib.request
from pathlib import Path

FRONTEND = Path('/Users/alinanovikova/ArkhamHorror-git/frontend')
CARDS_EN = FRONTEND / 'public/cards_en.json'
RU_AVIF_DIR = FRONTEND / 'public/img/arkham/ru/cards'
RU_DIGEST = FRONTEND / 'src/digests/ru.json'
RU_AVIF_DIR.mkdir(parents=True, exist_ok=True)

KNOWN_BAGS = ['russian_campaigns.json', 'russian_playercards.json']
ROTATE_TYPES = {'act', 'agenda', 'investigator'}


def gh_api(url):
    req = urllib.request.Request(url, headers={'User-Agent': 'arkham-ru-pipeline'})
    return json.loads(urllib.request.urlopen(req, timeout=30).read())


def fetch_release(tag):
    url = (
        'https://api.github.com/repos/Chr1Z93/SCED-downloads/releases/latest'
        if tag == 'latest'
        else f'https://api.github.com/repos/Chr1Z93/SCED-downloads/releases/tags/{tag}'
    )
    return gh_api(url)


def download(url, dest: Path):
    req = urllib.request.Request(url, headers={'User-Agent': 'arkham-ru-pipeline'})
    with urllib.request.urlopen(req, timeout=60) as r, open(dest, 'wb') as f:
        f.write(r.read())


def walk_cards(obj, out):
    if isinstance(obj, dict):
        if obj.get('Name') in ('Card', 'CardCustom'):
            out.append(obj)
        for v in obj.values():
            walk_cards(v, out)
    elif isinstance(obj, list):
        for v in obj:
            walk_cards(v, out)


def get_wh(path):
    r = subprocess.run(
        ['ffprobe', '-v', 'error', '-select_streams', 'v:0',
         '-show_entries', 'stream=width,height', '-of', 'csv=p=0', str(path)],
        capture_output=True, text=True,
    )
    w, h = r.stdout.strip().split(',')
    return int(w), int(h)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--release', default='latest')
    ap.add_argument('--workdir', default='/tmp/sced-cards')
    args = ap.parse_args()

    work = Path(args.workdir)
    work.mkdir(parents=True, exist_ok=True)

    print(f'Fetching SCED-downloads release: {args.release}')
    release = fetch_release(args.release)
    print('  tag:', release['tag_name'])
    assets = {a['name']: a['browser_download_url'] for a in release.get('assets', [])}

    bag_paths = {}
    for bag in KNOWN_BAGS:
        if bag not in assets:
            print(f'  WARNING: {bag} not found in this release, skipping')
            continue
        dest = work / bag
        download(assets[bag], dest)
        bag_paths[bag] = dest
        print(f'  downloaded {bag} ({dest.stat().st_size} bytes)')

    cards_en = json.load(CARDS_EN.open(encoding='utf-8'))
    official = {str(c['code']): c for c in cards_en if c.get('code')}

    existing_digest = set(json.loads(RU_DIGEST.read_text(encoding='utf-8'))) if RU_DIGEST.exists() else set()
    mapped = {k[len('cards/'):].rsplit('.', 1)[0] for k in existing_digest if k.startswith('cards/')}
    missing = sorted(code for code in official if code not in mapped)
    print(f'Site-wide missing codes (vs current ru.json): {len(missing)}')
    missing_set = set(missing)

    all_cards = []
    for bag, path in bag_paths.items():
        cards = []
        walk_cards(json.loads(path.read_text(encoding='utf-8')), cards)
        all_cards.extend(cards)
    print(f'Total card-like objects across bags: {len(all_cards)}')

    by_code = {}
    for c in all_cards:
        gm = c.get('GMNotes')
        if not isinstance(gm, str) or not gm.strip():
            continue
        try:
            cid = json.loads(gm).get('id')
        except Exception:
            continue
        if cid and str(cid) in missing_set and str(cid) not in by_code:
            by_code[str(cid)] = c

    print(f'Matched {len(by_code)} of {len(missing)} missing codes')
    if not by_code:
        print('Nothing to do.')
        return

    url_to_file = {}
    atlas_dir = work / 'atlases'
    atlas_dir.mkdir(exist_ok=True)
    urls = sorted({c['CustomDeck'][next(iter(c['CustomDeck']))]['FaceURL'] for c in by_code.values()})
    print(f'Unique source images to download: {len(urls)}')
    for i, url in enumerate(urls, 1):
        dest = atlas_dir / f'atlas_{i:03d}.jpg'
        if not dest.exists():
            try:
                download(url, dest)
            except Exception as e:
                print(f'  FAILED to download {url}: {e}')
                continue
        url_to_file[url] = dest

    crops_dir = work / 'crops'
    crops_dir.mkdir(exist_ok=True)
    added, failed = [], []

    for i, (code, c) in enumerate(sorted(by_code.items()), 1):
        cd = c.get('CustomDeck', {})
        deck_key, info = next(iter(cd.items()))
        url = info.get('FaceURL')
        src = url_to_file.get(url)
        if src is None:
            failed.append((code, 'no source file'))
            continue
        nw, nh = info.get('NumWidth', 1), info.get('NumHeight', 1)
        out_jpg = crops_dir / f'{code}.jpg'
        if nw == 1 and nh == 1:
            out_jpg.write_bytes(src.read_bytes())
        else:
            cid = c.get('CardID')
            idx = cid - int(deck_key) * 100
            row, col = idx // nw, idx % nw
            w, h = get_wh(src)
            cw, ch = w // nw, h // nh
            x, y = col * cw, row * ch
            r = subprocess.run(
                ['ffmpeg', '-y', '-i', str(src), '-vf', f'crop={cw}:{ch}:{x}:{y}', '-q:v', '2', str(out_jpg)],
                capture_output=True,
            )
            if r.returncode != 0:
                failed.append((code, 'crop failed'))
                continue

        base = re.sub(r'[ab]$', '', code)
        type_code = official.get(code, {}).get('type_code') or official.get(base, {}).get('type_code')
        dst = RU_AVIF_DIR / f'{code}.avif'
        work_img = out_jpg
        if type_code in ROTATE_TYPES:
            rotated = crops_dir / f'{code}.rot.jpg'
            r = subprocess.run(
                ['ffmpeg', '-y', '-i', str(out_jpg), '-vf', 'transpose=2', '-q:v', '2', str(rotated)],
                capture_output=True,
            )
            if r.returncode != 0:
                failed.append((code, 'rotate failed'))
                continue
            work_img = rotated
        r = subprocess.run(
            ['ffmpeg', '-y', '-i', str(work_img), '-c:v', 'libsvtav1', '-crf', '35', '-pix_fmt', 'yuv420p', str(dst)],
            capture_output=True,
        )
        if r.returncode != 0:
            failed.append((code, 'avif encode failed'))
            continue
        added.append(code)
        if i % 100 == 0:
            print(f'...{i}/{len(by_code)} processed')

    print(f'Added {len(added)} codes, {len(failed)} failed')
    for code, reason in failed[:20]:
        print(f'  FAILED {code}: {reason}')

    ru_paths = sorted(f'cards/{p.stem}.avif' for p in RU_AVIF_DIR.glob('*.avif'))
    RU_DIGEST.write_text(json.dumps(ru_paths, ensure_ascii=False, indent=2), encoding='utf-8')
    print(f'digest updated: {len(ru_paths)} entries -> {RU_DIGEST}')


if __name__ == '__main__':
    main()
