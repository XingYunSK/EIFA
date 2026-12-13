#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd -P)"
tools_dir="${OMI_LOCAL_TOOLS_DIR:-$HOME/.local/share/omi-tools}"
state="$repo/.local/dev-harness"
tls_dir="$state/hollamuse-tls"
device="${OMI_IOS_DEVICE_ID:-00008120-00062DA01E83C01E}"
command="${1:-up}"
case "$command" in up|status|install) ;; *) echo "Usage: bash $0 {up|status|install}" >&2; exit 2 ;; esac

export PATH="$tools_dir/flutter/bin:$repo/backend/.venv/bin:$HOME/.local/bin:/opt/homebrew/bin:$PATH"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export OMI_LOCAL_STATE_ROOT="$state" OMI_LOCAL_INSTANCE=default
export OMI_ENV_STAGE=local PROVIDER_MODE=real
export OMI_TYPESENSE_RUNTIME=native OMI_TYPESENSE_SERVER_BIN="$tools_dir/typesense-27.1/typesense-server"
export OMI_HARNESS_PORT_OFFSET=0 OMI_HARNESS_BACKEND_PORT=18000 OMI_HARNESS_AUTH_PORT=9099
export OMI_HARNESS_FIRESTORE_PORT=8085
export OMI_DEV_HOST="${OMI_DEV_HOST:-$(ipconfig getifaddr en0 || true)}"
if [[ -z "$OMI_DEV_HOST" ]]; then
  echo "无法获取 Mac 的局域网地址。请连接网络后重试，或提供 OMI_DEV_HOST。" >&2
  exit 1
fi
export OMI_DEV_BIND_HOST="$OMI_DEV_HOST"
export OMI_LOCAL_API_BASE_URL="http://$OMI_DEV_HOST:$OMI_HARNESS_BACKEND_PORT/"
gateway_origin="https://$OMI_DEV_HOST:15475"
export HOLLAMUSE_ORIGIN="${HOLLAMUSE_ORIGIN:-https://www.hollamuse.com}"
export HOLLAMUSE_AUTH_ORIGIN="${HOLLAMUSE_AUTH_ORIGIN:-$HOLLAMUSE_ORIGIN}"
export OMI_LOCAL_STORAGE_BASE_URL="$gateway_origin/omi/_local/storage"
cd "$repo"

if [[ "$command" == status ]]; then
  exec make dev-status
fi

if [[ -z "${HOLLAMUSE_OMI_SERVICE_SECRET:-}" ]]; then
  echo "请为本地 Omi 和 HollaMuse 后端设置相同的 HOLLAMUSE_OMI_SERVICE_SECRET。" >&2
  exit 1
fi
export HOLLAMUSE_OMI_SERVICE_SECRET

probe() {
  curl --noproxy '*' --silent --fail --max-time 4 --output /dev/null "$1"
}

auth_url="http://$OMI_DEV_HOST:$OMI_HARNESS_AUTH_PORT/"
if ! probe "$HOLLAMUSE_AUTH_ORIGIN/api/auth/policy"; then
  echo "HollaMuse 账号后端 ($HOLLAMUSE_AUTH_ORIGIN) 未就绪。" >&2
  exit 1
fi
if ! probe "${OMI_LOCAL_API_BASE_URL}docs" || ! probe "$auth_url"; then
  make dev-up
fi
probe "${OMI_LOCAL_API_BASE_URL}docs"
probe "$auth_url"
printf 'Omi API %s · Firebase Auth %s\n' "$OMI_LOCAL_API_BASE_URL" "$auth_url"

workshop_ready() {
  probe_gateway /api/auth/policy && probe_gateway /omi/docs
}
probe_gateway() {
  curl --noproxy '*' --silent --fail --max-time 4 --cacert "$tls_dir/root.pem" \
    --output /dev/null "$gateway_origin$1"
}
if ! workshop_ready; then
  if ! probe http://localhost:3000/app/discovery; then
    echo "本地工坊前端未在 3000 端口就绪。" >&2
    exit 1
  fi
  mkdir -p "$tls_dir"
  (
    umask 077
    if [[ ! -s "$tls_dir/root.pem" && ! -e "$tls_dir/root.key" ]]; then
      openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj '/CN=HollaMuse Local Development' \
        -keyout "$tls_dir/root.key" -out "$tls_dir/root.pem"
    fi
    leaf="$tls_dir/$OMI_DEV_HOST"
    mkdir -p "$leaf"
    if [[ ! -s "$leaf/server.key" || ! -s "$leaf/server.pem" ]] ||
      ! openssl x509 -checkend 86400 -noout -in "$leaf/server.pem" >/dev/null; then
      openssl req -new -newkey rsa:2048 -nodes -subj "/CN=$OMI_DEV_HOST" \
        -keyout "$leaf/server.key" -out "$leaf/server.csr"
      openssl x509 -req -days 30 -in "$leaf/server.csr" -CA "$tls_dir/root.pem" -CAkey "$tls_dir/root.key" \
        -CAcreateserial -out "$leaf/server.pem" \
        -extfile <(printf 'subjectAltName=IP:%s\nextendedKeyUsage=serverAuth\n' "$OMI_DEV_HOST")
    fi
    nohup node - "$leaf" "$OMI_DEV_HOST" "$OMI_HARNESS_BACKEND_PORT" > "$leaf/proxy.log" 2>&1 <<'NODE' &
const fs = require('node:fs');
const http = require('node:http');
const https = require('node:https');
const [directory, address, omiPort] = process.argv.slice(2);
const tls = {
  key: fs.readFileSync(directory + '/server.key'),
  cert: fs.readFileSync(directory + '/server.pem'),
};
function upstreamOptions(request) {
  const url = new URL(request.url, 'https://localhost');
  const omi = url.pathname.startsWith('/omi/');
  const api = url.pathname.startsWith('/api/');
  const path = url.pathname === '/omi/auth/session'
    ? '/v1/auth/session' : omi ? url.pathname.slice('/omi'.length) : url.pathname;
  return {
    hostname: omi ? address : '127.0.0.1',
    port: omi ? omiPort : api ? 9000 : 3000,
    path: path + url.search,
    method: request.method,
    headers: {
      ...request.headers,
      'x-forwarded-proto': 'https',
      'x-forwarded-for': request.socket.remoteAddress,
      'x-forwarded-host': request.headers.host,
    },
  };
}

const server = https.createServer(tls, (request, response) => {
  const path = new URL(request.url, 'https://localhost').pathname;
  if (path.startsWith('/api/auth/internal/')) return response.writeHead(404).end();
  const upstream = http.request(upstreamOptions(request), (result) => {
    response.writeHead(result.statusCode, result.headers);
    result.pipe(response);
  });
  upstream.on('error', () => response.writeHead(502).end());
  request.pipe(upstream);
});
server.on('upgrade', (request, socket, head) => {
  if (!new URL(request.url, 'https://localhost').pathname.startsWith('/omi/')) {
    socket.end('HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
    return;
  }
  const upstream = http.request(upstreamOptions(request));
  socket.on('error', () => upstream.destroy());
  socket.on('close', () => upstream.destroy());
  upstream.on('upgrade', (result, upstreamSocket, upstreamHead) => {
    upstreamSocket.on('error', () => socket.destroy());
    upstreamSocket.on('close', () => socket.destroy());
    const headers = [];
    for (let i = 0; i < result.rawHeaders.length; i += 2) {
      headers.push(result.rawHeaders[i] + ': ' + result.rawHeaders[i + 1]);
    }
    socket.write('HTTP/1.1 101 Switching Protocols\r\n' + headers.join('\r\n') + '\r\n\r\n');
    if (upstreamHead.length) socket.write(upstreamHead);
    if (head.length) upstreamSocket.write(head);
    socket.pipe(upstreamSocket).pipe(socket);
  });
  upstream.on('response', (result) => {
    result.resume();
    socket.end('HTTP/1.1 ' + result.statusCode + ' ' + result.statusMessage + '\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
  });
  upstream.on('error', () => socket.destroy());
  upstream.end();
});
server.listen(15475, address);
NODE
  )
  for attempt in {1..5}; do
    if workshop_ready; then break; fi
    sleep 1
  done
  if ! workshop_ready; then
    echo "本地工坊不可达，请查看 $tls_dir/$OMI_DEV_HOST/proxy.log。" >&2
    exit 1
  fi
fi
printf 'HollaMuse 本地网关 %s\n' "$gateway_origin"
[[ "$command" == install ]] || exit 0

export OMI_APP_PROFILE=local_dev
export OMI_LOCAL_PODS_DIR="$tools_dir/manual-pods"
export OMI_LOCAL_FIREBASE_DIR="$OMI_LOCAL_PODS_DIR/firebase-ios-sdk-CocoaPods-11.10.0"
export OMI_LOCAL_FIREBASE_INTEROP_DIR="$OMI_LOCAL_PODS_DIR/firebase-ios-sdk-CocoaPods-11.15.0"
cd "$repo/app"
bash scripts/validate_mobile_build_config.sh --flavor dev --profile local_dev

defines=()
add_define() {
  defines+=("$(printf '%s' "$1" | base64 | tr -d '\n')")
}
add_define "OMI_APP_PROFILE=local_dev"
add_define "OMI_API_BASE_URL=$gateway_origin/omi/"
add_define "OMI_FIREBASE_AUTH_EMULATOR_HOST=$OMI_DEV_HOST"
add_define "OMI_FIREBASE_AUTH_EMULATOR_PORT=$OMI_HARNESS_AUTH_PORT"
add_define "HOLLAMUSE_ORIGIN=${HOLLAMUSE_ORIGIN:-https://www.hollamuse.com}"
add_define "HOLLAMUSE_LOCAL_WEB_ORIGIN=http://localhost:3000"
add_define "HOLLAMUSE_LOCAL_CA_PEM=$(base64 < "$tls_dir/root.pem" | tr -d '\n')"
add_define "OMI_GIT_SHA=$(git rev-parse HEAD)"
add_define "OMI_GIT_DIRTY=$(if [[ -n "$(git status --porcelain)" ]]; then echo true; else echo false; fi)"
add_define "FLUTTER_APP_FLAVOR=dev"
dart_defines="$(IFS=,; echo "${defines[*]}")"
bundle_id=com.friend-app-with-wearable.ios12-192
log="$state/default/logs/hollamuse-ios-build.log"
derived="${OMI_IOS_DERIVED_DATA:-$state/ios-build}"

cd ios
echo "正在构建 Hollamuse Dev，日志 $log"
if ! xcodebuild -allowProvisioningUpdates -workspace Runner.xcworkspace -scheme dev -derivedDataPath "$derived" \
  -configuration Debug-dev -destination generic/platform=iOS \
  FLUTTER_BUILD_MODE=profile "APP_BUNDLE_IDENTIFIER=$bundle_id" "DART_DEFINES=$dart_defines" \
  build > "$log" 2>&1; then
  tail -45 "$log" >&2
  exit 1
fi
app_path="$derived/Build/Products/Debug-dev-iphoneos/Runner.app"
if [[ -z "$app_path" || "$( /usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app_path/Info.plist")" != "$bundle_id" ]]; then
  echo "无法确认本次构建的安装包，详见 $log。" >&2
  exit 1
fi
xcrun devicectl device install app --device "$device" "$app_path"
xcrun devicectl device process launch --device "$device" "$bundle_id"
