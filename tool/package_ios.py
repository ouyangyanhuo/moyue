#!/usr/bin/env python3
"""Package a device Release build for later signing. Never signs or installs."""

import argparse
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import zipfile


def check(condition, message):
    if not condition:
        raise ValueError(message)


def run(*args):
    return subprocess.check_output(args, text=True)


def info(bundle):
    return plistlib.loads((bundle / 'Info.plist').read_bytes())


def validate(app):
    metadata = info(app)
    check(metadata['CFBundlePackageType'] == 'APPL' and
          metadata['CFBundleSupportedPlatforms'] == ['iPhoneOS'],
          'Expected a device app, not a simulator build')
    check(not (app / 'embedded.mobileprovision').exists() and
          not (app / '_CodeSignature').exists(), 'Expected an unsigned app')
    frameworks = app / 'Frameworks'
    for name in ['App', 'Flutter', 'MoyueCore']:
        check((frameworks / f'{name}.framework' / name).is_file(), f'Missing {name}')
    assets = frameworks / 'App.framework' / 'flutter_assets'
    check(assets.is_dir() and not (assets / 'kernel_blob.bin').exists(),
          'Expected AOT-compiled Flutter assets')
    binaries = set()
    for bundle in [app, *sorted(frameworks.glob('*.framework'))]:
        binary = bundle / info(bundle)['CFBundleExecutable']
        check(binary.is_file() and binary.parent == bundle, f'Invalid executable in {bundle}')
        check(run('lipo', '-archs', binary).strip() == 'arm64', f'Invalid arch in {binary}')
        build = run('xcrun', 'vtool', '-show-build', binary)
        check(re.search(r'platform IOS\s|LC_VERSION_MIN_IPHONEOS\s', build),
              f'Expected iOS device binary in {bundle}')
        for item in re.findall(r'@rpath/(\S+\.framework/\S+)', run('otool', '-L', binary)):
            check((frameworks / item).is_file(), f'Missing framework dependency {item}')
        binaries.add(binary)
    return metadata, binaries


def package(app, output):
    metadata, binaries = validate(app)
    version = metadata['CFBundleShortVersionString']
    build = metadata['CFBundleVersion']
    check(re.fullmatch(r'[0-9.]+', version) and re.fullmatch(r'[0-9.]+', build),
          'Unexpected release version')
    output.mkdir(parents=True, exist_ok=True)
    ipa = output / f'Moyue-{version}-{build}-ios-unsigned.ipa'
    with tempfile.TemporaryDirectory(dir=output) as tmp:
        archive = Path(tmp) / ipa.name
        with zipfile.ZipFile(archive, 'w', compression=zipfile.ZIP_DEFLATED) as z:
            for path in sorted(app.rglob('*')):
                check(not path.is_symlink(), f'Unexpected symlink {path}')
                if not path.is_file() or path.name in {'.DS_Store', 'Icon\r'}:
                    continue
                item = zipfile.ZipInfo.from_file(path, 'Payload/' + str(path.relative_to(app.parent)))
                # Device bundles are read by a different user after installation.
                item.external_attr = (0o100755 if path in binaries else 0o100644) << 16
                z.writestr(item, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
        with zipfile.ZipFile(archive) as z:
            check(z.testzip() is None, 'CRC mismatch in IPA')
            for path in binaries:
                entry = 'Payload/' + str(path.relative_to(app.parent))
                check(z.getinfo(entry).external_attr >> 16 & 0o111, f'Mode lost for {entry}')
                check(z.read(entry) == path.read_bytes(), f'Binary changed during packaging: {entry}')
        archive.replace(ipa)
    digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
    ipa.with_suffix('.ipa.sha256').write_text(f'{digest}  {ipa.name}\n', encoding='ascii')
    print(f'{ipa} ({len(binaries)} arm64 executables, unsigned)\nSHA-256 {digest}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path, nargs='?', default=Path('build/ios/iphoneos/Runner.app'))
    parser.add_argument('--output', type=Path, default=Path('build/ios/ipa'))
    args = parser.parse_args()
    package(args.app.resolve(), args.output.resolve())
