"""Check that the coverage review rejects damaged copies of a qualified report."""
import argparse
import json
from pathlib import Path
import re
import shutil
import tempfile
from unittest.mock import patch

import review_coverage as review


def must_reject(label, message, check, *args):
    try:
        check(*args)
    except ValueError as error:
        if message not in str(error):
            raise
    else:
        raise AssertionError(f'{label} was accepted')
    print(f'PASS {label} rejected')


def run(report, snapshot, temporary):
    baseline = review.review(report, snapshot)
    if not review.closed(baseline):
        raise ValueError('Supply a closed reference report')
    config = json.loads((snapshot / 'configuration.json').read_text())
    channels = config['channels']
    copied = temporary / 'report'
    copied.mkdir()
    for item in report.iterdir():
        (copied / item.name).symlink_to(item, target_is_directory=item.is_dir())

    # Replace only entries in this temporary directory. Writing through a
    # symlink would corrupt the original qualification report.
    def replace(name, text):
        path = copied / name
        path.unlink()
        path.write_text(text)

    results = (report / 'regression-results.txt').read_text()
    replace('regression-results.txt', results + 'FAIL test=failed_run seed=1\n')
    must_reject('failed simulation', 'Unsuccessful regression result', review.bound_inputs, copied, snapshot)
    largest_seed = max(map(int, re.findall(r'^PASS test=\w+ seed=(\d+)$', results, re.M)))
    replace('regression-results.txt', re.sub(r'seed=\d+', f'seed={largest_seed + 1}', results, count=1))
    must_reject('substituted seed', 'do not match merged simulations', review.bound_inputs, copied, snapshot)
    replace('regression-results.txt', results)

    merge = json.loads((report / 'merge-result.json').read_text())
    merge['merged_fingerprint'] = 'invalid'
    replace('merge-result.json', json.dumps(merge))
    must_reject('incorrect database', 'does not match the completed merge', review.bound_inputs, copied, snapshot)

    text = (report / 'dma/functional.txt').read_text()
    changed, count = re.subn(r'^Crosses\s+\d+[^\n]*\n', '', text, count=1, flags=re.M)
    if count != 1:
        raise ValueError('No functional cross to mutate')
    (temporary / 'functional.txt').write_text(changed)
    must_reject('missing functional cross', 'bin totals disagree', review.functional_coverage, temporary, channels)

    review_dir = temporary / 'waivers'
    review_dir.mkdir()
    for name in ('reasons.json', 'points.tsv'):
        shutil.copyfile(review.REVIEWS / name, review_dir / name)
    reasons = review_dir / 'reasons.json'
    original = reasons.read_text()
    damaged = json.loads(original)
    damaged[next(iter(damaged))]['evidence'] = 'missing-coverage-evidence'
    reasons.write_text(json.dumps(damaged))
    with patch.object(review, 'REVIEWS', review_dir):
        must_reject('missing waiver evidence', 'Missing repository evidence', review.dispositions, channels, config['rows'])
        reasons.write_text(original)
        with (review_dir / 'points.tsv').open('a') as stream:
            reason = next(iter(damaged))
            stream.write(f'{channels}\t{reason}\tline\tintegration.dma\t999999\tmiss\t-\n')
        must_reject('stale waiver', 'no longer reported unhit', review.review, report, snapshot)

    assertions = review.assertion_results(report / 'dma')
    witness = review.WRAPPER + '.owned_core_receipt'
    attempts, _, failures, incomplete = assertions[witness]
    assertions[witness] = (attempts, 0, failures, incomplete)
    must_reject('missing assertion witness', 'Assertion stall review changed',
                review.assertion_coverage, assertions, channels)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report', type=Path)
    parser.add_argument('snapshot', type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        run(args.report.resolve(), args.snapshot.resolve(), Path(directory))
