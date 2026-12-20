"""Select the rw_axi subset in Bender dependency order, not the aggregate IP."""
from pathlib import Path
import subprocess

needed = set('''axi_pkg cc_pkg assert_rpt_pkg cc_fifo cc_fall_through_register
cc_passthrough_stream_fifo cc_spill_register cc_spill_register_flushable
cc_stream_fifo cc_stream_fifo_optimal_wrap cc_stream_fork cc_delta_counter
idma_pkg idma_float_pkg idma_axi_read idma_axi_write idma_channel_coupler
idma_dataflow_element idma_error_handler idma_legalizer_page_splitter'''.split())
files = []
for line in subprocess.check_output(['bender', '--local', 'script', 'flist-plus', '-t', 'rtl'], text=True).splitlines():
    path = Path(line)
    if line.startswith('+') and not line.endswith('/test'):
        files.append(line)
    elif path.stem in needed:
        files.append(line)
        needed.remove(path.stem)
    elif path.name == 'idma_generated.sv':
        for module in ['transport_layer', 'legalizer', 'backend']:
            source = path.with_name(f'idma_{module}_rw_axi.sv')
            if not source.is_file():
                raise FileNotFoundError(source)
            files.append(str(source))
if needed or not any(x.endswith('/idma_backend_rw_axi.sv') for x in files):
    raise RuntimeError(f'incomplete iDMA source list: {needed}')
Path('build/idma.f').write_text('\n'.join(files)+'\n')
