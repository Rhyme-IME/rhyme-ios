#!/bin/bash
# 把构建好的 Rime.app 打包成供侧载工具重签名的 IPA。
# 用法：scripts/package-ipa.sh <Rime.app> <输出.ipa>
set -euo pipefail

app=$1
output=$2
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/Payload" "$(dirname "$output")"
ditto "$app" "$work/Payload/Rime.app"

# 侧载工具从现有签名里读取权限声明。完全不签名会丢掉 App Group，
# 键盘就读不到主 App 同步的词库，所以这里做一次临时签名，由内到外。
codesign --force --sign - --entitlements "$root/Keyboard/Keyboard.entitlements" "$work/Payload/Rime.app/PlugIns/Keyboard.appex"
codesign --force --sign - --entitlements "$root/App/Rime.entitlements" "$work/Payload/Rime.app"

for bundle in "$work/Payload/Rime.app" "$work/Payload/Rime.app/PlugIns/Keyboard.appex"; do
  codesign -d --entitlements - --xml "$bundle" 2>/dev/null | grep -q 'group.dev.sor85.rime' ||
    { echo "缺少 App Group 权限：$bundle" >&2; exit 1; }
done

rm -f "$output"
output=$(cd "$(dirname "$output")" && pwd)/$(basename "$output")
(cd "$work" && zip -qry "$output" Payload)
ls -lh "$output"
