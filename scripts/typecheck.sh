#!/bin/bash
# 没有 Xcode 时，用命令行工具里的 Mac Catalyst SDK 检查 UIKit / SwiftUI 代码。
# 只能发现类型错误，不能代替 iOS 构建。
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/Vendor/build/typecheck"
sdk=$(xcrun --show-sdk-path)
headers="$root/Vendor/build/headers"
mkdir -p "$out"
[ -d "$headers" ] || { echo "缺少 librime 头文件，需要先运行 scripts/build-librime.sh macosx" >&2; exit 1; }

flags=(
  -swift-version 5 -sdk "$sdk" -target arm64-apple-ios26.0-macabi
  -Fsystem "$sdk/System/iOSSupport/System/Library/Frameworks"
  -I "$sdk/System/iOSSupport/usr/lib/swift" -I "$headers" -I "$out"
)
swiftc "${flags[@]}" -parse-as-library -emit-module -module-name RimeSync \
  -emit-module-path "$out/RimeSync.swiftmodule" "$root"/Packages/RimeSync/Sources/RimeSync/*.swift

for target in App Keyboard; do
  [ -d "$root/$target" ] || continue
  echo "== $target"
  find "$root/$target" "$root/Shared" "$root/Engine/RimeEngine.swift" "$root/Engine/NinePinyin.swift" -name '*.swift' -print0 |
    xargs -0 swiftc "${flags[@]}" -parse-as-library -typecheck -module-name "$target"
done
echo "类型检查通过"
