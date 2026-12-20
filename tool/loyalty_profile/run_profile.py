#!/usr/bin/env python3
"""Build/launch P32 with a unique app identity and only generated fixture files."""
from pathlib import Path
from datetime import datetime, timezone
import argparse
import hashlib
import json
import os
import plistlib
import shutil
import subprocess
import time
import signal

parser = argparse.ArgumentParser()
parser.add_argument('--label', required=True)
parser.add_argument('--evidence', type=Path, required=True)
parser.add_argument('--reuse-build', action='store_true')
parser.add_argument('--build-only', action='store_true')
args = parser.parse_args()
if not args.label.replace('-', '').isalnum() or args.label.lower() != args.label:
    raise SystemExit('Use a lowercase alphanumeric label')
repo = Path(__file__).resolve().parents[2]
root = repo / 'build/s4-profile'
origin = json.loads((root / 'fixture-origin.json').read_text())
assert origin['isolated_fixture']
evidence = args.evidence.resolve()
evidence.mkdir(parents=True, exist_ok=True)
metadata = {'started_at_utc': datetime.now(timezone.utc).isoformat(), 'commands': [], 'label': args.label}

def locked():
    state = plistlib.loads(subprocess.check_output(['ioreg', '-n', 'Root', '-d', '1', '-a']))
    roots = state if isinstance(state, list) else [state]
    sessions = [s for root in roots for s in root.get('IOConsoleUsers', [])]
    if not sessions:
        raise RuntimeError('No se pudo acreditar una sesión gráfica activa')
    return any(s.get('CGSSessionScreenIsLocked', False) for s in sessions)

def run(command, name, **kwargs):
    start = time.time()
    limit = kwargs.pop('timeout', None)
    reason = None
    with (evidence / f'{args.label}-{name}.txt').open('w') as log:
        process = subprocess.Popen(command, cwd=repo, stdout=log, stderr=subprocess.STDOUT,
                                   start_new_session=True, **kwargs)
        while process.poll() is None:
            if name == 'profile' and locked():
                reason = 'Sesión bloqueada: muestra excluida de aceptación'
            elif limit and time.time()-start > limit:
                reason = 'Tiempo máximo agotado'
            if reason:
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.wait()
                break
            time.sleep(1)
    metadata['commands'].append({'command': list(map(str, command)), 'exit_code': process.returncode,
                                 'seconds': time.time()-start, 'excluded_reason': reason})
    if process.returncode or reason:
        (evidence / f'{args.label}-resultado.json').write_text(json.dumps(metadata, indent=2))
        raise SystemExit(f'{name} failed: see {evidence}')

if not args.reuse_build:
    run(['flutter', 'build', 'macos', '--profile', '--config-only', '--no-pub',
         '--target=tool/loyalty_profile/main.dart', f'--dart-define=P32_ROOT={root}'], 'config')
    run(['caffeinate', '-i', 'xcodebuild', '-workspace', 'macos/Runner.xcworkspace',
         '-scheme', 'Runner', '-configuration', 'Profile', '-derivedDataPath', 'build/macos',
         '-destination', 'platform=macOS,arch=arm64', 'ARCHS=arm64',
         'ONLY_ACTIVE_ARCH=YES', 'CODE_SIGN_IDENTITY=-'], 'build')

if args.build_only:
    metadata['build_only'] = True
    (evidence / f'{args.label}-resultado.json').write_text(json.dumps(metadata, indent=2))
    print(json.dumps(metadata, indent=2))
    raise SystemExit(0)

if locked():
    metadata['blocked'] = 'Desbloquear macOS antes de medir frames'
    (evidence / f'{args.label}-resultado.json').write_text(json.dumps(metadata, indent=2))
    raise SystemExit(metadata['blocked'])
metadata['screen_unlocked_before_run'] = True
source = repo / 'build/macos/Build/Products/Profile/pos_flutter.app'
app = root / 'apps' / f'P32-{args.label}.app'
assert not app.exists(), 'Preserve the previous app; choose another label'
app.parent.mkdir(exist_ok=True)
shutil.copytree(source, app, symlinks=True)
info = app / 'Contents/Info.plist'
settings = plistlib.loads(info.read_bytes())
settings.update(CFBundleIdentifier=f'local.pos.p32.{args.label}', CFBundleName=f'P32 {args.label}', CFBundleDisplayName=f'P32 {args.label}')
info.write_bytes(plistlib.dumps(settings))
entitlements = root / 'profile-only.entitlements'
entitlements.write_bytes(plistlib.dumps({'com.apple.security.cs.allow-jit': True, 'com.apple.security.network.server': True}))
# The generated copy may access its fixture path. Production entitlements stay intact.
run(['codesign', '--force', '--deep', '--sign', '-', '--entitlements', str(entitlements), str(app)], 'codesign')
binary = app / 'Contents/MacOS' / settings['CFBundleExecutable']
run(['file', str(binary)], 'architecture')
metadata['bundle_id'] = settings['CFBundleIdentifier']
metadata['executable_sha256'] = hashlib.sha256(binary.read_bytes()).hexdigest()
metadata['fixture_source_sha256'] = {mode: hashlib.sha256((root / f'{mode}.sqlite').read_bytes()).hexdigest() for mode in origin['modes']}
run(['caffeinate', '-d', '-i', str(binary)], 'profile', env={**os.environ, 'TZ': 'America/Mexico_City', 'P32_LABEL': args.label}, timeout=600)
result = root / 'runs' / args.label
assert json.loads((result / 'complete.json').read_text())['http_attempts'] == 0
for file in result.iterdir():
    if file.suffix in ('.json', '.png'):
        shutil.copy2(file, evidence / f'{args.label}-{file.name}')
metadata['finished_at_utc'] = datetime.now(timezone.utc).isoformat()
(evidence / f'{args.label}-resultado.json').write_text(json.dumps(metadata, indent=2))
print(json.dumps(metadata, indent=2))
