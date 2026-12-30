#!/bin/bash
# 编译 librime（含 lua、octagram 插件）静态库。
# 用法：scripts/build-librime.sh [iphoneos] [iphonesimulator] [macosx]
# 含 iOS 平台时产出 Frameworks/Rime.xcframework；macosx 只用于本机验证和预编译词库。
set -euo pipefail

LIBRIME_COMMIT=5365634b5c127be7eff693669de5c6973df2e575 # 1.19.1
LUA_PLUGIN_COMMIT=bebfd62163b108f697b8da9fff39194c5c8892a6
LUA_SOURCE_COMMIT=9e5bb71db1544913f8005dadc3df8439c00d08b7
OCTAGRAM_COMMIT=57d18b9f58e5284bd891d559f6bdd16cf60341e9
BOOST_VERSION=1.90.0
BOOST_SHA256=49551aff3b22cbc5c5a9ed3dbc92f0e23ea50a0f7325b0d198b705e8ee3fc305
IOS_TARGET=26.0
MACOS_TARGET=14.0

root=$(cd "$(dirname "$0")/.." && pwd)
vendor="$root/Vendor"
src="$vendor/librime"
boost="$vendor/boost_${BOOST_VERSION//./_}"
mkdir -p "$vendor"

if [ $# -eq 0 ]; then
  set -- iphoneos iphonesimulator
fi

# checkout <目录> <仓库> <提交>
checkout() {
  if [ "$(git -C "$1" rev-parse HEAD 2>/dev/null || true)" = "$3" ] && [ -d "$1/.git" ]; then
    return
  fi
  rm -rf "$1"
  git init -q "$1"
  git -C "$1" fetch -q --depth 1 "https://github.com/$2.git" "$3"
  git -C "$1" checkout -q FETCH_HEAD
}

fetch_sources() {
  checkout "$src" rime/librime "$LIBRIME_COMMIT"
  git -C "$src" submodule update -q --init --depth 1 \
    deps/leveldb deps/marisa-trie deps/opencc deps/yaml-cpp
  checkout "$src/plugins/lua" hchunhui/librime-lua "$LUA_PLUGIN_COMMIT"
  checkout "$src/plugins/lua/thirdparty" hchunhui/librime-lua "$LUA_SOURCE_COMMIT"
  checkout "$src/plugins/octagram" lotem/librime-octagram "$OCTAGRAM_COMMIT"

  if [ ! -d "$boost/boost" ]; then
    local archive="$vendor/boost.tar.bz2"
    curl -fsSL -o "$archive" \
      "https://archives.boost.io/release/$BOOST_VERSION/source/boost_${BOOST_VERSION//./_}.tar.bz2"
    echo "$BOOST_SHA256  $archive" | shasum -a 256 -c -
    # librime 只用到 Boost 的头文件。
    tar xjf "$archive" -C "$vendor" "boost_${BOOST_VERSION//./_}/boost"
    rm "$archive"
  fi
}

build_platform() {
  local platform=$1
  local work="$vendor/build/$platform"
  local prefix="$work/prefix"
  local c_flags=""
  mkdir -p "$prefix/lib" "$prefix/include/opencc"

  local common=(
    -G Ninja
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_INSTALL_PREFIX="$prefix"
    -DCMAKE_PREFIX_PATH="$prefix"
    -DCMAKE_OSX_ARCHITECTURES=arm64
    -DCMAKE_OSX_SYSROOT="$(xcrun --sdk "$platform" --show-sdk-path)"
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON
    -DBUILD_SHARED_LIBS=OFF
    # 避免误用 Homebrew 里的 macOS 库。
    -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local"
  )
  if [ "$platform" = macosx ]; then
    common+=(-DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_TARGET")
  else
    # iOS 没有 system()，Lua 需要 LUA_USE_IOS 才能编译。
    c_flags="-DLUA_USE_IOS"
    common+=(
      -DCMAKE_SYSTEM_NAME=iOS
      -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_TARGET"
      -DCMAKE_MACOSX_BUNDLE=OFF
      -DCMAKE_FIND_ROOT_PATH="$prefix"
    )
  fi

  echo "== [$platform] leveldb"
  cmake -S "$src/deps/leveldb" -B "$work/leveldb" "${common[@]}" \
    -DLEVELDB_BUILD_BENCHMARKS=OFF -DLEVELDB_BUILD_TESTS=OFF
  cmake --build "$work/leveldb" --target leveldb
  cmake --install "$work/leveldb"

  echo "== [$platform] marisa-trie"
  cmake -S "$src/deps/marisa-trie" -B "$work/marisa" "${common[@]}" \
    -DBUILD_TESTING=OFF -DENABLE_TOOLS=OFF
  cmake --build "$work/marisa"
  cmake --install "$work/marisa"

  echo "== [$platform] yaml-cpp"
  cmake -S "$src/deps/yaml-cpp" -B "$work/yaml-cpp" "${common[@]}" \
    -DYAML_CPP_BUILD_CONTRIB=OFF -DYAML_CPP_BUILD_TESTS=OFF -DYAML_CPP_BUILD_TOOLS=OFF
  cmake --build "$work/yaml-cpp"
  cmake --install "$work/yaml-cpp"

  # OpenCC 的完整构建要运行自带的词典转换工具，交叉编译时跑不了，所以只编译库本身。
  # 与 librime 共用同一份 marisa，避免合并后符号重复。
  echo "== [$platform] opencc"
  cmake -S "$src/deps/opencc" -B "$work/opencc" "${common[@]}" \
    -DCMAKE_CXX_FLAGS="-I$prefix/include" \
    -DUSE_SYSTEM_MARISA=ON -DLIBMARISA="$prefix/lib/libmarisa.a" \
    -DBUILD_OPENCC_JIEBA_PLUGIN=OFF
  cmake --build "$work/opencc" --target libopencc
  find "$work/opencc" -name libopencc.a -exec cp {} "$prefix/lib/" \;
  cp "$src"/deps/opencc/src/*.hpp "$src"/deps/opencc/src/*.h "$prefix/include/opencc/"
  find "$work/opencc" -name 'Opencc_Export.h' -exec cp {} "$prefix/include/opencc/" \;

  echo "== [$platform] librime"
  env -u RIME_PLUGINS cmake -S "$src" -B "$work/librime" "${common[@]}" \
    -DCMAKE_C_FLAGS="$c_flags" \
    -DBoost_INCLUDE_DIR="$boost" \
    -DBUILD_STATIC=ON -DBUILD_MERGED_PLUGINS=ON -DBUILD_TEST=OFF -DBUILD_TOOLS=OFF \
    -DENABLE_EXTERNAL_PLUGINS=OFF
  cmake --build "$work/librime" --target rime-static

  rm -f "$work/libRime.a"
  xcrun libtool -static -no_warning_for_no_symbols -o "$work/libRime.a" \
    "$work/librime/lib/librime.a" \
    "$prefix/lib/libleveldb.a" "$prefix/lib/libmarisa.a" \
    "$prefix/lib/libopencc.a" "$prefix/lib/libyaml-cpp.a"
  ls -lh "$work/libRime.a"
}

fetch_sources

headers="$vendor/build/headers"
rm -rf "$headers"
mkdir -p "$headers"
cp "$src/src/rime_api.h" "$src/src/rime_levers_api.h" "$headers/"
cat > "$headers/module.modulemap" <<'EOF'
module CRime {
  header "rime_api.h"
  header "rime_levers_api.h"
  link "c++"
  export *
}
EOF

slices=()
for platform in "$@"; do
  build_platform "$platform"
  if [ "$platform" != macosx ]; then
    slices+=(-library "$vendor/build/$platform/libRime.a" -headers "$headers")
  fi
done

if [ ${#slices[@]} -gt 0 ]; then
  mkdir -p "$root/Frameworks"
  rm -rf "$root/Frameworks/Rime.xcframework"
  xcodebuild -create-xcframework "${slices[@]}" -output "$root/Frameworks/Rime.xcframework"
fi
