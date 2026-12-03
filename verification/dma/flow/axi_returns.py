"""Correlate atomic return obligations at the external AXI memory handshakes."""
from collections import Counter, defaultdict, deque
from dataclasses import dataclass, field


ATOP = {0x10: 'add', 0x11: 'clear', 0x12: 'xor', 0x13: 'set', 0x30: 'swap', 0x31: 'compare'}
WORD = 'pdma_atomic_word_test'
ERROR = 'pdma_atomic_return_error_test'
SPLIT = 'pdma_atomic_split_status_test'
TRACE_TESTS = (WORD, ERROR, SPLIT)


@dataclass
class Atomic:
    id: int
    op: str
    bits: int
    upper: bool
    rbeats: int
    r: list[int] = field(default_factory=list)
    b: int | None = None

    @classmethod
    def from_aw(cls, id_, atop, length, size, burst, low, config):
        if atop not in ATOP:
            raise ValueError(f'Unexpected AWATOP {atop}')
        op = ATOP[atop]
        if size > 7 or length > 255 or low > 15:
            raise ValueError('Invalid AW field width')
        beat = 1 << size
        payload = (length + 1) * beat
        word = payload // 2 if op == 'compare' else payload
        upper = op == 'compare' and bool(low & word)
        if (word not in (4, 8) or not config[f'atomic{word * 8}'] or id_ % 2 != 1 or id_ // 2 >= config['channels']
                or beat != min(config['memory_bits'] // 8, word * (2 if op == 'compare' else 1))
                or low % word or burst != (2 if upper else 1)):
            raise ValueError(f'Invalid {op} AW shape: ID={id_} len={length} size={size} burst={burst} low={low}')
        rbeats = (word + beat - 1) // beat if atop & 0x20 else 0
        return cls(id_, op, word * 8, upper, rbeats)


def atomic_samples(log, config):
    """Preserve same-ID issue order on each return channel, including ordinary traffic."""
    reads, writes = defaultdict(deque), defaultdict(deque)
    epoch = []
    counts = Counter()
    ended = False
    lengths = {b'AR': 1, b'AW': 6, b'R': 3, b'B': 2, b'RESET': 0, b'END': 0}
    for line in log.splitlines():
        if not line.startswith(b'PDMA_AXI_PIN '):
            continue
        kind, *fields = line[len(b'PDMA_AXI_PIN '):].split()
        if ended:
            raise ValueError('AXI trace continued after END')
        if kind not in lengths or len(fields) != lengths[kind] or not all(v.isdigit() for v in fields):
            raise ValueError(f'Invalid AXI trace record: {line!r}')
        if kind in (b'RESET', b'END'):
            for tx in epoch:
                if tx.b is not None and len(tx.r) == tx.rbeats:
                    counts[tx.id, tx.op, tx.bits, tx.upper, tuple(tx.r), tx.b] += 1
                elif kind == b'END':
                    raise ValueError(f'Incomplete atomic return for ID {tx.id}')
            reads.clear()
            writes.clear()
            epoch.clear()
            ended = kind == b'END'
            continue
        id_, *info = map(int, fields)
        if kind == b'AR':
            reads[id_].append(None)
        elif kind == b'AW':
            tx = None
            if info[0]:
                tx = Atomic.from_aw(id_, *info, config)
                epoch.append(tx)
                if tx.rbeats:
                    reads[id_].append(tx)
            writes[id_].append(tx)
        elif kind == b'R':
            resp, last = info
            if not reads[id_] or resp > 3 or last > 1:
                raise ValueError(f'Invalid or unowned R for ID {id_}')
            tx = reads[id_][0]
            if tx is not None:
                tx.r.append(resp)
                if bool(last) != (len(tx.r) == tx.rbeats):
                    raise ValueError(f'Incorrect atomic RLAST for ID {id_}')
            if last:
                reads[id_].popleft()
        else:
            if not writes[id_] or info[0] > 3:
                raise ValueError(f'Invalid or unowned B for ID {id_}')
            tx = writes[id_].popleft()
            if tx is not None:
                tx.b = info[0]
    if not ended:
        raise ValueError('Missing AXI trace END')
    return [dict(id=i, op=op, bits=bits, upper=upper, r=list(r), b=b, count=n)
            for (i, op, bits, upper, r, b), n in sorted(counts.items())]


def atomic_goals(samples, config):
    def read_status(beats, expected):
        if expected is None:
            return not beats
        # A successful read needs OKAY on every beat. A failed read can have
        # returned earlier good data before the beat carrying SLVERR.
        return expected in beats and all(code in (0, expected) for code in beats)

    def hit(test, op, bits, upper, rresp, bresp):
        return any(row['test'] == test and row['op'] == op and row['bits'] == bits
                   and row['upper'] == upper and row['b'] == bresp and read_status(row['r'], rresp)
                   for row in samples)

    widths = [w for w in (32, 64) if config[f'atomic{w}']]
    checks = {}
    for bits in widths:
        for op in ATOP.values():
            for upper in ((False, True) if op == 'compare' else (False,)):
                name = f'{op}_{bits}'
                if op == 'compare':
                    name += '_upper' if upper else '_lower'
                checks[name] = hit(WORD, op, bits, upper, 0 if op in ('swap', 'compare') else None, 0)
    if widths:
        # These two directed scenarios choose the widest enabled Exchange.
        checks['swap_slverr_r_and_b'] = hit(ERROR, 'swap', max(widths), False, 2, 2)
        checks['swap_okay_r_slverr_b'] = hit(SPLIT, 'swap', max(widths), False, 0, 2)
    return checks
