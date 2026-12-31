"""Apply the reviewed DMA instance/bin dispositions to a completed raw URG report."""
import argparse
import csv
from dataclasses import dataclass
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import sys

from coverage_points import DUT, WRAPPER, instances, inventory
from coverage_inputs import build_digests, merged_runs, verify_testbench
import report_sources

from qualification import campaign, check_matrix, identity, proofs


REVIEWS = Path(__file__).resolve().parents[1]
# Compiler-only updates retained identical SV. Native source tops have new SV coordinates.
NATIVE_TOP = {
    2: '2ba771205065e93078057922aba010638e871bc2cbca761889c7663ccc3317c0',
    8: 'f62ce66aa2461a6b046eb2fc165c621afc948340a2f360bab4ed6b4419bd6423',
}
# Register owners with gated Admin writes have different decode and toggle points.
ADMIN_WORK = {
    2: {'56acacad529b12027bc483786872e62229549a519708e0e690c71e2b2a6c3f09',
        'aafa212a75f9df06a590d982c79c9769270ac7f1dac02f9da2ce79557f787e23'},
    8: {'97071f928cea651303efea81908a07edf2c6931a240a6082ea642d474a17aacd',
        '1e23accfcc8a172077f43db60b141cc5b30dd65057489c0d5f9576734096b7e6'},
}
ATOMIC_DISABLED = {
    'bf3a5a7e2d2c76475d8b439b85d2efccbfd65796295a432fe7dff18af98c74f3': 'direct-basic-2',
    'b5e174d20f18e220b7f95707887e07cc6e15d787bc52e54de03a13f5f1dbf52a': 'split-wide-3',
}
# Managed memory drain is tied off on the two standalone integration tops.
# Keep these source coordinates separate from the earlier control block.
DRAIN_PROFILES = {
    'b773056e1c2875c601ad1f4fb0aa8653d64ba40d3085d8e22dc1ba224991313c': 'direct-basic-2',
    '8ab2003083301d8b470201b992c9d703f246223c5d7e1cd0912d049822593ba0': 'split-2',
    'fc5d2e46497f6af04a40a069a7f3bffadb7fa969fc50a10fd6d6da96f463c738': 'split-8',
    '1588a54916bf88536694532b19fc7222e0a6763a96b78ad2069244aed8c9ccc9': 'direct-8',
    '02f7c8b3fc7f0ca7c6cc27b0218e4f2d668f8b594fe2af8b97ee52ae87d16c13': 'split-wide-3',
    '417d5750175ed018b88b4537f3d686034a47c9f15541f9b6eee59a1d5eff2228': 'split-8',
    'a594d48319d969042b52db5b273c23749e60647395437c5152c2c4cf54c461a9': 'direct-2',
}
# Select review rows by the exact elaboration. The two eight-channel managed
# builds share channel logic but have different SIZE and Compare encodings.
# Core instance rename and packed byte rows. Only exact elaborations use
# these coordinates. A matching profile alone never excuses an unhit point.
CHANNEL_LIMIT_PROFILES = {
    **DRAIN_PROFILES,
    # WORK_SYNC adds a read-only leaf after the reviewed channel conditions.
    '14de0d1582d819c07736a7bf1c481ed668dde0ea88714ec7eddb51e90f25fc5c': 'direct-basic-2',
    '54be9fb6bbb3335773e92844ce935c36020aa607ef78e616c1f1594f76b8dbec': 'split-2',
    'd099f832a2445d7baaa880d96a974928793f0b4c818e2bca51d21afb752a0f10': 'split-8',
    '8f7f8a78a8a5fc4818d2ddece70f47e27af5a875757f64df584211e626eb28c6': 'direct-8',
    'e2816690eb4aba66d38586228d61ed8a4a330aa3e525cfdf1569b0f2ae36ff33': 'split-wide-3',
    '84f9bd1fb0ef8e188ec55dfcb6050e17497463b75dadbe8391d0c951dea6be23': 'split-8',
    '5a9b7ccec459ed9d6b4644ff905913ddb510413d3aa7c18a3e033e76a90c373f': 'direct-2',
    # Application tops under integration/dma. The direct top now precedes
    # managed.sv. RTL contents and reviewed source coordinates are unchanged.
    '9504f48330383afd141849b306e227bcc1d3d919f1955eae091656f6a8931532': 'direct-basic-2',
    'be2086e7ad2fdcb6ce8c2cbb68e3b901ab2c93b0f279d414d0a695f3d981b66e': 'direct-2',
    'f63043b1d76ef9fd1c32d58b3c57bf7b9f4efc989152d8e94236c35075c92052': 'direct-8',
    # Released dependencies. Veryl orders independent files by source path.
    'ea94ad315e0263be659e81a10769e92687c131524843f1eacefdbcd0f46c6116': 'direct-basic-2',
    '077d8c9ebc428e55306c94d77d9fcc1cd3091f10618fe345307e7662f7ac31b8': 'direct-2',
    '27b45e2afdac188aaf87f6f33bc4abacc09221609c79c23ae1b6f7598aada9a2': 'split-2',
    '652e200e3454f7c62ba147d93490ab7ffe1ac9e70dd690e07efc1ebe64a8d1f6': 'split-wide-3',
    '171686358488f0ef4f33545298d67d215d7d665c5df521614f274572d856b07e': 'direct-8',
    '9feb9006bc44bcc613f24957cdf8f349f49fdb84d2d3490553c9157193fc3eee': 'split-8',
    'd9f19df73f11c170deaf2e967d7b3524ac144e76defee1af6fb9e55ba6e98ab2': 'split-8',
    # The same modules from the original local package overrides.
    '2f626e976408a5282c5c8e54981787a500f3b5c54992e909e42cf822ad5a373b': 'direct-basic-2',
    'b98e3a8eed1402ff6d38f4cc5baa9366803a695c8bd3a14425edb94f15fd7241': 'direct-2',
    '2a217de76005cfef8bd87acdca39f596bcea0488715233a77ae4af136715d037': 'split-2',
    'b118f7adc3a725cb373307508a8aa959f824c75d6cf74360dccfa59a9b2e80ca': 'split-wide-3',
    '89ade5dfc63ef4f95e63415474b3ddbb27c5b0ebf4e1d16b8f4344b9f81ccf9a': 'direct-8',
    '3662f5de805b8293d9a5cd712b2abd8f3a76d1c112dfc0a62a255c27abd2681e': 'split-8',
    '44cbb86f2e110dd0d9ee5a8349e214619d1d0b5b07671ee9c485916faecc0b98': 'split-8',
}
SLOT_PROFILES = {
    **CHANNEL_LIMIT_PROFILES,
    '2cae4603adc6c0a957143716f924a79a5f4f4a3fe312be33cd10dc509bc57966': 'direct-basic-2',
    '9b5367e0845c26fbdc984176711e5a5a70258e2ccd18444b6328141a28e56a84': 'direct-2',
    '59ae4facf3c854983442580333f1c37ffe0248e2e008c1bce12e89fe13ed98b9': 'split-2',
    '5dceb100b57fe3a3384950c398bc977709998952a829b4d6831bbefdae1c21b8': 'split-wide-3',
    '25f7f4166123af6c2c2e08ee23e31fda6c95c5c9116f709e80f1067fea9952ec': 'direct-8',
    '0b4806b2122c3949371a50a472f4f152abb73b148a17262adbf6f3a6047f3be8': 'split-8',
    '929d3c07d370728d9a82f37ce7055b4db00ba1bb1d7377fa834dcf55ff9412cf': 'split-8',
}
REALIGNED_PROFILES = {
    **SLOT_PROFILES,
    '1e4b5a86342b875b82fe11f56bfac7ea2f6ec05c848989cdcc9754fe03d7589c': 'direct-basic-2',
    'f158a6c4303b56b8c77e54122abccbb3904651fb809f2ba4bd7d2abd2a507745': 'direct-2',
    '5fd10eb2ee2ba1045a653c4165d496af1021aabffdb67a141f3536c1eb6629e6': 'split-8',
    '04d14c2fa9360fd48a5807880031f2189b33a6c3846fa30eae7533c4f71e62aa': 'split-2',
    'b7db87f826dddb5d2bfdc325d5c9c5be5f1024abc517cb818f71f461ec8baf91': 'split-wide-3',
    '316cf426907b70db4d40f0d66941a9bdc06937c5cea64f3a20e93bc3ed5e2f5a': 'direct-8',
    '8d665996600d48a4188f4429f1115c16483a33f83f53b4b70db32902af6a1b75': 'split-8',
}
DIRECTIONAL_PROFILES = {
    **REALIGNED_PROFILES,
    'a86e18021cc9a58c99e2ec7856f018aff7438afbfc8dfb923824324fd93eb63b': 'direct-basic-2',
    'da212ce8786e3191af07daf04c27dae20bfb1ede3297d2530094d8319618dc85': 'direct-2',
    'c5a91b9126a7dbc4cb5df5039c1b62cb456b1602aee61a8f1a28f664d9477c0f': 'direct-8',
    'e96350ecbda7f3f884071c60c3ac06f1e3b81a25c2eb227871c8165fe4634d0c': 'split-2',
    '17578579124f28633c0e38b2b43f55b2f45182d16f96c4d1d52518e10cd51489': 'split-8',
    'a2b9c164ac96498d820bf5d50b46b12b68254ca29fa9ef87157e4f8816f0154f': 'split-wide-3',
    '6afcb818b08fb5b52f2a2edf21fd569eeba07458834104766f8b7c6ae70d163f': 'split-8',
}
AXI_BEAT_PROFILES = {
    **DIRECTIONAL_PROFILES,
    '6b49f8132eb651b75fdeb49a33cddf1de78110fa797f364a63a7f38fb736127a': 'direct-2',
    'fbbeb26451ecc27ce6d48f45a4d4becef4c4b35cd30c1992c4a7b23b515077af': 'split-2',
    '9e2296e2a768c9335fb6efd5b526cac5aaaa62c7306d0036d801d19725b03a95': 'direct-8',
    'b3cc7dbfffff196d0755baff20ccbc9be96305d40b9fe6bb423052efed282e58': 'split-8',
    '7dd0fba0d6c925ba9f361dd0109a9d9caf1ec5f064a3c24807eca03d34e95f4e': 'direct-basic-2',
    'd32b6a358cfd7e73075d68e8758238d783ad730c277dcc690f6abf319bfb5c42': 'split-wide-3',
    'bfc2b9d39ad6f7f7f09fc6496135693e85caad0257b50583727448211325ec75': 'split-8',
}
HARDWARE = {
    2: {
        NATIVE_TOP[2],
        '629ed45d876ee62290554aba295aad35b3ab78326dc0c45ab1043993c94c86aa',
        '8b9d876abf2fd7069cee3d16e3e4e0ece1a8782d9056ad0e4da3da2283225ff2',
        '6e6fe48dbe89c3ac66709b58f08aaf9e13568ae4f05483bfe9218cdc5ce518fb',
        'f96ea122fb931a707db7b00e324f9bd89369a7d441cdef07d1e2f08ee4bc0bcf',
    },
    8: {
        NATIVE_TOP[8],
        'e8c5721ca76b7664b1cda58681dd7398195d5db4e6bd57ea5ec17f1ccdbdaece',
        '8aba6e1181da786f504eadb0088adffe0bf9f334b3c28693f46d5e472702df88',
        '964d894f23fbeeb4ab489ac8b02e620b1135e08aeb8e7caa7083f326a552cb01',
        'b2de56276f3655506ceb09109a927ecd0e44d482216526494bc414caf18b270d',
    },
}


def bound_inputs(report, snapshot, *, verify_logs=False):
    build, database, pairs = merged_runs(report, verify_logs=verify_logs)
    subprocess.run(['sha256sum', '--check', '--status', 'snapshot.sha256'], cwd=snapshot, check=True)
    channels = json.loads((snapshot / 'configuration.json').read_text())['channels']
    if (snapshot / 'simulation-only.json').exists():
        raise ValueError('Simulation-only snapshot cannot qualify production coverage')
    hardware = identity(snapshot)
    if (hardware not in HARDWARE.get(channels, ()) and hardware not in ADMIN_WORK.get(channels, ())
            and hardware not in ATOMIC_DISABLED and hardware not in AXI_BEAT_PROFILES):
        raise ValueError('RTL snapshot requires a new coverage review')
    records = build_digests(build)
    binding = build / 'hardware.txt'
    if ('hardware.txt' not in records or sha256(binding.read_bytes()).hexdigest() != records['hardware.txt']
            or binding.read_text().strip() != hardware):
        raise ValueError('Coverage executable and reviewed snapshot do not match')
    verify_testbench(build, records)
    return channels, hardware, database, build, pairs


@dataclass(frozen=True)
class Bin:
    metric: str
    owner: str
    site: str
    outcome: str
    detail: str

    @classmethod
    def from_point(cls, point):
        detail = point['detail'] if point['metric'] in ('port', 'condition') else ''
        return cls(point['metric'], point['owner'], point['site'], point['outcome'], detail)


# (RTL ingress, verification binding, physical AXI interface) on qualified builds.
REGISTER_PORTS = {
    1: [('config_port', 'direct_pins', 'cfg')],
    2: [('work_port', 'work_pins', 'cfg'), ('admin_port', 'admin_pins', 'admin_cfg')],
}


def relocated_owners(owner, metric, count):
    """Exact paths of unchanged blocks in the split-owner integration."""
    core = 'integration.dma.'
    if owner == 'cfg':
        return tuple(axi for _, _, axi in REGISTER_PORTS[count])
    if owner == 'memory' or (owner == core[:-1] and metric == 'port'):
        return (owner,)
    if owner.startswith(tuple(core + block for block in ('datapath', 'endpoint', 'transport'))):
        return (core + 'hardware.' + owner[len(core):],)
    for old, new in [('frontend', 'frontend'), ('control.csr.crossing', 'crossing')]:
        if owner == core + old or owner.startswith(core + old + '.'):
            suffix = owner[len(core + old):]
            return tuple(f'{core}{port}.{new}{suffix}' for port, _, _ in REGISTER_PORTS[count])
    # The register owners and their source coordinates changed. Their bins
    # have separate, explicit dispositions in register-port-points.tsv.
    return ()


def dispositions(channels, rows, *, register_ports=None, memory_bits=64, digest=None):
    reasons = json.loads((REVIEWS / 'reasons.json').read_text())
    root = Path(__file__).resolve().parents[4]
    anchors = {}
    for name, review in reasons.items():
        if not review.get('reason', '').strip() or not review.get('evidence', '').strip():
            raise ValueError(f'Missing rationale or evidence for {name}')
        for reference in review['evidence'].split('; '):
            filename, _, anchor = reference.partition('#')
            source = (root / filename).resolve()
            if not source.is_relative_to(root) or not source.is_file():
                raise ValueError(f'Missing repository evidence for {name}: {reference}')
            if anchor:
                if source not in anchors:
                    headings = re.findall(r'^#{1,6} (.+)$', source.read_text(), re.M)
                    anchors[source] = {re.sub(r'[^\w -]', '', title.lower()).replace(' ', '-') for title in headings}
                if anchor not in anchors[source]:
                    raise ValueError(f'Missing waiver evidence section for {name}: {reference}')
    rules = {}
    topology = {None: 'legacy', 1: 'direct', 2: 'split'}[register_ports]
    native_top = digest == NATIVE_TOP.get(channels) and digest is not None
    beat_profile = digest in AXI_BEAT_PROFILES
    profile = AXI_BEAT_PROFILES.get(digest, ATOMIC_DISABLED.get(digest, f'{topology}-{channels}'))
    disabled = profile in ATOMIC_DISABLED.values()
    reader = 'beat-reader' if beat_profile else 'legacy-reader'
    # Each column starts with its original coordinate and records subsequent
    # relocations. An unchanged point retains its last recorded coordinate.
    revision = 2 if beat_profile else int(native_top or register_ports is not None)
    if digest in DIRECTIONAL_PROFILES:
        revision = 4 if digest in REALIGNED_PROFILES else 3
    if digest in SLOT_PROFILES:
        revision = 6 if digest in CHANNEL_LIMIT_PROFILES else 5

    if digest in DRAIN_PROFILES:
        revision = 7

    def coordinate(value):
        locations = value.split(' => ')
        return locations[min(revision, len(locations) - 1)]

    selectors = {profile, reader}
    if digest in DRAIN_PROFILES:
        selectors.add('standalone-drain')
        if register_ports == 2:
            selectors.add('standalone-split-drain')
    if digest in DIRECTIONAL_PROFILES:
        selectors.add('directional-queues')
    elif profile == 'split-wide-3':
        selectors.add('shared-queue-wide-3')
    if beat_profile and memory_bits > 64:
        selectors.add('forward-reader')
    if digest in REALIGNED_PROFILES and memory_bits == 64:
        selectors.add('strobed-write-64')
    if not disabled:
        selectors.update((str(channels), reader + '-atomic'))
        selectors.add(f'memory{memory_bits}-{channels}')
    tables = [('points.tsv', selectors)]
    if register_ports is not None:
        admin_work = beat_profile or disabled or digest in ADMIN_WORK.get(channels, ())
        tables.append(('admin-work-points.tsv' if admin_work else 'register-port-points.tsv', selectors))
    if disabled:
        tables.append(('atomic-disabled-points.tsv', selectors))
    if digest in SLOT_PROFILES:
        tables.append(('slot-points.tsv', {'typed-slots'}))
    for filename, profiles in tables:
        with (REVIEWS / filename).open() as stream:
            table = csv.DictReader(stream, delimiter='\t')
            if table.fieldnames != 'profiles reason metric owner site outcome detail'.split():
                raise ValueError('Unexpected coverage review columns')
            for entry in table:
                if profiles.isdisjoint(coordinate(entry['profiles']).split(',')):
                    continue
                reason, metric, owner = entry['reason'], entry['metric'], entry['owner']
                if reason not in reasons:
                    raise ValueError(f'Unknown coverage rationale {reason}')
                if register_ports is not None and filename == 'points.tsv':
                    owners = relocated_owners(owner, metric, register_ports)
                elif '{ingress}' in owner:
                    owners = [owner.replace('{ingress}', port) for port, _, _ in REGISTER_PORTS[register_ports]]
                else:
                    owners = [owner]
                site = coordinate(entry['site'])
                # A retired caller expression has no review on this revision.
                # If a point reappears, it stays open pending a fresh review.
                if site == 'retired':
                    continue
                detail = coordinate(entry['detail'])
                directions = ('0->1', '1->0') if metric == 'port' and entry['outcome'] == 'both' else (coordinate(entry['outcome']),)
                for owner in owners:
                    if digest in REALIGNED_PROFILES:
                        owner = owner.replace('integration.dma.hardware', 'integration.dma.core')
                    count = channels if '{channel}' in owner + detail else rows if '{row}' in site else 1
                    for index in range(count):
                        path = WRAPPER + '.' + owner.replace('{channel}', str(index))
                        for direction in directions:
                            key = Bin(metric, path, site.replace('{row}', str(index)), direction,
                                      '' if detail == '-' else detail.replace('{channel}', str(index)))
                            if key in rules:
                                raise ValueError(f'Duplicate review of {key}')
                            rules[key] = reason
    return rules, reasons


def assertion_results(directory):
    result = {}
    text = (directory / 'assertions/modinfo.txt').read_text()
    for owner, _, _, page in instances(text, lambda n: n == WRAPPER or n.startswith(WRAPPER + '.')):
        table = re.search(r'^Name\s+Attempts Real Successes Failures Incomplete\s*\n(.*?)(?:\n\s*\n|\Z)', page, re.M | re.S)
        if table:
            for row in table[1].splitlines():
                name, attempts, hits, failures, incomplete = row.split()
                path = owner + '.' + name
                if path in result:
                    raise ValueError(f'Duplicate assertion {path}')
                result[path] = tuple(map(int, (attempts, hits, failures, incomplete)))
    if not result or any(failures for _, _, failures, _ in result.values()):
        raise ValueError('Missing assertion results or failed assertions')
    return result


def assertion_coverage(assertions, channels, register_ports=None, digest=None):
    # Each implication below observes the same handshake as its hold checker.
    # A real success witnesses VALID with READY; a failure would expose a stall.
    if register_ports is None:  # Snapshots before the register ports were separated.
        ports = [('', 'control.csr')]
        transport = DUT + '.transport'
    else:
        ports = [(pins + '.', ingress) for ingress, pins, _ in REGISTER_PORTS[register_ports]]
        transport = DUT + ('.core.transport' if digest in REALIGNED_PROFILES else '.hardware.transport')
    witnesses = {transport + '.response_crossing.custody.unnamed$$_8': 'owned_core_receipt'}
    for pins, ingress in ports:
        custody = f'{DUT}.{ingress}.crossing.'
        witnesses.update({
            WRAPPER + '.' + pins + 'register_request': pins + 'nominal_register_credit',
            WRAPPER + '.' + pins + 'register_response': pins + 'reserved_register_response',
            custody + 'request_custody.unnamed$$_7': pins + 'available_register_bank',
            custody + 'response_custody.unnamed$$_7': pins + 'reserved_register_response',
        })
    expected = 33 + 12 * channels + 15 * (len(ports) - 1)
    if digest in DIRECTIONAL_PROFILES:
        # A second execution lane adds a hold check and four FIFO custody checks.
        expected += 5
    if digest in REALIGNED_PROFILES:
        expected += 1  # Write transfer width is checked on each valid AW.
        if WRAPPER + '.write_transfer_width' not in assertions:
            raise ValueError('Missing write transfer width assertion')
    if len(assertions) != expected or any(attempts == 0 for attempts, _, _, _ in assertions.values()):
        raise ValueError('Missing assertion instances or clock samples')
    unhit = {path for path, (_, hits, _, _) in assertions.items() if hits == 0}
    if unhit != witnesses.keys():
        raise ValueError(f'Assertion stall review changed: {sorted(unhit ^ witnesses.keys())}')
    for witness in witnesses.values():
        if assertions[WRAPPER + '.' + witness][1] <= 0:
            raise ValueError(f'No nonvacuous check of {witness}')
    return {'measured': expected, 'nonvacuous': expected - len(unhit), 'stall_witnesses': witnesses}


def functional_coverage(directory, channels, build):
    text = (directory / 'functional.txt').read_text()
    groups = {}
    scopes = {}
    for match in re.finditer(r'^Summary for Group( Instance)? +([^\n]+)\s+^CATEGORY[^\n]*\n'
                             r'((?:(?:Variables|Crosses)[^\n]+\n)+)', text, re.M):
        name = match[2].strip()
        if not match[1]:
            group = name
            bucket = groups
            scopes[group] = {}
        else:
            bucket = scopes[group]
        if name in bucket:
            raise ValueError(f'Duplicate covergroup summary: {name}')
        total = hit = 0
        for line in match[3].splitlines():
            measured, missing, covered = map(int, line.split()[1:4])
            if measured <= 0 or covered + missing != measured:
                raise ValueError(f'Invalid functional bin counts: {name}')
            total += measured
            hit += covered
        bucket[name] = {'hit': hit, 'measured': total}
    # Historical builds owned all groups in pdma_vip_pkg. Bind the expected
    # owners to the checked build manifest, never to the groups we happened to see.
    manifest = (build / 'testbench.sha256').read_text().splitlines()
    split = any(line.endswith('  ../dma_vip/package.sv') for line in manifest)
    pkg = 'pdma_env_pkg::pdma_' if split else 'pdma_vip_pkg::pdma_'
    expected = {
        'pdma_vip_top.control::maintenance_results': set(),
        pkg + 'execution_coverage::commands': {f'channel_{i}.command' for i in range(channels)},
        pkg + 'execution_coverage::segments': {f'channel_{i}.segments' for i in range(channels)},
        'pdma_vip_pkg::pdma_task_checker::irq_service': {
            f'uvm_test_top.env.device.channel_{i}' for i in range(channels)
        },
    }
    for scenario in ('completed_copies', 'error_events', 'scenarios'):
        expected[pkg + 'scenario_coverage::' + scenario] = {'pdma_vip_top.me.obj.' + scenario}
    if groups.keys() != expected.keys() or any(scopes[g].keys() != names for g, names in expected.items()):
        raise ValueError('Missing or unexpected PDMA covergroup or channel instance')
    # Compare each detailed group with the independent top table. An omitted
    # Crosses row must not turn partial input into an apparently complete run.
    header, _, _ = text.partition('\n\n')
    summary = {}
    for line in header.splitlines()[1:]:
        hit, total, *columns = line.split()
        summary[columns[-1]] = {'hit': int(hit), 'measured': int(total)}
    if groups != summary or any(s['measured'] != groups[g]['measured'] for g in scopes for s in scopes[g].values()):
        raise ValueError('Functional coverage bin totals disagree between tables')
    return {g: {**counts, 'instances': scopes[g]} for g, counts in groups.items()}


def review(report, snapshot, *, qualification=None):
    channels, digest, fingerprint, build, runs = bound_inputs(report, snapshot, verify_logs=qualification is not None)
    report_sources.verify(report / 'dma', fingerprint, [*report_sources.DMA_PAGES, report_sources.ASSERTIONS, report_sources.FSM])
    tests = {name for name, _ in runs}
    data = inventory(report / 'dma', snapshot)
    configuration = json.loads((snapshot / 'configuration.json').read_text())
    rows = configuration['rows']
    rules, reasons = dispositions(channels, rows, register_ports=configuration.get('register_ports'),
                                  memory_bits=configuration.get('memory_bits', 64), digest=digest)
    assertions = assertion_results(report / 'dma')
    counts = data['counts']
    seen = set()
    for point in data['unhit']:
        key = Bin.from_point(point)
        if key not in rules:
            continue
        reason = rules[key]
        proof = reasons[reason]
        for name in proof.get('witnesses', []):
            index = re.search(r'\[(\d+)\]', point['owner'])
            path = WRAPPER + '.' + name.replace('{channel}', index[1] if index else '')
            for port, pins, axi in REGISTER_PORTS.get(configuration.get('register_ports'), []):
                if f'.{port}.' in key.owner or key.owner == WRAPPER + '.' + axi:
                    path = WRAPPER + '.' + pins + '.' + name
                    break
            if path not in assertions or assertions[path][1] == 0:
                raise ValueError(f'Missing assertion witness {path}')
        if key in seen:
            raise ValueError(f'Ambiguous raw bin {key}')
        point['waiver'] = reason
        seen.add(key)
        count = counts[point['metric']]
        count['waived'] = count.get('waived', 0) + 1
    if seen != rules.keys():
        raise ValueError(f'Reviewed bin no longer reported unhit: {next(iter(rules.keys() - seen))}')
    for count in counts.values():
        count['open'] = count['measured'] - count['hit'] - count.get('waived', 0)
    required = set((Path(__file__).resolve().parents[2] / 'plans/dut.list').read_text().splitlines())
    if digest not in DIRECTIONAL_PROFILES:
        required.discard('pdma_zero_delay_stream_test')
    if 'register_ports' not in configuration:
        required.discard('pdma_register_roles_test')
    data.update(snapshot=digest, merged_database=fingerprint, reasons=reasons, missing_tests=sorted(required - tests),
                assertions=assertion_coverage(assertions, channels, configuration.get('register_ports'), digest),
                functional=functional_coverage(report / 'dma', channels, build))
    if qualification is not None:
        plan, controls, proof_directory = qualification
        if digest in DIRECTIONAL_PROFILES:
            check_matrix(configuration, runs)
        data['campaign'] = campaign(plan, controls, build, runs)
        active_reasons = {name: reasons[name] for name in set(rules.values())}
        data['waiver_proofs'] = proofs(proof_directory, snapshot, active_reasons, channels)
    return data


def closed(result):
    counts = result['counts']
    functional = [scope for group in result['functional'].values() for scope in (group, *group['instances'].values())]
    return (not result['missing_tests']
            and all(values['open'] == 0 for metric, values in counts.items() if metric != 'internal_toggle')
            and all(scope['hit'] == scope['measured'] for scope in functional))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report', type=Path)
    parser.add_argument('snapshot', type=Path)
    parser.add_argument('--require-closure', action='store_true',
                        help='Fail for any open line, branch, condition, FSM or external toggle')
    parser.add_argument('--plan', type=Path, help='Predeclared TEST SEED rows (default: report plan.txt)')
    parser.add_argument('--controls', type=Path, help='Regression directory containing the checker rejection runs')
    parser.add_argument('--proofs', type=Path, help='Directory containing each waiver program/result.json')
    args = parser.parse_args()
    qualification = None
    if args.require_closure:
        controls = args.controls or Path((args.report / 'regression-root.txt').read_text().strip())
        qualification = (args.plan or args.report / 'plan.txt', controls, args.proofs or args.report / 'proofs')
    result = review(args.report.resolve(), args.snapshot.resolve(), qualification=qualification)
    json.dump(result, sys.stdout, indent=2)
    print()
    if args.require_closure and not closed(result):
        sys.exit(1)
