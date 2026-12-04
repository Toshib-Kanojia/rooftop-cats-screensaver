#!/usr/bin/env python3
"""Rebuild the native screensaver from this self-contained source package."""
from pathlib import Path
import argparse
import hashlib
import json
import os
import shutil
import subprocess

root = Path(__file__).resolve().parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output', type=Path, default=root / 'build/RooftopCats.saver')
args = parser.parse_args()
bundle = args.output.expanduser().resolve()
if bundle.exists():
    raise SystemExit(f'Output already exists; choose a new --output path: {bundle}')
source = root / 'src'
resources = bundle / 'Contents/Resources'
binary = bundle / 'Contents/MacOS/RooftopCats'
binary.parent.mkdir(parents=True)
shutil.copytree(root / 'Resources', resources)
shutil.copy2(root / 'Info.plist', bundle / 'Contents/Info.plist')
for name in ['RooftopScene.metal', 'native-canvas.js']:
    shutil.copy2(source / name, resources / name)
files = ['RooftopCatsView.m', 'RooftopCatsRenderer.m', 'RooftopCatsOptions.m',
         'RooftopCatsSettings.m', 'RCAmbience.m', 'RCMetalPresenter.m',
         'RCSceneCache.m', 'RCMetalScene.m', 'RCLiveWeather.m', 'RCEngineClient.m']
frameworks = ['Cocoa', 'ScreenSaver', 'JavaScriptCore', 'AVFoundation',
              'Metal', 'MetalKit', 'QuartzCore', 'IOKit', 'CoreText']
command = ['xcrun', 'clang', '-bundle', '-fobjc-arc', '-O2', '-Wall', '-Wextra',
           '-mmacosx-version-min=11.0', '-arch', 'arm64', '-arch', 'x86_64']
for name in frameworks:
    command += ['-framework', name]
command += ['-lcompression', '-lz', '-o', str(binary)] + [str(source / f) for f in files]
subprocess.run(command, check=True)

# The engine helper runs the scene in its own process, where JavaScriptCore may use its JIT.
engine = bundle / 'Contents/Helpers/RooftopCatsEngine'
engine.parent.mkdir(parents=True)
command = ['xcrun', 'clang', '-fobjc-arc', '-O2', '-Wall', '-Wextra', '-mmacosx-version-min=11.0',
           '-arch', 'arm64', '-arch', 'x86_64', '-I', str(source)]
for name in ['Cocoa', 'JavaScriptCore', 'Metal', 'MetalKit', 'QuartzCore', 'CoreText']:
    command += ['-framework', name]
command += ['-lcompression', '-lz', '-o', str(engine)]
command += [str(source / name) for name in ['RCEngineMain.m', 'RooftopCatsRenderer.m', 'RCSceneCache.m', 'RCMetalScene.m', 'RooftopCatsOptions.m']]
subprocess.run(command, check=True)

# A changed scene rebuilds its lossless data caches; no stale cache is reused.
html = resources / 'rooftop_cats.html'
cache = resources / 'startup-cache'
index = json.loads((cache / 'manifest.json').read_text()) if (cache / 'manifest.json').exists() else {}
if index.get('format') != 3 or index.get('htmlSHA256') != hashlib.sha256(html.read_bytes()).hexdigest():
    baker = bundle.parent / 'bake-scene'
    command = ['xcrun', 'clang', '-fobjc-arc', '-O2', '-I', str(source)]
    for name in ['Cocoa', 'JavaScriptCore', 'MetalKit', 'Metal', 'QuartzCore', 'CoreText']:
        command += ['-framework', name]
    command += ['-lcompression', '-lz', str(root / 'bake-native-scene.m')]
    command += [str(source / name) for name in ['RooftopCatsRenderer.m', 'RCSceneCache.m', 'RCMetalScene.m', 'RooftopCatsOptions.m']]
    command += ['-o', str(baker)]
    subprocess.run(command, check=True)
    if cache.exists():
        shutil.rmtree(cache)
    subprocess.run([str(baker), str(html), str(resources / 'native-canvas.js')],
                   env=dict(os.environ, ROOFTOPCATS_BAKE_DIR=str(cache)), check=True)
    # The same for 2560x1440 (render scale 4), which most Retina displays use, so their first start is instant too.
    high = resources / 'startup-cache-4'
    if high.exists():
        shutil.rmtree(high)
    subprocess.run([str(baker), str(html), str(resources / 'native-canvas.js')],
                   env=dict(os.environ, ROOFTOPCATS_BAKE_DIR=str(high), ROOFTOPCATS_RENDER_SCALE='4'), check=True)
# Sign the engine with its JIT entitlement first, then the bundle around it (no --deep: that would strip the entitlement).
subprocess.run(['codesign', '--force', '--sign', '-', '--options', 'runtime',
                '--entitlements', str(root / 'engine.entitlements'), str(engine)], check=True)
subprocess.run(['codesign', '--force', '--sign', '-', str(bundle)], check=True)
subprocess.run(['codesign', '--verify', '--strict', str(bundle)], check=True)
print(str(bundle))
