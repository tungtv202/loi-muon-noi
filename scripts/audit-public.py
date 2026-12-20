#!/usr/bin/env python3
"""Check release candidates without printing potentially sensitive contents."""
import ipaddress
import re
import subprocess
import sys
from release_files import ROOT, release_files

def problems(path):
    issues=[]
    if path.is_symlink() or any(parent.is_symlink() for parent in path.parents if parent != ROOT):
        return ['symlink']
    if path.stat().st_size > 2_000_000:
        issues.append('unexpected file size')
    if path.suffix == '.png':
        data=path.read_bytes();i=8;chunks=[]
        while i+12<=len(data):
            n=int.from_bytes(data[i:i+4],'big');chunks.append(data[i+4:i+8]);i+=n+12
        if data[:8] != b'\x89PNG\r\n\x1a\n' or i!=len(data) or any(c not in (b'IHDR',b'IDAT',b'IEND') for c in chunks):
            issues.append('image metadata or invalid PNG')
        return issues
    try:text=path.read_text()
    except UnicodeDecodeError:return ['unexpected binary']
    checks={
        'personal absolute path':r'/(?:Users|home)/[A-Za-z0-9_.-]+',
        'private key':r'-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----',
        'credential in URL':r'https?://[^\s/@:]+:[^\s/@]+@',
        'email address':r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b',
    }
    for label,pattern in checks.items():
        if re.search(pattern,text):issues.append(label)
    for match in re.finditer(r'(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])',text):
        try:address=ipaddress.ip_address(match.group())
        except ValueError:continue
        shared_network=ipaddress.ip_network((1681915904,10))
        if not address.is_loopback and (address.is_private or address in shared_network):
            issues.append('private network address');break
    return issues

def main():
    files=release_files();errors=[]
    for path in files:
        errors.extend((str(path.relative_to(ROOT)),issue) for issue in problems(path))
    # A future contributor cannot bypass the allowlist by staging another file.
    allowed={str(p.relative_to(ROOT)) for p in files}
    if (ROOT/'.git').exists():
        result=subprocess.run(['git','ls-files','-z'],cwd=ROOT,capture_output=True,check=True)
        for name in result.stdout.decode().split('\0'):
            if name and name not in allowed:errors.append((name,'tracked file outside release allowlist'))
    for name,issue in errors:print(f'{name}: {issue}',file=sys.stderr)
    print(f'Public source audit: {len(files)} files, {len(errors)} findings.')
    return bool(errors)

if __name__=='__main__':sys.exit(main())
