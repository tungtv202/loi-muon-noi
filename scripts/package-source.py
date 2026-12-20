#!/usr/bin/env python3
"""Export reviewed source only, with normalized archive metadata."""
import subprocess
import zipfile
from release_files import ROOT,release_files

subprocess.run(['python3',str(ROOT/'scripts/audit-public.py')],check=True)
destination=ROOT/'dist/loi-community-source.zip'
destination.parent.mkdir(exist_ok=True)
with zipfile.ZipFile(destination,'w',compression=zipfile.ZIP_DEFLATED) as archive:
    for path in release_files():
        name=path.relative_to(ROOT).as_posix()
        info=zipfile.ZipInfo('loi-community/'+name,date_time=(2026,1,1,0,0,0))
        info.create_system=3
        executable=name.startswith('scripts/') and path.suffix in ('.sh','.py')
        info.external_attr=(0o100755 if executable else 0o100644)<<16
        info.compress_type=zipfile.ZIP_DEFLATED
        archive.writestr(info,path.read_bytes())
print('Created dist/loi-community-source.zip (no Git history or runtime data).')
