#!/bin/bash
# 下载万象拼音并预编译词库，产出 Resources/SharedSupport，随后运行引擎测试。
# 键盘扩展内存有限，词库在构建时编译好，设备上首次使用不需要部署。
set -euo pipefail

WANXIANG_VERSION=v18.4.3
WANXIANG_SHA256=c9c599ea24ae3e1711784d0e11ea77f1d8d541bde147e868e29909a635135439

root=$(cd "$(dirname "$0")/.." && pwd)
vendor="$root/Vendor"
shared="$root/Resources/SharedSupport"
library="$vendor/build/macosx/libRime.a"
archive="$vendor/wanxiang-$WANXIANG_VERSION.zip"
mkdir -p "$vendor"

[ -f "$library" ] || "$root/scripts/build-librime.sh" macosx

if ! echo "$WANXIANG_SHA256  $archive" | shasum -a 256 -c - >/dev/null 2>&1; then
  curl -fsSL -o "$archive" \
    "https://github.com/amzxyz/rime_wanxiang/releases/download/$WANXIANG_VERSION/rime-wanxiang-base.zip"
  echo "$WANXIANG_SHA256  $archive" | shasum -a 256 -c -
fi

rm -rf "$shared"
mkdir -p "$shared"
unzip -q "$archive" -d "$shared"
rm -rf "$shared/custom" "$shared/AGENTS.md" "$shared/weasel.yaml"
# 补丁对不上时会报错，升级万象后需要重新核对。
patch -s -f -p1 -d "$shared" < "$root/scripts/user_predict.patch"
# 插件与 Mac、Windows 共用。同时修改插件时，用环境变量 RHYME_SMART_ENGLISH 指向本机的仓库。
plugin=${RHYME_SMART_ENGLISH:-$root/Plugins/smart-english}
[ -f "$plugin/plugin.json" ] || git -C "$root" submodule update --init --depth 1 Plugins/smart-english
[ -f "$plugin/plugin.json" ] || { echo "缺少插件 rhyme-smart-english" >&2; exit 1; }
mkdir -p "$shared/plugins/smart_english"
cp "$plugin/plugin.json" "$shared/plugins/smart_english/"
cp "$plugin"/lua/*.lua "$shared/lua/"
cat > "$shared/default.custom.yaml" <<'YAML'
patch:
  schema_list:
    - schema: wanxiang
    - schema: wanxiang_t9
YAML

# 插件靠静态构造函数注册，必须用 force_load 完整载入静态库。
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 -I "$vendor/build/headers" \
  "$root/Engine/RimeEngine.swift" "$root/Engine/NinePinyin.swift" "$root/Engine/Tests/main.swift" \
  "$root/Keyboard/InputSession.swift" "$root/Keyboard/TrackpadCursor.swift" "$root/Keyboard/TrackpadGesture.swift" "$root"/Shared/*.swift \
  -Xlinker -force_load -Xlinker "$library" -o "$vendor/engine-test"

"$vendor/engine-test" prebuild "$shared"
if [[ "${BUILD_ONLY:-false}" != true ]]; then
  "$vendor/engine-test" test "$shared"
fi
du -sh "$shared"
