"""Recompute the designated session before installing a report fragment locally."""
from pathlib import Path
import sys
import tempfile
import os

here=Path(__file__).resolve().parent
sys.path.insert(0,str(here))
from report import process, c

def install(source, destination):
    source=source.resolve()
    c.require(source.name=='experiments' and (source/'mode').read_text().strip()=='HOST'
              and (source.parent/'mode').read_text().strip()=='host', 'Dedicated host data required')
    process(source)
    raw=(source/'derived/results.tex').read_bytes()
    c.require(raw.startswith(b'\\begin{table}') and raw.count(b'\\begin{table}')==2
              and raw.count(b'\\begin{figure}')==1,'Incomplete fragment')
    target=destination/'results.tex'
    if target.exists() and target.read_bytes()!=raw:
        raise FileExistsError('Archive the existing results.tex before switching sessions.')
    with tempfile.TemporaryDirectory(dir=destination) as tmp:
        staged=Path(tmp)/'results.tex'
        staged.write_bytes(raw)
        os.replace(staged,target)
    print('Installed tables and plot. Review the raw results, load matches and interpretation.')

if __name__=='__main__':
    if len(sys.argv)!=2:
        raise SystemExit('usage: import_results.py /path/to/host-session/experiments')
    try:
        install(Path(sys.argv[1]),here.parent/'technical-report')
    except (ValueError,OSError) as exc:
        raise SystemExit(str(exc))
