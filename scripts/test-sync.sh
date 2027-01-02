#!/bin/bash
# 启动临时 WebDAV 服务并运行同步模块测试。
# 用法：scripts/test-sync.sh [apache|wsgidav|rime]
# rime 使用环境变量 RIME_WEBDAV 指向的 rhyme-webdav 仓库，需要安装 Go。
set -euo pipefail

server=${1:-apache}
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
mkdir -p "$work/data"

cleanup() {
  [ -n "${pid:-}" ] && kill "$pid" 2>/dev/null && wait "$pid" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

# Apache 退出时会向整个进程组发 TERM，必须让服务运行在独立进程组里。
set -m
case "$server" in
  apache)
    modules=/usr/libexec/apache2
    htpasswd -bc "$work/users" test test 2>/dev/null
    cat > "$work/httpd.conf" <<EOF
ServerName localhost
Listen 127.0.0.1:$port
PidFile "$work/httpd.pid"
ErrorLog "$work/error.log"
LoadModule mpm_prefork_module $modules/mod_mpm_prefork.so
LoadModule unixd_module $modules/mod_unixd.so
LoadModule authn_core_module $modules/mod_authn_core.so
LoadModule authn_file_module $modules/mod_authn_file.so
LoadModule authz_core_module $modules/mod_authz_core.so
LoadModule authz_user_module $modules/mod_authz_user.so
LoadModule auth_basic_module $modules/mod_auth_basic.so
LoadModule dav_module $modules/mod_dav.so
LoadModule dav_fs_module $modules/mod_dav_fs.so
DocumentRoot "$work/data"
DavLockDB "$work/lock"
<Directory "$work/data">
  Dav On
  AuthType Basic
  AuthName test
  AuthUserFile "$work/users"
  Require valid-user
</Directory>
EOF
    /usr/sbin/httpd -f "$work/httpd.conf" -DFOREGROUND &
    ;;
  wsgidav)
    cat > "$work/wsgidav.yaml" <<EOF
host: 127.0.0.1
port: $port
provider_mapping:
  "/": "$work/data"
simple_dc:
  user_mapping:
    "*":
      "test":
        password: "test"
EOF
    uvx --from wsgidav --with cheroot wsgidav --config "$work/wsgidav.yaml" > "$work/error.log" 2>&1 &
    ;;
  rime)
    (cd "${RIME_WEBDAV:?需要设置为 rhyme-webdav 仓库的路径}" && go build -o "$work/server" ./cmd/server)
    password=test-only
    DATA_DIR="$work/data" LISTEN_ADDR="127.0.0.1:$port" DAV_USERNAME=test DAV_PASSWORD=$password "$work/server" > "$work/error.log" 2>&1 &
    export WEBDAV_WAITS=1
    ;;
  *)
    echo "未知服务：$server" >&2
    exit 2
    ;;
esac
pid=$!
set +m
export WEBDAV_PASSWORD=${password:-test}

for _ in $(seq 1 60); do
  code=$(curl -s -o /dev/null -w '%{http_code}' -u "test:$WEBDAV_PASSWORD" -X PROPFIND -H 'Depth: 0' "http://127.0.0.1:$port/" || true)
  [ "$code" = 207 ] && break
  sleep 0.5
done
if [ "$code" != 207 ]; then
  echo "WebDAV 服务没有启动（状态 $code）" >&2
  cat "$work/error.log" >&2 || true
  exit 1
fi

args=()
# 只装了命令行工具时，Swift Testing 不在默认搜索路径里。
frameworks=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
if [ "$(xcode-select -p)" = /Library/Developer/CommandLineTools ]; then
  # 其中的 _Testing_Foundation 缺少模块文件，需要关闭自动叠加导入。
  args=(-Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays
        -Xswiftc -F -Xswiftc "$frameworks" -Xlinker -F -Xlinker "$frameworks"
        -Xlinker -rpath -Xlinker "$frameworks"
        -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/usr/lib)
fi
WEBDAV_URL="http://127.0.0.1:$port/" swift test --package-path "$root/Packages/RimeSync" ${args[@]+"${args[@]}"}
