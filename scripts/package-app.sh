#!/bin/zsh
set -euo pipefail
root=${0:A:h:h}
cd "$root"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
export LOI_VERSION=${LOI_VERSION:-0.1.0-beta.2}
export LOI_BUILD=${LOI_BUILD:-2}
swift build -c release --arch arm64 --arch x86_64 -Xswiftc -file-prefix-map -Xswiftc "$root=/loi" -Xswiftc -debug-prefix-map -Xswiftc "$root=/loi"
binary=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Loi
mkdir -p dist
stage=$(mktemp -d "$root/dist/staging.XXXXXX")
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Lời Community.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$binary" "$bundle/Contents/MacOS/Loi"
# Strip linker debug-map entries, which otherwise contain absolute object paths.
/usr/bin/strip -S "$bundle/Contents/MacOS/Loi"
[[ $(lipo -archs "$bundle/Contents/MacOS/Loi") == *arm64* && $(lipo -archs "$bundle/Contents/MacOS/Loi") == *x86_64* ]]
export LOI_BUNDLE="$bundle"
python3 - <<'PY'
import os,plistlib
from pathlib import Path
info=dict(CFBundleExecutable='Loi',CFBundleIdentifier='org.loi.community',CFBundleName='Lời Community',
          CFBundleDisplayName='Lời Community',CFBundlePackageType='APPL',CFBundleIconFile='LoiAppIcon.icns',
          CFBundleShortVersionString=os.environ['LOI_VERSION'].split('-')[0],CFBundleVersion=os.environ['LOI_BUILD'],
          LoiReleaseVersion=os.environ['LOI_VERSION'],
          LSMinimumSystemVersion='15.0',NSHighResolutionCapable=True,
          NSMicrophoneUsageDescription='Lời dùng microphone để nhập giọng nói và ghi cuộc họp.',
          NSScreenCaptureUsageDescription='Lời thu âm thanh hệ thống để chép lời cuộc họp.',
          NSCameraUseContinuityCameraDeviceType=True,NSAppTransportSecurity={'NSAllowsLocalNetworking':True})
with (Path(os.environ['LOI_BUNDLE'])/'Contents/Info.plist').open('wb') as file:plistlib.dump(info,file)
PY
swift scripts/make-icon.swift "$bundle/Contents/Resources"
mv "$bundle/Contents/Resources/AppIcon.icns" "$bundle/Contents/Resources/LoiAppIcon.icns"
# Explicit opt-in only. Never embed a developer's identity by discovering a certificate.
codesign --force --deep --sign "${LOI_SIGN_IDENTITY:--}" --timestamp=none "$bundle"
codesign --verify --deep --strict "$bundle"
python3 - <<'PY'
import os,shutil
from pathlib import Path
source=Path(os.environ['LOI_BUNDLE']);destination=Path('dist/Lời Community.app')
if destination.exists():shutil.rmtree(destination)
shutil.move(str(source),destination)
PY
print 'Packaged dist/Lời Community.app. Ad-hoc builds are not Developer ID notarized.'
