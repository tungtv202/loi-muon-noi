#!/usr/bin/env python3
"""Build and audit public release archives without runtime data or developer identity."""
import hashlib
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile
from release_files import ROOT,release_files

def run(args,**kwargs):
    return subprocess.run(args,cwd=ROOT,check=True,**kwargs)

def archive_files(destination,files,base):
    with zipfile.ZipFile(destination,'w',compression=zipfile.ZIP_DEFLATED) as archive:
        for path in files:
            assert not path.is_symlink(),'Symlinks are not permitted in release assets'
            info=zipfile.ZipInfo(path.relative_to(base).as_posix(),date_time=(2026,1,1,0,0,0))
            info.create_system=3
            info.external_attr=(0o100755 if path.name=='Loi' else 0o100644)<<16
            info.compress_type=zipfile.ZIP_DEFLATED
            archive.writestr(info,path.read_bytes())

def main():
    version=os.environ.get('LOI_VERSION','0.1.0-beta.1')
    if not re.fullmatch(r'\d+\.\d+\.\d+(?:-(?:alpha|beta|rc)\.\d+)?',version):
        raise SystemExit('Invalid release version')
    environment=os.environ.copy()
    environment['LOI_VERSION']=version
    # Community previews never discover or use a personal signing identity.
    environment.pop('LOI_SIGN_IDENTITY',None)
    run([sys.executable,'scripts/audit-public.py'])
    run(['scripts/package-app.sh'],env=environment)
    bundle=ROOT/'dist/Lời Community.app'
    files=sorted(p for p in bundle.rglob('*') if p.is_file())
    expected={'Contents/Info.plist','Contents/MacOS/Loi','Contents/Resources/LoiLogo.png',
              'Contents/Resources/LoiAppIcon.icns','Contents/_CodeSignature/CodeResources'}
    assert {p.relative_to(bundle).as_posix() for p in files}==expected,'Unexpected app contents'
    patterns=[rb'/(?:Users|home)/[A-Za-z0-9_.-]+',
              rb'-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----',
              rb'https?://[^\s/@:\x00]+:[^\s/@\x00]+@',
              rb'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b']
    for path in files:
        assert not path.is_symlink(),'App symlink found'
        assert not any(re.search(pattern,path.read_bytes()) for pattern in patterns),'Sensitive app metadata found'
    info=plistlib.loads((bundle/'Contents/Info.plist').read_bytes())
    assert info['CFBundleIdentifier']=='org.loi.community'
    assert info['LoiReleaseVersion']==version
    signature=run(['codesign','-dv','--verbose=2',str(bundle)],capture_output=True,text=True)
    assert 'Signature=adhoc' in signature.stderr and 'TeamIdentifier=not set' in signature.stderr
    app_zip=ROOT/'dist'/f'loi-community-{version}-macos-arm64.zip'
    archive_files(app_zip,files,bundle.parent)
    run([sys.executable,'scripts/package-source.py'])
    source_zip=ROOT/'dist'/f'loi-community-{version}-source.zip'
    source_zip.write_bytes((ROOT/'dist/loi-community-source.zip').read_bytes())
    with tempfile.TemporaryDirectory(prefix='loi-release-check-') as temporary:
        directory=Path(temporary)
        with zipfile.ZipFile(source_zip) as archive:
            names=archive.namelist()
            assert all(not Path(name).is_absolute() and '..' not in Path(name).parts for name in names)
            assert set(names)=={'loi-community/'+p.relative_to(ROOT).as_posix() for p in release_files()}
            archive.extractall(directory)
        run([sys.executable,str(directory/'loi-community/scripts/audit-public.py')])
        run(['gitleaks','dir','--redact','--no-banner',str(directory/'loi-community')])
        with zipfile.ZipFile(app_zip) as archive:archive.extractall(directory)
        (directory/'Lời Community.app/Contents/MacOS/Loi').chmod(0o755)
        run(['codesign','--verify','--deep','--strict',str(directory/'Lời Community.app')])
    sums=ROOT/'dist'/f'SHA256SUMS-{version}.txt'
    sums.write_text(''.join(hashlib.sha256(path.read_bytes()).hexdigest()+'  '+path.name+'\n' for path in [app_zip,source_zip]))
    print(f'Release {version}: app/source archives audited, extracted signature verified, checksums written.')

if __name__=='__main__':main()
