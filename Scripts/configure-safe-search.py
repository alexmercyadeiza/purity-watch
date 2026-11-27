#!/usr/bin/env python3
"""Install only Purity Watch's managed SafeSearch hosts block. Requires admin.
No DNS server, browser preferences, TLS certificates, or other hosts entries change.
Use --preview for the exact block, --apply to install, or --remove to undo it.
"""
import argparse
import datetime
import ipaddress
import json
import os
from pathlib import Path
import re
import stat
import tempfile

BEGIN = '# BEGIN PURITY WATCH SAFESEARCH'
END = '# END PURITY WATCH SAFESEARCH'
HOSTS = Path('/private/etc/hosts')
CONFIG = Path(__file__).resolve().parent.parent / 'Config/safe-search-routing.json'

def render(config):
    if config.get('version') != 1 or not config.get('groups'):
        raise ValueError('Unsupported SafeSearch configuration')
    lines = [BEGIN, '# Google and Brave server-enforced SafeSearch; installed by Purity Watch.']
    names = set()
    for group in config['groups']:
        addresses = [ipaddress.ip_address(a) for a in group['addresses']]
        if not addresses or not group['hosts']:
            raise ValueError('Empty SafeSearch group')
        for host in group['hosts']:
            if not re.fullmatch(r'[a-z0-9]+(?:[a-z0-9.-]*[a-z0-9])?', host) or '.' not in host or host in names:
                raise ValueError('Invalid or duplicate managed hostname')
            names.add(host)
            for address in addresses:
                lines.append(f'{address}\t{host}')
    return '\n'.join(lines + [END]) + '\n', names

def without_managed(text):
    lines = text.splitlines(keepends=True)
    begins = [i for i,line in enumerate(lines) if line.strip() == BEGIN]
    ends = [i for i,line in enumerate(lines) if line.strip() == END]
    if not begins and not ends: return text
    if len(begins) != 1 or len(ends) != 1 or begins[0] >= ends[0]:
        raise ValueError('Malformed managed block; no changes made')
    return ''.join(lines[:begins[0]] + lines[ends[0] + 1:])

def compose(original, block, names):
    base = without_managed(original)
    for line in base.splitlines():
        tokens = line.split('#', 1)[0].split()
        if set(tokens[1:]) & names:
            raise ValueError('An existing hosts entry conflicts with SafeSearch; no changes made')
    return base + ('' if not base or base.endswith('\n') else '\n') + block

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--preview', action='store_true')
    mode.add_argument('--apply', action='store_true')
    mode.add_argument('--remove', action='store_true')
    args = parser.parse_args()
    block, names = render(json.loads(CONFIG.read_text()))
    if args.preview:
        print(block, end='')
        return
    if os.geteuid() != 0: raise SystemExit('Administrator authentication is required.')
    original = HOSTS.read_bytes()
    text = original.decode('utf-8')
    updated = (without_managed(text) if args.remove else compose(text, block, names)).encode('utf-8')
    if updated == original:
        print('SafeSearch hosts configuration is already up to date.')
        return
    metadata = HOSTS.stat()
    backup = HOSTS.with_name('hosts.purity-watch-backup-' + datetime.datetime.now().strftime('%Y%m%d-%H%M%S-%f'))
    fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, stat.S_IMODE(metadata.st_mode))
    with os.fdopen(fd, 'wb') as handle:
        handle.write(original)
        handle.flush(); os.fsync(handle.fileno())
    fd, temporary = tempfile.mkstemp(prefix='.purity-hosts-', dir=HOSTS.parent)
    try:
        with os.fdopen(fd, 'wb') as handle:
            os.fchmod(handle.fileno(), stat.S_IMODE(metadata.st_mode))
            os.fchown(handle.fileno(), metadata.st_uid, metadata.st_gid)
            handle.write(updated)
            handle.flush(); os.fsync(handle.fileno())
        if HOSTS.read_bytes() != original: raise RuntimeError('Hosts file changed concurrently; installation canceled')
        os.replace(temporary, HOSTS)
    finally:
        if os.path.exists(temporary): os.unlink(temporary)
    print('Removed Purity Watch SafeSearch routing.' if args.remove else f'Installed SafeSearch routing for {len(names)} exact hostnames.')
    print('Backup:', backup)

if __name__ == '__main__': main()
