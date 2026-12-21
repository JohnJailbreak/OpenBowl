"""Build just the NFL Exhibition banks from the supplied M27 archives (Python 3.11+, FFmpeg)."""
import argparse
import csv
import hashlib
import io
import json
import subprocess
import tempfile
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
TARGET = HERE.parent / 'Sources' / 'NFLAudio'


def prepare(row, source, cache):
    clip = row['clip_id']
    if hashlib.sha256(source).hexdigest() != row['sha256']:
        raise ValueError('Bad source hash for ' + clip)
    target = cache / (clip + '.m4a')
    if target.exists():
        return
    # Channels in clips.csv start at one. Keep solo announcers at full level,
    # and avoid mixing unused stems or LFE into the field and music beds.
    active = [int(i)-1 for i in row['active_channels'].split(';')]
    cat = int(row['category_id'])
    stereo = len(active) >= 2 and cat in (12, 13, 14, 15, 16, 18, 20)
    if stereo and active == [0, 1, 2, 4, 5]:
        pan = 'pan=stereo|c0=0.42*c0+0.18*c2+0.40*c4|c1=0.42*c1+0.18*c2+0.40*c5'
    elif stereo:
        pan = 'pan=stereo|c0<' + '+'.join(f'c{i}' for i in active[::2])
        pan += '|c1<' + '+'.join(f'c{i}' for i in active[1::2])
    else:
        pan = 'pan=mono|c0<' + '+'.join(f'c{i}' for i in active)
    tag = row['asset_tag']
    # Only shorten non-dialogue. Preserve an attack margin on quick impacts.
    start = max(0, float(row['signal_start_ms'] or 0)/1000 - 0.055)
    length = float(row['seconds']) - start
    cap = {13: 7, 14: 8, 15: 6, 16: 4, 18: 25, 20: 7}.get(cat)
    if cat == 12 and stereo:
        cap = 21 if 'bed' in tag or 'swell' in tag else 4
    if tag == 'fld_col_engaged_nwa':
        cap = 2.3
    filters = [pan, f'atrim=start={start}', 'asetpts=PTS-STARTPTS']
    # Limit boost on already mastered clips. Don't raise quiet room noise.
    gain = min(8, -3 - float(row['output_peak_dbfs']))
    filters.append(f'volume={gain}dB')
    if cap and length > cap:
        filters.extend([f'atrim=duration={cap}', f'afade=t=out:st={cap-0.45}:d=0.45'])
    temp = target.with_suffix('.part.m4a')
    path = cache / Path(row['member']).name
    path.write_bytes(source)
    return path, ','.join(filters), stereo, temp, target


def encode(batch, cache):
    # Amortize decoder startup without concatenating unrelated voices.
    inputs, outputs, files = [], [], []
    try:
        for row, source in batch:
            job = prepare(row, source, cache)
            if not job:
                continue
            path, filters, stereo, temp, target = job
            inputs.extend(['-threads', '1', '-i', str(path)])
            outputs.extend(['-map', f'{len(files)}:a:0', '-af', filters,
                            '-map_metadata', '-1', '-ar', '32000' if stereo else '24000',
                            '-threads', '1', '-c:a', 'aac', '-b:a', '72k' if stereo else '36k',
                            '-fflags', '+bitexact', '-flags:a', '+bitexact', str(temp)])
            files.append((path, temp, target))
        if not files:
            return
        subprocess.run(['ffmpeg', '-nostdin', '-v', 'error', '-xerror', '-filter_threads', '1',
                        '-y', *inputs, *outputs], check=True)
        for _, temp, target in files:
            if temp.stat().st_size < 650:
                raise ValueError('Empty output for ' + str(target))
            temp.replace(target)
    finally:
        for path, temp, _ in files:
            path.unlink(missing_ok=True)
            temp.unlink(missing_ok=True)


def build(directory, output, cache, verify):
    groups = json.loads((HERE / 'nfl-selection.json').read_text())
    missing = {clip for ids in groups.values() for clip in ids}
    sources = json.loads((HERE / 'nfl-archives.json').read_text())
    cache.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(max_workers=4) as pool:
        for name, expected in sources.items():
            path, = directory.glob('*' + name)
            if verify:
                with path.open('rb') as f:
                    if hashlib.file_digest(f, 'sha256').hexdigest() != expected['sha256']:
                        raise ValueError('Wrong archive ' + name)
            with zipfile.ZipFile(path) as z, z.open('clips.csv') as table:
                jobs, batch, count = [], [], 0
                for row in csv.DictReader(io.TextIOWrapper(table, encoding='utf-8-sig')):
                    clip = row['clip_id']
                    if clip not in missing:
                        continue
                    missing.remove(clip)
                    count += 1
                    batch.append((row, z.read(row['member'])))
                    if len(batch) == 32:
                        jobs.append(pool.submit(encode, batch, cache))
                        batch = []
                if batch:
                    jobs.append(pool.submit(encode, batch, cache))
                for job in jobs:
                    job.result()
                print(name, count, 'samples', flush=True)
    if missing:
        raise ValueError('Missing recordings ' + str(sorted(missing)))
    pack(groups, output, cache)


def pack(groups, output, cache):
    output.mkdir(parents=True, exist_ok=True)
    samples, bank, part = {}, bytearray(), 1
    canonical, aliases = {}, {}
    for clip in sorted({c for ids in groups.values() for c in ids}):
        data = (cache / (clip + '.m4a')).read_bytes()
        # Separate source IDs can carry the very same take. Keep one
        # recording and one entry per cue so it has a fair shuffle weight.
        digest = hashlib.sha256(data).digest()
        aliases[clip] = canonical.setdefault(digest, clip)
        if aliases[clip] != clip:
            continue
        if len(bank) + len(data) > 10 * 1024 * 1024:
            (output / f'pro{part}.bank').write_bytes(bank)
            bank, part = bytearray(), part+1
        samples[clip] = dict(bank=f'pro{part}', offset=len(bank), length=len(data))
        bank.extend(data)
    (output / f'pro{part}.bank').write_bytes(bank)
    for old in output.glob('pro*.bank'):
        if old.stem[3:].isdigit() and int(old.stem[3:]) > part:
            old.unlink()
    groups = {key: list(dict.fromkeys(aliases[clip] for clip in ids))
              for key, ids in groups.items()}
    (output / 'catalog.json').write_text(json.dumps(dict(groups=groups, samples=samples),
                                                     separators=(',', ':'), sort_keys=True) + '\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archives', type=Path, required=True)
    parser.add_argument('--output', type=Path, default=TARGET)
    parser.add_argument('--cache', type=Path, help='Reuse encodes from the same sources and settings')
    parser.add_argument('--verify', action='store_true', help='Also verify all 19 complete archives')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        build(args.archives, args.output, args.cache or Path(tmp), args.verify)
