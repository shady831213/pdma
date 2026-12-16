"""Check campaign completion and machine-checked waiver evidence at qualification."""
import json
from pathlib import Path
import re
import shlex
import sys

from coverage_inputs import matches_simulation, native_invocations, run_artifacts

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from proof import content_digest, identity, inputs

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'flow'))
import regression_plan


def check_matrix(config, runs):
    """A matching run ledger alone cannot detect omissions in the submitted plan."""
    required = set(regression_plan.qualification(config))
    missing = required.difference(runs)
    if missing:
        raise ValueError(f'Missing qualification pairs: {sorted(missing)[:3]}')
    for test, seed in required:
        directory = runs[test, seed]
        args = shlex.split((directory / 'invocation.txt').read_text())
        options = [a for a in args if a.startswith(('+clock_mode=', '+PDMA_'))]
        if options != ['+clock_mode=random', *regression_plan.options(test, config)]:
            raise ValueError(f'Changed qualification options for {test} seed {seed}: {options}')


def campaign(plan, controls, build, runs):
    pairs = [tuple(line.split()) for line in plan.read_text().splitlines()]
    if len(pairs) != len(set(pairs)) or set(pairs) != set(runs):
        raise ValueError('Planned test/seed pairs differ from the completed regression')
    mutations = [line.split() for line in (Path(__file__).resolve().parents[2] / 'plans/mutations.tsv').read_text().splitlines()]
    if not mutations or len({name for name, _, _ in mutations}) != len(mutations):
        raise ValueError('Missing or duplicate checker mutation definitions')
    ledger = (controls / 'results.txt').read_text().splitlines()
    if any(not re.fullmatch(r'PASS test=\w+ seed=[1-9]\d*|REJECTED mutation=\w+ diagnostic=\w+', line)
           for line in ledger):
        raise ValueError('Unsuccessful negative-control campaign')
    required = sorted(f'REJECTED mutation={name} diagnostic={diagnostic}' for name, diagnostic, _ in mutations)
    if sorted(line for line in ledger if line.startswith('REJECTED')) != required:
        raise ValueError('Incomplete or duplicate negative-control results')
    settings = controls / 'configuration.txt'
    requires_receipt = settings.is_file() and 'mutation_receipt=rejection.sha256' in settings.read_text().splitlines()
    for name, diagnostic, test in mutations:
        directory = controls.resolve() / ('negative-' + name)
        args = shlex.split((directory / 'invocation.txt').read_text())
        status = (directory / 'status.txt').read_text().strip()
        if (directory / 'rejection.sha256').is_file():
            log = run_artifacts(directory, 'rejection.sha256')['simulation.log'].decode(errors='replace')
        elif requires_receipt:
            raise ValueError(f'Missing negative-control receipt for {name}')
        else:
            # Older runners left the native invocation as the receipt on a UVM fatal.
            if native_invocations(directory / 'coverage.vdb') != {(directory, '1', tuple(args))}:
                raise ValueError(f'Invalid native negative-control evidence for {name}')
            log = (directory / 'simulation.log').read_text(errors='replace')
        if ((directory / 'test.txt').read_text().strip() != test or (directory / 'seed.txt').read_text().strip() != '1'
                or not matches_simulation(args, build, directory / 'coverage.vdb', test, 1)
                or [a for a in args if a.startswith('+checker_mutation=')] != ['+checker_mutation=' + name]
                or not re.fullmatch(r'simulation_exit=\d+', status) or int(status.split('=')[1]) >= 124
                or not re.search(rf'^UVM_FATAL .*\[{diagnostic}\]', log, re.M)
                or re.search(r'^PDMA_VIP_PASS(?:\s|$)', log, re.M)):
            raise ValueError(f'Invalid negative-control evidence for {name}')
    return {'planned_runs': len(pairs), 'rejected_mutations': len(mutations)}


def proofs(directory, snapshot, reasons, channels):
    programs = {Path(ref).stem for reason in reasons.values()
                for ref in reason['evidence'].split('; ') if ref.endswith('.py')}
    expected = json.loads((Path(__file__).resolve().parents[1] / 'proof-verdicts.json').read_text())
    validated = []
    for name in sorted(programs):
        result = json.loads((directory / name / 'result.json').read_text())
        binding = inputs(snapshot, name)
        checks = result.get('checks')
        configuration = json.loads((snapshot / 'configuration.json').read_text())
        if configuration.get('register_ports', 1) == 2 and name in ('register_credit', 'register_frontend'):
            if not isinstance(checks, dict) or set(checks) != {'work', 'admin'}:
                raise ValueError(f'Missing per-port proof for {name}')
            verdicts = list(checks.values())
        else:
            verdicts = [checks]
        if (any(result.get(k) != v for k, v in binding.items())
                or any(content_digest(v) != expected[str(channels)][name] for v in verdicts)):
            raise ValueError(f'Waiver proof input or verdict mismatch: {name}')
        validated.append(name)
    return validated
