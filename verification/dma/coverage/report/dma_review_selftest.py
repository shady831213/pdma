"""Check that the coverage review rejects damaged copies of a qualified report."""
import argparse
import gzip
from hashlib import sha256
import json
from pathlib import Path
import re
import shutil
import tempfile
from unittest.mock import patch
import xml.etree.ElementTree as ET

import review_dma as review
from coverage_inputs import fingerprint, passing_log, verify_testbench


def must_reject(label, message, check, *args):
    try:
        check(*args)
    except ValueError as error:
        if message not in str(error):
            raise
    else:
        raise AssertionError(f'{label} was accepted')
    print(f'PASS {label} rejected')


def reject_changed_proofs(directory, snapshot, channels, temporary):
    name = 'register_credit'
    reasons = {'credit': {'evidence': f'verification/dma/coverage/{name}.py'}}
    review.proofs(directory, snapshot, reasons, channels)
    receipt = (directory / name / 'result.json').read_text()
    split = json.loads((snapshot / 'configuration.json').read_text()).get('register_ports') == 2
    damaged = temporary / 'proofs' / name
    damaged.mkdir(parents=True)
    for key in ('hardware', 'program', 'checks'):
        result = json.loads(receipt)
        if key == 'hardware':
            result[key] = 'unreviewed'
        elif key == 'program':
            result[key][name + '.py'] = 'unreviewed'
        else:
            checks = result[key]['admin'] if split else result[key]
            checks['stall']['verdict'] = 'reachable'
        (damaged / 'result.json').write_text(json.dumps(result))
        must_reject(f'changed waiver proof {key}', 'input or verdict mismatch',
                    review.proofs, damaged.parent, snapshot, reasons, channels)
    if split:
        result = json.loads(receipt)
        del result['checks']['admin']
        (damaged / 'result.json').write_text(json.dumps(result))
        must_reject('omitted Admin proof', 'Missing per-port proof',
                    review.proofs, damaged.parent, snapshot, reasons, channels)


def reject_mixed_run(report, temporary, runs):
    shadow = temporary / 'native'
    final = shadow / 'merge/final/merged.vdb'
    shutil.copytree(report / 'merge/final/merged.vdb', final, symlinks=True)
    for name in ('regression-results.txt', 'databases.list'):
        (shadow / name).symlink_to(report / name)
    page = next((final / 'snps/coverage/db/testdata').glob('*/test.xml'))
    data = page.read_bytes()
    xml = ET.fromstring(gzip.decompress(data) if data.startswith(b'\x1f\x8b') else data)
    next(xml.iter('srctest')).set('seed', 'other-seed')
    page.write_bytes(ET.tostring(xml))
    merge = json.loads((report / 'merge-result.json').read_text())
    merge.update(merged_database=str(final), merged_fingerprint=fingerprint(final))
    (shadow / 'merge-result.json').write_text(json.dumps(merge))
    must_reject('native run for another seed', 'differ from native source records', review.merged_runs, shadow)

    (test, _), original = next(iter(runs.items()))
    receipt = temporary / 'receipt'
    receipt.mkdir()
    for name in ('simulation.log', 'status.txt', 'test.txt', 'seed.txt', 'invocation.txt', 'artifacts.sha256'):
        shutil.copyfile(original / name, receipt / name)
    (receipt / 'status.txt').write_text('simulation_exit=124\n')
    must_reject('changed simulation status', 'Unverified simulation artifact', passing_log, receipt, test)


def run(report, snapshot, temporary, proofs):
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

    replace('merge-result.json', (report / 'merge-result.json').read_text())
    _, _, _, build, runs = review.bound_inputs(report, snapshot)
    reject_mixed_run(report, temporary, runs)
    databases = (report / 'databases.list').read_text()
    replace('databases.list', databases + databases.splitlines()[0] + '\n')
    must_reject('duplicate database row', 'Duplicate or missing successful', review.merged_runs, copied)
    replace('databases.list', databases)
    merge = json.loads((report / 'merge-result.json').read_text())
    merge['input_fingerprints'][str(build / 'coverage.vdb')] = 'wrong build'
    replace('merge-result.json', json.dumps(merge))
    must_reject('changed build database', 'differs from merge inputs', review.merged_runs, copied)
    replace('merge-result.json', (report / 'merge-result.json').read_text())
    altered = temporary / 'oracle'
    altered.mkdir()
    shutil.copyfile(build / 'flow.sha256', altered / 'flow.sha256')
    manifest = (build / 'testbench.sha256').read_text()
    changed, n = re.subn(r'^\w+(  (?:env|\.\./dma_vip)/checking/task_checker.svh)$',
                         sha256(b'changed checker').hexdigest() + r'\1', manifest, flags=re.M)
    if n != 1:
        raise ValueError('No checking oracle in the testbench manifest')
    (altered / 'testbench.sha256').write_text(changed)
    must_reject('changed checking oracle', 'Testbench', verify_testbench, altered)
    record = altered / 'flow.sha256'
    record.write_text(record.read_text().replace(sha256(manifest.encode()).hexdigest(),
                                                 sha256(changed.encode()).hexdigest()))
    must_reject('self-consistent unreviewed checker', 'sources require review', verify_testbench, altered)
    if proofs is not None:
        reject_changed_proofs(proofs, snapshot, channels, temporary)

    (copied / 'dma').unlink()
    (copied / 'dma').mkdir()
    for item in (report / 'dma').iterdir():
        (copied / 'dma' / item.name).symlink_to(item)
    replace('dma/functional.txt', (report / 'dma/functional.txt').read_text() + '\n')
    must_reject('mixed coverage report', 'do not match the completed merge', review.review, copied, snapshot)

    plan = temporary / 'plan.txt'
    pairs = sorted(runs)
    if baseline['snapshot'] in review.DIRECTIONAL_PROFILES:
        review.check_matrix(config, runs)
        # An incomplete submitted plan can agree with its own results.
        shortened = {pair: path for pair, path in runs.items() if pair[0] != 'pdma_sg_throughput_test'}
        must_reject('omitted SG cases', 'Missing qualification pairs', review.check_matrix, config, shortened)
        pair = next(pair for pair in runs if pair[0] == 'pdma_sg_throughput_test')
        command = (runs[pair] / 'invocation.txt').read_text()
        (temporary / 'invocation.txt').write_text(command.replace('+clock_mode=random', '+clock_mode=fixed'))
        must_reject('changed clock mode', 'Changed qualification options',
                    review.check_matrix, config, {**runs, pair: temporary})
    plan.write_text(''.join(f'{test} {seed}\n' for test, seed in pairs[1:]))
    must_reject('missing planned run', 'test/seed pairs differ', review.campaign, plan, temporary, build, runs)
    plan.write_text(''.join(f'{test} {seed}\n' for test, seed in pairs))
    # A complete run includes rejection rows alongside the positive cases.
    # Remove one before testing the ledger, independently of receipt files.
    ledger = temporary / 'results.txt'
    rejection = re.search(r'^REJECTED [^\n]+$', results, re.M)
    if rejection:
        ledger.write_text(results.rstrip() + '\n' + rejection[0] + '\n')
        must_reject('duplicate checker rejection', 'negative-control results',
                    review.campaign, plan, temporary, build, runs)
    ledger.write_text(re.sub(r'^REJECTED [^\n]+\n?', '', results, count=1, flags=re.M))
    must_reject('missing checker rejections', 'negative-control results', review.campaign, plan, temporary, build, runs)

    text = (report / 'dma/functional.txt').read_text()
    changed, count = re.subn(r'^Crosses\s+\d+[^\n]*\n', '', text, count=1, flags=re.M)
    if count != 1:
        raise ValueError('No functional cross to mutate')
    (temporary / 'functional.txt').write_text(changed)
    must_reject('missing functional cross', 'bin totals disagree',
                review.functional_coverage, temporary, channels, build)
    # Correct bin totals under the wrong package must not satisfy the build.
    owner = 'pdma_vip_pkg::pdma_task_checker::irq_service'
    if owner not in text:
        raise ValueError('No channel IRQ group to mutate')
    (temporary / 'functional.txt').write_text(text.replace(owner, owner.replace('vip', 'env')))
    must_reject('wrong IRQ covergroup owner', 'Missing or unexpected PDMA covergroup',
                review.functional_coverage, temporary, channels, build)

    review_dir = temporary / 'waivers'
    review_dir.mkdir()
    for name in ('reasons.json', 'points.tsv', 'register-port-points.tsv',
                 'admin-work-points.tsv', 'atomic-disabled-points.tsv', 'slot-points.tsv'):
        shutil.copyfile(review.REVIEWS / name, review_dir / name)
    reasons = review_dir / 'reasons.json'
    original = reasons.read_text()
    damaged = json.loads(original)
    damaged[next(iter(damaged))]['evidence'] = 'missing-coverage-evidence'
    reasons.write_text(json.dumps(damaged))
    with patch.object(review, 'REVIEWS', review_dir):
        must_reject('missing waiver evidence', 'Missing repository evidence', review.dispositions, channels, config['rows'])
        damaged[next(iter(damaged))]['evidence'] = 'verification/dma/coverage-holes.md#absent-section'
        reasons.write_text(json.dumps(damaged))
        must_reject('missing waiver anchor', 'evidence section', review.dispositions, channels, config['rows'])
        reasons.write_text(original)
        digest = baseline['snapshot']
        profile = review.AXI_BEAT_PROFILES.get(digest, review.ATOMIC_DISABLED.get(digest, str(channels)))
        with (review_dir / 'points.tsv').open('a') as stream:
            reason = next(iter(damaged))
            stream.write(f'{profile}\t{reason}\tline\tintegration.dma.datapath.execution\t999999\tmiss\t-\n')
        must_reject('stale waiver', 'no longer reported unhit', review.review, report, snapshot)

    assertions = review.assertion_results(report / 'dma')
    witnesses = ['owned_core_receipt']
    if baseline['snapshot'] in review.REALIGNED_PROFILES:
        witnesses.append('write_transfer_width')
    for name in witnesses:
        witness = review.WRAPPER + '.' + name
        attempts, _, failures, incomplete = assertions[witness]
        vacuous = {**assertions, witness: (attempts, 0, failures, incomplete)}
        must_reject('missing assertion witness ' + name, 'Assertion stall review changed',
                    review.assertion_coverage, vacuous, channels, config.get('register_ports'), baseline['snapshot'])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report', type=Path)
    parser.add_argument('snapshot', type=Path)
    parser.add_argument('--proofs', type=Path, help='Also test substitutions in a qualified proof receipt')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        run(args.report.resolve(), args.snapshot.resolve(), Path(directory), args.proofs)
