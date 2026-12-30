"""Export the native top's concrete SV interface names for external testbenches."""
import json
from pathlib import Path
import re
import shutil
import sys


def interface_defines(header, ports):
    """Expose only the concrete interface names selected by the native top."""
    defines = []
    for port, modport, macro in ports:
        names = re.findall(rf'\b(\w+)\.{modport}\s+{port}\b', header)
        if len(names) != 1:
            raise ValueError(f'missing unique native interface type for {port}')
        defines.append(f'`define PDMA_{macro}_INTERFACE {names[0]}\n')
    return defines


def binding(snapshot):
    tops = list(snapshot.glob('*_configured.sv'))
    if len(tops) != 1:
        raise ValueError('expected one emitted configured top')
    module = re.search(r'^module pdma_rtl_DmaConfigured\s*\((.*?)\);', tops[0].read_text(), re.M | re.S)
    if not module:
        raise ValueError('missing public DMA top declaration')
    header = module[1]
    configuration = json.loads((snapshot / 'configuration.json').read_text())
    axi5 = configuration['memory_axi_version'] == 5
    split = configuration['register_ports'] == 2
    if bool(re.search(r'\bawatop\b', header)) != axi5:
        raise ValueError('AXI top port list disagrees with the snapshot configuration')
    # Define types at the use site. SV requires concrete interface names here.
    ports = [('work_cfg' if split else 'cfg', 'slave', 'CFG'), ('memory', 'master', 'MEMORY')]
    if split:
        ports.append(('admin_cfg', 'slave', 'ADMIN_CFG'))
    defines = interface_defines(header, ports)
    if axi5:
        defines.append('`define PDMA_HAS_AWATOP\n')
    template = Path(__file__).resolve().parents[2] / 'verification/dma/tb/bindings/configured.svh'
    with (snapshot / 'dut_binding.svh').open('w') as output:
        output.writelines(defines)
        with template.open() as wiring:
            shutil.copyfileobj(wiring, output)
        for define in defines:
            output.write(f'`undef {define.split()[1]}\n')


def subsystem_binding(snapshot):
    top, = snapshot.glob('*_managed_reference.sv')
    header, = re.findall(r'^module pdma_subsystem_ManagedReference\s*(?:#\s*\([^)]*\)\s*)?\((.*?)\);',
                         top.read_text(), re.S | re.M)
    registers = {interface_defines(header, [(port, 'slave', 'REGISTER')])[0]
                 for port in ('firmware', 'pf', 'admin', 'work_cfg')}
    register, = registers
    memory, = interface_defines(header, [('memory', 'master', 'MEMORY')])
    return register + memory


if __name__ == '__main__':
    if sys.argv[1:2] == ['--subsystem']:
        print(subsystem_binding(Path(sys.argv[2])), end='')
    else:
        binding(Path(sys.argv[1]))
