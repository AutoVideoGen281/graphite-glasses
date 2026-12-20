"""Score same-clock acoustic traces. No simulated trials count as phone evidence."""
import argparse
import csv
import re
from collections import defaultdict

COLUMNS = ['condition', 'trial_id', 'release_us', 'first_audible_us', 'outcome']
OUTCOMES = {'ok', 'no_audio', 'timeout', 'disconnected', 'false_start', 'duplicate_audio'}
U64 = (1 << 64) - 1


def us(value):
    if not re.fullmatch(r'[0-9]{1,20}', value):
        raise ValueError('expected an unsigned integer timestamp in microseconds')
    number = int(value)
    if number > U64:
        raise ValueError('timestamp exceeds uint64')
    return number


def load_trials(lines):
    reader = csv.reader(lines, strict=True)
    if next(reader, None) != COLUMNS:
        raise ValueError('expected header: ' + ','.join(COLUMNS))
    groups, seen = defaultdict(list), set()
    for row in reader:
        try:
            if len(row) != 5:
                raise ValueError('expected exactly five fields')
            condition, trial, release, audible, outcome = [x.strip() for x in row]
            if not condition or not trial:
                raise ValueError('condition and trial_id are required')
            key = condition, trial
            if key in seen:
                raise ValueError(f'duplicate trial {trial!r} in {condition!r}')
            if outcome not in OUTCOMES:
                raise ValueError(f'unknown outcome {outcome!r}')
            start = us(release)
            if outcome == 'ok':
                end = us(audible)
                if end < start:
                    raise ValueError('speaker onset preceded release on the same clock')
                value = end - start
            else:
                if audible:
                    us(audible)
                value = None
            seen.add(key)
            groups[condition].append(value)
        except ValueError as exc:
            raise ValueError(f'line {reader.line_num}: {exc}') from exc
    return groups


def metrics(values):
    timed = sorted(x for x in values if x is not None)
    all_count = len(values)

    def rank(p):
        i = (all_count * p + 99) // 100
        return timed[i - 1] if 1 <= i <= len(timed) else None

    return all_count, all_count - len(timed), rank(50), rank(95)


def locked_pass(groups):
    n, misses, _, p95 = metrics(groups.get('locked', []))
    return n >= 30 and misses == 0 and p95 is not None and p95 < 4_000_000


def main():
    arg = argparse.ArgumentParser(description=__doc__)
    arg.add_argument('capture_csv')
    args = arg.parse_args()
    try:
        with open(args.capture_csv, encoding='utf-8-sig', newline='') as f:
            groups = load_trials(f)
    except (OSError, UnicodeError, ValueError, csv.Error) as exc:
        print(f'INVALID: {exc}')
        return 2
    fmt = lambda us: 'not reached' if us is None else f'{us/1000:.3f} ms'
    for k, v in sorted(groups.items()):
        n, misses, med, p95 = metrics(v)
        print(f'{k}: {n} attempts, {misses} misses, p50={fmt(med)}, p95={fmt(p95)}')
    passed = locked_pass(groups)
    print('Locked voice gate: ' + ('PASS' if passed else 'FAIL'))
    return 0 if passed else 1


if __name__ == '__main__':
    raise SystemExit(main())
