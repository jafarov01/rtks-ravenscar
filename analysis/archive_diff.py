"""Generate the patch against the original Guide Extended Example, independent of build outputs."""
from pathlib import Path
from zipfile import ZipFile
from difflib import unified_diff
from hashlib import sha256

root=Path(__file__).resolve().parents[1]
src=root/'code/ada-baseline'
archive=root/'references/GEE.zip'
if sha256(archive.read_bytes()).hexdigest()!='f80e0fcb6b55fa873a2b2fa9fceed59b9ac46184cbd556c603ac4ae6742c64a1':
    raise ValueError('Unexpected archive checksum')
with ZipFile(archive) as z:
    originals={x.split('/',1)[1]:z.read(x) for x in z.namelist() if not x.endswith('/')}
current={str(p.relative_to(src)):p.read_bytes() for pattern in ['gee.gpr','gnat.adc','src/*.ad?','src-cpu/*/*.ad?'] for p in src.glob(pattern)}
rows=[]; patch=[]
for key in sorted(originals.keys() | current.keys()):
    a,b=originals.get(key,b''),current.get(key,b'')
    if a==b: continue
    rows.append(('added' if not a else 'removed' if not b else 'changed')+' '+key)
    patch.extend(unified_diff(a.decode('latin1').splitlines(True),b.decode('latin1').splitlines(True),'a/'+key,'b/'+key))
(root/'references/baseline.diff').write_bytes(''.join(patch).encode('latin1'))
print('\n'.join(rows))
