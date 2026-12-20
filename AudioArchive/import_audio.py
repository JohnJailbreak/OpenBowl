#!/usr/bin/env python3
"""Search the full recording index, export originals or build the offline iOS set."""
import argparse
import csv
import gzip
import hashlib
import json
import subprocess
import tempfile
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
TARGET = HERE.parent / 'Sources' / 'CollegeAudio'


def index():
    with gzip.open(HERE / 'CFB27_Search.csv.gz', 'rt', encoding='utf-8-sig', newline='') as stream:
        yield from csv.DictReader(stream)


def archive(directory, name):
    path = directory / name
    if path.is_file():
        return path
    return directory / name.replace('.zip', '(1).zip')


def verify(directory):
    for name, record in json.loads((HERE / 'archives.json').read_text()).items():
        digest = hashlib.sha256()
        with archive(directory, name).open('rb') as stream:
            for block in iter(lambda: stream.read(1024 * 1024), b''):
                digest.update(block)
        if digest.hexdigest() != record['sha256']:
            raise ValueError('Unexpected archive contents for ' + name)
        print(name, record['clips'], 'OK')


def encode(row, data, kind, output):
    active = [int(value) - 1 for value in row['active_channels'].split(';')]
    if len(active) == 4:
        pan = 'stereo|c0=0.5*c0+0.5*c2|c1=0.5*c1+0.5*c3'
    elif len(active) == 2:
        pan = 'stereo|c0=c%d|c1=c%d' % tuple(active)
    elif len(active) == 1:
        pan = 'mono|c0=c%d' % active[0]
    else:
        raise ValueError('Review channels for ' + row['clip_id'])
    filters = ['pan=' + pan]
    if row['event'] == 'Crowd bed':
        filters += ['volume=11dB']
    if kind == 'band':
        length = min(6, float(row['clip_seconds']))
        filters += [f'atrim=duration={length}', f'afade=t=out:st={length-1.2}:d=1.2']
    if kind in ('fx', 'booth'):
        filters += ['silenceremove=start_periods=1:start_duration=0.003:start_threshold=-55dB:start_silence=0.02']
    bitrate = '112k' if kind == 'music' else ('96k' if 'stereo' in pan else '64k')
    subprocess.run(['ffmpeg','-nostdin','-v','error','-threads','1','-filter_threads','1',
                    '-i','pipe:0','-af',','.join(filters),'-map_metadata','-1',
                    '-c:a','aac','-b:a',bitrate,'-fflags','+bitexact','-flags:a','+bitexact',
                    '-y',str(output)], input=data, check=True)
    if output.stat().st_size < 800:
        raise ValueError('Empty sample ' + row['clip_id'])


def build(directory, output, cache):
    groups = json.loads((HERE / 'selection.json').read_text())
    kinds = {}
    for group, ids in groups.items():
        kind = ('music' if group in ('title', 'menu') else 'band' if group.startswith('band.')
                else 'booth' if group.startswith('call.') else 'fx')
        for clip in ids:
            kinds[clip] = kind
    rows = {r['clip_id']: r for r in index() if r['clip_id'] in kinds}
    if rows.keys() != kinds.keys():
        raise ValueError(kinds.keys() - rows.keys())
    output.mkdir(parents=True, exist_ok=True)
    # Limit open archives and in-flight input buffers to one ZIP at a time.
    with ThreadPoolExecutor(max_workers=4) as pool:
        for name in sorted({r['archive'] for r in rows.values()}):
            with zipfile.ZipFile(archive(directory, name)) as z:
                jobs = []
                for clip, row in rows.items():
                    if row['archive'] != name:
                        continue
                    sample = cache / (clip + '.m4a')
                    if not sample.exists():
                        jobs.append(pool.submit(encode, row, z.read(row['member']), kinds[clip], sample))
                for job in jobs:
                    job.result()
            print(name, len(jobs), 'encoded', flush=True)
    # Song files stream independently. Short clips share an indexed bank per role.
    ranges = {}
    for kind in ('music', 'band', 'fx', 'booth'):
        bank = bytearray()
        for clip in sorted(k for k, v in kinds.items() if v == kind):
            data = (cache / (clip + '.m4a')).read_bytes()
            if kind == 'music':
                (output / (clip + '.m4a')).write_bytes(data)
            else:
                ranges[clip] = dict(bank=kind, offset=len(bank), length=len(data))
                bank.extend(data)
        if bank:
            (output / (kind + '.bank')).write_bytes(bank)
    (output / 'catalog.json').write_text(json.dumps(dict(groups=groups, samples=ranges),
                                                   indent=2, sort_keys=True) + '\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=['search', 'extract', 'verify', 'build'])
    parser.add_argument('terms', nargs='*')
    parser.add_argument('--archives', type=Path, default=Path.cwd())
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    if args.command == 'verify':
        verify(args.archives)
    elif args.command == 'build':
        with tempfile.TemporaryDirectory() as tmp:
            build(args.archives, args.output or TARGET, Path(tmp))
    elif not args.terms:
        parser.error('Enter search terms or clip IDs')
    elif args.command == 'search':
        for row in index():
            if all(t.casefold() in ' '.join(row.values()).casefold() for t in args.terms):
                print(*(row[k] for k in ('clip_id','archive','when_to_play','transcript_auto')), sep='\t')
    else:
        output = args.output or Path.cwd()
        output.mkdir(parents=True, exist_ok=True)
        wanted = set(args.terms)
        for row in index():
            if row['clip_id'] in wanted:
                with zipfile.ZipFile(archive(args.archives, row['archive'])) as z:
                    (output / Path(row['member']).name).write_bytes(z.read(row['member']))
                wanted.remove(row['clip_id'])
        if wanted:
            parser.error('Unknown IDs: ' + ', '.join(sorted(wanted)))


if __name__ == '__main__':
    main()
