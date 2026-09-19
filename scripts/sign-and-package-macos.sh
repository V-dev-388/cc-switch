#!/usr/bin/env bash
# 在 pnpm tauri build 之后跑：对 macOS 产物做 ad-hoc 重签并重新出 dmg。
#
# 为什么需要：这份配置里 bundle.macOS 没有 signingIdentity，整条构建链不跑 codesign，
# 所以 Tauri 打出来的 .app 只带链接器的 linker-signed 签名，
# `codesign --verify --deep --strict` 会报 "code has no resources but signature indicates
# they must be present"，浏览器下载后 Gatekeeper 直接弹「已损坏」。
# Tauri 没有 afterBundleCommand 这种钩子，.app 是 bundler 组装的，所以只能放在打包之后。
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUNDLE="$REPO_ROOT/src-tauri/target/release/bundle"
APP_SRC="$BUNDLE/macos/CC Switch.app"

if [ ! -d "$APP_SRC" ]; then
  echo "找不到 $APP_SRC —— 先跑 pnpm tauri build" >&2
  exit 1
fi

VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_SRC/Contents/Info.plist")"
ARCH="$(uname -m)"
WORK="$BUNDLE/macos/.sign-work"
OUT="$BUNDLE/macos/CC.Switch_${VER}_${ARCH}-signed.dmg"

echo "==> 复制一份来签（不动 target 里的原始产物）"
rm -rf "$WORK"; mkdir -p "$WORK/payload"
ditto "$APP_SRC" "$WORK/payload/CC Switch.app"
ln -s /Applications "$WORK/payload/Applications"

echo "==> ad-hoc 重签"
codesign --force --deep -s - "$WORK/payload/CC Switch.app"
codesign --verify --deep --strict "$WORK/payload/CC Switch.app"
echo "    签后签名行："
codesign -dvv "$WORK/payload/CC Switch.app" 2>&1 | sed -n '/CodeDirectory/p;s/^/      /'

echo "==> 重新出 dmg"
rm -f "$OUT"
hdiutil create -volname "CC Switch" -srcfolder "$WORK/payload" -ov -format UDZO "$OUT" >/dev/null
rm -rf "$WORK"

echo "==> 复核：挂载产物再验一次（不过就整个脚本失败）"
MNT="$BUNDLE/macos/.verify-mnt"; rm -rf "$MNT"; mkdir -p "$MNT"
hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$OUT" >/dev/null
codesign --verify --deep --strict "$MNT/CC Switch.app"
hdiutil detach "$MNT" -quiet
rmdir "$MNT"

echo
echo "全部通过。要上传的是这个文件："
echo "  $OUT"
shasum -a 256 "$OUT" | sed 's/^/  sha256 /'
