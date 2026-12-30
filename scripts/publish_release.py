"""Publish a verified static MultiSwitcher release to Beget. No proxy restart."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import uuid
import xml.etree.ElementTree as ET
from build_release import NS, key_material, sign

REMOTE = 'beget_spb'
BEGET_MIRROR = 'beget_spb'
BEGET_DOWNLOADS = '/srv/beget-web/downloads/multiswitcher'
BASE = '/var/www/multiswitcher'
URL = 'https://sokolovmo.ru/multiswitcher/'


def sync_beget_mirror(directory, manifest):
    """Sync immutable release artifacts to Beget RU download mirror before flipping appcast."""
    names = [manifest['archive']]
    if manifest.get('installer'):
        names.append(manifest['installer'])
    checksums = {name: hashlib.sha256((directory / name).read_bytes()).hexdigest() for name in names}
    stage = f'{BEGET_DOWNLOADS}/.stage-{uuid.uuid4().hex}'
    subprocess.run(['ssh', BEGET_MIRROR, 'mkdir', '-p', stage], check=True)
    try:
        subprocess.run(['rsync', '-t', *(str(directory / n) for n in names), f'{BEGET_MIRROR}:{stage}/'], check=True)
        mirror_prog = r'''
import hashlib, os
from pathlib import Path
dst = Path(DST)
stage = Path(STAGE)
for name, expected in CHECKSUMS.items():
    src = stage / name
    if hashlib.sha256(src.read_bytes()).hexdigest() != expected:
        raise SystemExit('Beget mirror checksum mismatch: ' + name)
    target = dst / name
    if target.is_symlink() or (target.exists() and hashlib.sha256(target.read_bytes()).hexdigest() != expected):
        raise SystemExit('Refusing to overwrite an immutable mirror file: ' + name)
for name in CHECKSUMS:
    src = stage / name
    src.chmod(0o644)
    target = dst / name
    if not target.exists():
        os.link(src, target)
    if target.is_symlink() or hashlib.sha256(target.read_bytes()).hexdigest() != CHECKSUMS[name]:
        raise SystemExit('Unexpected mirror file: ' + name)
    src.unlink()
stage.rmdir()
print('Synced to Beget mirror:', len(CHECKSUMS), 'files')
'''
        mirror_prog = f'DST={BEGET_DOWNLOADS!r}\nSTAGE={stage!r}\nCHECKSUMS={checksums!r}\n' + mirror_prog
        subprocess.run(['ssh', BEGET_MIRROR, 'python3', '-'], input=mirror_prog, text=True, check=True)
    except Exception:
        subprocess.run(['ssh', BEGET_MIRROR, 'rm', '-rf', stage], check=False)
        raise


def verify(directory, seed, sparkle):
    manifest = json.loads((directory / 'latest.json').read_text())
    public, key = key_material(seed.read_bytes())
    if manifest['updater_public_key'] != public:
        raise ValueError('wrong signing key')
    archive = directory / manifest['archive']
    if archive.name != manifest['archive'] or not archive.name.endswith('-arm64.zip'):
        raise ValueError('invalid archive name')
    if archive.stat().st_size != manifest['bytes'] or hashlib.sha256(archive.read_bytes()).hexdigest() != manifest['sha256']:
        raise ValueError('archive changed after signing')
    sign(sparkle / 'bin/sign_update', key, directory / 'appcast.xml', verify=True)
    item = ET.parse(directory / 'appcast.xml').find('./channel/item')
    enclosure = item.find('enclosure')
    if enclosure.get('url') != URL + archive.name or item.find(f'{{{NS}}}version').text != str(manifest['build']):
        raise ValueError('feed does not describe this release or server')
    sign(sparkle / 'bin/sign_update', key, archive, verify=True, signature=enclosure.get(f'{{{NS}}}edSignature'))
    for name in ['index.html', 'install.sh', 'LICENSE', 'THIRD-PARTY-NOTICES.md', 'SHA256SUMS', manifest['source']]:
        if Path(name).name != name or not (directory / name).is_file():
            raise ValueError('required distribution file missing')
    allowed = {'index.html', 'install.sh', 'LICENSE', 'THIRD-PARTY-NOTICES.md',
               'SHA256SUMS', 'latest.json', 'appcast.xml', manifest['source'], manifest['archive']}
    if 'multiswitcher-demo.mp4' in (directory / 'index.html').read_text():
        for name in ('multiswitcher-demo.mp4', 'multiswitcher-demo-poster.jpg'):
            if not (directory / name).is_file():
                raise ValueError('product video asset missing')
            allowed.add(name)
    if installer := manifest.get('installer'):
        if Path(installer).name != installer or not installer.endswith('-arm64.dmg'):
            raise ValueError('invalid installer name')
        dmg = directory / installer
        if dmg.stat().st_size != manifest['installer_bytes'] or hashlib.sha256(dmg.read_bytes()).hexdigest() != manifest['installer_sha256']:
            raise ValueError('installer changed after signing')
        sign(sparkle / 'bin/sign_update', key, dmg, verify=True, signature=manifest['installer_signature'])
        allowed.add(installer)
    if any(p.name not in allowed or p.is_symlink() or not p.is_file() for p in directory.iterdir()):
        raise ValueError('unexpected distribution file; refuse to upload extra files')
    for line in (directory / 'SHA256SUMS').read_text().splitlines():
        digest, name = line.split('  ', 1)
        if Path(name).name != name or hashlib.sha256((directory / name).read_bytes()).hexdigest() != digest:
            raise ValueError('checksum mismatch')
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('--seed', type=Path, default=Path.home() / 'Library/Application Support/MultiReleases/Signing/MultiSwitcher.seed')
    parser.add_argument('--sparkle', type=Path, default=Path('/tmp/multiswitcher-sparkle-2.10.0'))
    parser.add_argument('--skip-beget-mirror', action='store_true', help='Skip syncing immutable download artifacts to Beget mirror')
    args = parser.parse_args()
    directory = args.directory.resolve()
    manifest = verify(directory, args.seed, args.sparkle)
    identity = f"build-{int(manifest['build'])}-{manifest['sha256'][:16]}"
    digests = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in directory.iterdir()}
    incoming = BASE + '/incoming-' + uuid.uuid4().hex
    subprocess.run(['ssh', REMOTE, 'mkdir', '-p', incoming], check=True)
    subprocess.run(['rsync', '-rt', str(directory) + '/', REMOTE + ':' + incoming + '/'], check=True)
    # Remote program receives no keys. All paths are generated, not arbitrary shell input.
    program = r'''
import fcntl, hashlib, json, os
from pathlib import Path
root = Path('/var/www/multiswitcher')
with (root / '.publish.lock').open('w') as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    incoming = Path(INCOMING)
    if any(p.is_symlink() or not p.is_file() for p in incoming.iterdir()):
        raise SystemExit('Unexpected staging entry')
    if {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in incoming.iterdir()} != DIGESTS:
        raise SystemExit('Staged distribution differs from verified release')
    manifest = json.loads((incoming / 'latest.json').read_text())
    for line in (incoming / 'SHA256SUMS').read_text().splitlines():
        digest, name = line.split('  ', 1)
        if Path(name).name != name or hashlib.sha256((incoming / name).read_bytes()).hexdigest() != digest:
            raise SystemExit('Remote checksum mismatch')
    incoming.chmod(0o755)
    for entry in incoming.iterdir():
        entry.chmod(0o644)
    releases = root / 'releases'
    releases.mkdir(exist_ok=True)
    target = releases / IDENTITY
    if target.exists():
        raise SystemExit('Release already exists; do not overwrite immutable builds')
    current = root / 'current'
    old = current.resolve() if current.is_symlink() else None
    if old:
        previous = json.loads((old / 'latest.json').read_text())
        if previous['updater_public_key'] != manifest['updater_public_key']:
            raise SystemExit('Unexpected Sparkle key change')
        if int(previous['build']) >= int(manifest['build']):
            raise SystemExit('Build number must increase')
        # Old ZIP/source links remain available after the directory switch.
        for pattern in ('MultiSwitcher-*.zip', 'MultiSwitcher-*.dmg', 'MultiSwitcher-*-source.tar.gz'):
            for archive in old.glob(pattern):
                destination = incoming / archive.name
                if not destination.exists():
                    os.link(archive, destination)
    if manifest.get('installer') and not (incoming / 'installer.dmg').exists():
        os.link(incoming / manifest['installer'], incoming / 'installer.dmg')
    incoming.rename(target)
    if old:
        temporary = root / '.previous-next'
        temporary.unlink(missing_ok=True)
        temporary.symlink_to(old)
        temporary.replace(root / 'previous')
    temporary = root / '.current-next'
    temporary.unlink(missing_ok=True)
    temporary.symlink_to(target)
    temporary.replace(current)
    print('Published', target.name)
'''
    if not args.skip_beget_mirror:
        sync_beget_mirror(directory, manifest)
    program = 'DIGESTS = ' + repr(digests) + '\nINCOMING = ' + repr(incoming) + '\nIDENTITY = ' + repr(identity) + '\n' + program
    subprocess.run(['ssh', REMOTE, 'python3', '-'], input=program, text=True, check=True)
    print(URL)


if __name__ == '__main__':
    main()
