#!/usr/bin/env bash
# NeoPanel node / relay installer.
#
#   bash <(curl -fsSL https://PANEL/install.sh) node  --panel https://PANEL --code CODE --core xray|xray-neo|singbox|sing-box-neo [--domain example.com] [--replace-xrayr]
#   bash <(curl -fsSL https://PANEL/install.sh) relay --panel https://PANEL --code CODE
#   bash <(curl -fsSL https://PANEL/install.sh) uninstall [--cores]
#
#   --code CODE        one-time install code from the panel ("Lệnh cài": valid once, for 1 hour). The script trades it
#                      at PANEL/api/agent/enroll for the agent token, which only goes into /etc/neonode/env (0600).
#   --token TOKEN      the agent token itself, for a manual / emergency install ("Đổi token" on the panel shows it once).
#                      Exactly one of --code / --token.
#   --core-version V   "pinned" (default): Xray / sing-box / realm exactly as in scripts/core-versions.env (the panel
#                      embeds it into the install.sh it serves), release files checked against their SHA-256;
#                      "latest": the newest GitHub releases, WITHOUT a checksum.
#   --core xray-neo    Xray with the per-plan speed limit (24.1): the official Xray is installed as usual and kept as
#                      /usr/local/bin/xray.official, then the panel's /download/xray-neo-linux-<arch> is checked against
#                      XRAY_NEO_SHA256_* and put in place. The panel shows the node as "Core NeoPanel ✓".
#   --core sing-box-neo  sing-box with per-user traffic, device / speed limits and hot user changes (25.1): the official
#                      sing-box is installed as usual and kept as /usr/bin/sing-box.official, then the panel's
#                      /download/sing-box-neo-linux-<arch> is checked against SINGBOX_NEO_SHA256_* and put in place, with
#                      its local API set up in /etc/neonode/sing-box-neo.env (systemd drop-in). The config file stays the
#                      official one. The panel shows the node as "Core NeoPanel ✓" once agent 0.8.0 reports.
#   --interval N       agent poll interval in seconds (default 60)
#   --replace-xrayr    (26.3) the box still runs XrayR / V2bX for a V2Board / Xboard panel (the panel adds this flag to
#                      the command of an imported node): stop and disable their systemd units and Docker containers
#                      before the cores are installed, so the ports are free. Their files and configs are kept; what
#                      was stopped is written to /etc/neonode/replaced-xrayr and the way back is printed.
#   uninstall --cores  also remove Xray / sing-box installed by this script
#
# Run without arguments in a terminal, it asks for node / relay, panel address, install code and core.
# It also installs the `neo` command (menu: status, restart, logs, update, uninstall — `neo help`).
#
# GitHub build (scripts/release-neonode.sh → github.com/AZZ-vopp/neonode): the same script with the marker below set,
#   bash <(curl -fsSL https://raw.githubusercontent.com/AZZ-vopp/neonode/main/install.sh)
# downloads the agent from that repo's latest release (checked against its SHA256SUMS) instead of PANEL/download/.
# xray-neo / sing-box-neo still come from the panel.
set -euo pipefail

RED='\033[31m'; GREEN='\033[32m'; YELLOW='\033[33m'; NC='\033[0m'
info() { echo -e "${GREEN}[+]${NC} $*"; }
warn() { echo -e "${YELLOW}[!]${NC} $*"; }
die()  { echo -e "${RED}[x]${NC} $*" >&2; exit 1; }

MODE="${1:-}"; shift || true
PANEL=""; TOKEN=""; CODE=""; CORE="xray"; DOMAIN=""; INTERVAL=60; CORE_VERSION="pinned"; CORES=0; REPLACE_XRAYR=0
parse_opts() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --panel) PANEL="${2%/}"; shift 2 ;;
      --token) TOKEN="$2"; shift 2 ;;
      --code) CODE="$2"; shift 2 ;;
      --core) CORE="$2"; shift 2 ;;
      --domain) DOMAIN="$2"; shift 2 ;;
      --interval) INTERVAL="$2"; shift 2 ;;
      --core-version) CORE_VERSION="$2"; shift 2 ;;
      --cores) CORES=1; shift ;;
      --replace-xrayr) REPLACE_XRAYR=1; shift ;;
      *) die "unknown option: $1" ;;
    esac
  done
}
parse_opts "$@"

# Pinned core versions + SHA-256 (scripts/core-versions.env). The panel replaces the next line with that file.
# --- pinned core versions (scripts/core-versions.env) ---
XRAY_VERSION=26.11.9
XRAY_SHA256_AMD64=b651f7e1d9966ee2c1b1ee1bf8b52c72771824d3065dce96bbc8bcc19ed95f82
XRAY_SHA256_ARM64=64ed6858982a7f5eb85d88b811089063bd4f17561f4c8f44e0f1dc8e6f6430be
XRAY_NEO_VERSION=26.11.9-neo1
XRAY_NEO_SHA256_AMD64=86fe7d6fa5db43528f6b17d9befec34414b515e096a3f18571bcf1693dc9b8cb
XRAY_NEO_SHA256_ARM64=3c2cddbea2fe17badb8c317848a477f9dace68f5096397c224b4502a13c88a7f
SINGBOX_VERSION=1.14.7
SINGBOX_SHA256_AMD64=f75e976ec0159c7d4734708d66247303a3f5c923614aa37c5764bfd82e57b97a
SINGBOX_SHA256_ARM64=281d1ac13395622b14c79db146403fdae6d16b1eb7ac421dfbc29e55a6e0d54a
SINGBOX_NEO_VERSION=1.14.7-neo2
SINGBOX_NEO_SHA256_AMD64=cc05642d6b007bd6d58e55b9eddfab7df1ea3e3dac1f425b961864c3d924866b
SINGBOX_NEO_SHA256_ARM64=bc5eecda0d84ca46bb7c8efabdf5a130000b3d393e182831080a53afa9a2e6db
REALM_VERSION=2.9.6
REALM_SHA256_AMD64=b9efc8ccbab5c9f0602ab5ba0a2e00311e7b773944533a8373c00811fb6a1a6b
REALM_SHA256_ARM64=4b6c059df67a3161369df3133e5ea9e4bd266185c634ccc8990cd5bb8d271786
CORE_VERSIONS_EMBEDDED=1
if [[ "${CORE_VERSIONS_EMBEDDED:-0}" != 1 ]]; then
  _cv="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)/core-versions.env"
  # shellcheck disable=SC1090
  if [[ -r "$_cv" ]]; then . "$_cv"; fi
fi
# GitHub build only: scripts/release-neonode.sh puts NEONODE_RELEASE_BASE / NEONODE_INSTALLER in place of the next line.
: "${NEONODE_RELEASE_BASE:=https://github.com/AZZ-vopp/neonode/releases/latest/download}"
: "${NEONODE_INSTALLER:=https://raw.githubusercontent.com/AZZ-vopp/neonode/main/install.sh}"
RELEASE_BASE="${NEONODE_RELEASE_BASE:-}"
INSTALLER="${NEONODE_INSTALLER:-}"

[[ $EUID -eq 0 ]] || die "Hãy chạy bằng root (sudo -i)."
command -v systemctl >/dev/null || die "Cần hệ điều hành dùng systemd."

# ask VAR "question" [default] — read from the terminal even under `bash <(curl …)`
ask() {
  local v=""
  read -r -p "$2" v </dev/tty || true
  printf -v "$1" '%s' "${v:-${3:-}}"
}

# No arguments in a terminal: ask. The whole command from the panel's "Lệnh cài" can be pasted in one go.
interactive() {
  local line c
  echo
  echo "  NeoPanel node — cài đặt"
  echo "  Dán nguyên lệnh cài lấy từ panel (nút \"Lệnh cài\" ở node / relay),"
  echo "  hoặc bấm Enter để nhập từng mục."
  echo
  ask line "Lệnh cài: "
  if [[ "$line" == *--code* || "$line" == *--token* ]]; then
    line="${line#*install.sh)}"           # drop "bash <(curl -fsSL https://PANEL/install.sh)"
    local -a words; read -r -a words <<<"$line"
    [[ ${#words[@]} -gt 0 ]] || die "Không đọc được lệnh cài."
    MODE="${words[0]}"; parse_opts "${words[@]:1}"
    return
  fi
  echo "  1) Node VPN    2) Relay (chuyển tiếp)    3) Gỡ cài đặt"
  ask c "Chọn [1]: " 1
  case "$c" in
    1) MODE=node ;; 2) MODE=relay ;;
    3) MODE=uninstall
       ask c "Gỡ luôn Xray / sing-box? [y/N]: " n
       if [[ "$c" == [yY]* ]]; then CORES=1; fi
       return ;;
    *) die "Chọn 1, 2 hoặc 3." ;;
  esac
  ask PANEL "Địa chỉ panel (https://…): "; PANEL="${PANEL%/}"
  echo "  Mã cài: phần sau --code trong \"Lệnh cài\" trên panel (dùng 1 lần, trong 1 giờ)."
  ask CODE "Mã cài: "
  if [[ "$MODE" == node ]]; then
    echo "  Core: 1) xray   2) xray-neo   3) singbox   4) sing-box-neo   (chọn đúng core đã đặt cho node trên panel)"
    ask c "Chọn [1]: " 1
    case "$c" in 1) CORE=xray ;; 2) CORE=xray-neo ;; 3) CORE=singbox ;; 4) CORE=sing-box-neo ;; *) die "Chọn 1–4." ;; esac
    ask DOMAIN "Tên miền của node cho chứng chỉ (bỏ trống = chứng chỉ tự ký): "
  fi
}
if [[ -z "$MODE" && -t 0 ]]; then interactive; fi

case "$(uname -m)" in
  x86_64|amd64) ARCH=amd64; RARCH=x86_64 ;;
  aarch64|arm64) ARCH=arm64; RARCH=aarch64 ;;
  *) die "Kiến trúc $(uname -m) chưa hỗ trợ" ;;
esac

install_pkgs() {
  local pkgs="curl tar openssl ca-certificates ${EXTRA_PKGS:-}"
  if command -v apt-get >/dev/null; then
    DEBIAN_FRONTEND=noninteractive apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $pkgs >/dev/null
  elif command -v dnf >/dev/null; then dnf install -y -q $pkgs
  elif command -v yum >/dev/null; then yum install -y -q $pkgs
  elif command -v apk >/dev/null; then apk add -q $pkgs bash
  fi
}

tune_kernel() {
  cat >/etc/sysctl.d/99-neonode.conf <<'EOF'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_fastopen = 3
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
fs.file-max = 1048576
EOF
  sysctl --system >/dev/null 2>&1 || true
}

# --code: trade the one-time install code for the agent token (it is never printed).
enroll() {
  [[ -n "$CODE" ]] || return 0
  [[ "$CODE" =~ ^[A-Za-z0-9_-]{16,128}$ ]] || die "Mã cài không đúng dạng — sao chép lại lệnh cài từ panel."
  info "Đổi mã cài (dùng 1 lần) lấy token agent…"
  local out status
  # no --retry: a code works once; the body comes from stdin so the code is not in `ps` either
  out="$(printf '{"code":"%s"}' "$CODE" | curl -sS -m 30 -H 'Content-Type: application/json' --data @- \
    -w $'\n%{http_code}' "$PANEL/api/agent/enroll")" || die "Không kết nối được panel $PANEL"
  status="${out##*$'\n'}"; out="${out%$'\n'*}"
  case "$status" in
    200) ;;
    429) die "Thử mã sai quá nhiều lần từ máy này — đợi 15 phút rồi dùng lệnh cài mới tạo trên panel." ;;
    4??) die "Mã cài không hợp lệ, đã dùng hoặc đã hết hạn (mỗi mã chỉ dùng được 1 lần, trong 1 giờ). Bấm \"Lệnh cài\" trên panel để lấy lệnh mới." ;;
    *) die "Panel trả lỗi HTTP $status khi đổi mã cài." ;;
  esac
  TOKEN="$(printf '%s' "$out" | sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([A-Za-z0-9_-]*\)".*/\1/p')"
  [[ -n "$TOKEN" ]] || die "Panel không trả token cho mã cài này."
}

# get_release_agent OUT — the agent of the GitHub release, checked against the release's SHA256SUMS and dry-run
get_release_agent() {
  local out="$1" sums want got v
  sums="$(curl -fsSL --retry 3 "$RELEASE_BASE/SHA256SUMS")" || die "Không tải được $RELEASE_BASE/SHA256SUMS"
  want="$(printf '%s\n' "$sums" | awk -v f="neonode-linux-$ARCH" '$2 == f || $2 == "*" f {print $1}')"
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || die "SHA256SUMS của bản phát hành không có neonode-linux-$ARCH."
  curl -fsSL --retry 3 "$RELEASE_BASE/neonode-linux-$ARCH" -o "$out" || die "Không tải được $RELEASE_BASE/neonode-linux-$ARCH"
  got="$(sha256_of "$out")"
  [[ "$got" == "$want" ]] || { rm -f "$out"; die "SHA-256 của neonode-linux-$ARCH không khớp SHA256SUMS (cần $want, tải về $got) — dừng."; }
  chmod 755 "$out"
  v="$("$out" --version 2>/dev/null || true)"
  [[ "$v" == "neonode "* ]] || { rm -f "$out"; die "File tải về không chạy được trên máy này."; }
  info "Đã kiểm SHA-256: $v"
}

install_agent() {
  if [[ -n "$RELEASE_BASE" ]]; then
    info "Tải neonode agent ($ARCH) từ GitHub Releases…"
    get_release_agent /usr/local/bin/neonode.new
  else
    info "Tải neonode agent ($ARCH) từ panel…"
    curl -fsSL "$PANEL/download/neonode-linux-$ARCH" -o /usr/local/bin/neonode.new \
      || die "Không tải được $PANEL/download/neonode-linux-$ARCH — admin cần đặt file build vào thư mục dist/ của panel."
  fi
  chmod +x /usr/local/bin/neonode.new && mv -f /usr/local/bin/neonode.new /usr/local/bin/neonode
  mkdir -p /etc/neonode
  # the token goes only into this file (0600), never onto the screen
  ( umask 077
    cat >/etc/neonode/env <<EOF
NEONODE_PANEL=$PANEL
NEONODE_TOKEN=$TOKEN
EOF
  )
  chmod 600 /etc/neonode/env
  cat >/etc/systemd/system/neonode.service <<EOF
[Unit]
Description=NeoPanel agent
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/neonode/env
ExecStart=/usr/local/bin/neonode --interval $INTERVAL
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
}

make_cert() {
  [[ -s /etc/neonode/cert.pem ]] && return
  local cn="${DOMAIN:-neonode.local}"
  if [[ -n "$DOMAIN" ]]; then
    info "Xin chứng chỉ Let's Encrypt cho $DOMAIN (cần trỏ DNS về VPS và mở cổng 80)…"
    if [[ ! -x ~/.acme.sh/acme.sh ]]; then curl -fsSL https://get.acme.sh | sh -s email="admin@$DOMAIN" >/dev/null; fi
    if ~/.acme.sh/acme.sh --issue --standalone -d "$DOMAIN" --server letsencrypt >/dev/null 2>&1 || \
       ~/.acme.sh/acme.sh --list | grep -q "$DOMAIN"; then
      ~/.acme.sh/acme.sh --install-cert -d "$DOMAIN" --fullchain-file /etc/neonode/cert.pem \
        --key-file /etc/neonode/key.pem --reloadcmd "$CERT_PERMS; systemctl restart xray sing-box 2>/dev/null || true" >/dev/null
      return
    fi
    warn "Không xin được chứng chỉ, dùng chứng chỉ tự ký (bật 'Cert tự ký' cho node trên panel)."
  fi
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
    -keyout /etc/neonode/key.pem -out /etc/neonode/cert.pem -subj "/CN=$cn" >/dev/null 2>&1
  chmod 600 /etc/neonode/key.pem
}

# The cores run as their own users "xray" / "sing-box" (as the official installers set them up); they must be able
# to read our certificate. Also run after every Let's Encrypt renewal (acme.sh rewrites the files).
# 37.0: one group "neonode-tls" holds both core users — before 0.10 the key went to the last core user found, so a
# machine with both cores left Xray unable to read it. The agent keeps this right on every poll as well.
CERT_PERMS='getent group neonode-tls >/dev/null 2>&1 || groupadd -r neonode-tls 2>/dev/null || addgroup --system neonode-tls >/dev/null 2>&1; for u in xray sing-box; do id "$u" >/dev/null 2>&1 && usermod -aG neonode-tls "$u" 2>/dev/null; done; if getent group neonode-tls >/dev/null 2>&1; then chgrp neonode-tls /etc/neonode/key.pem /etc/neonode/cert.pem; chmod 640 /etc/neonode/key.pem; chmod 644 /etc/neonode/cert.pem; fi'

sha256_of() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1
  else openssl dgst -sha256 -r "$1" | cut -d' ' -f1; fi
}

# fetch URL SHA256 OUT — download a release file; stop when its SHA-256 is not the pinned one ("" = latest, unchecked)
fetch() {
  local url="$1" want="$2" out="$3" got
  curl -fsSL --retry 3 -o "$out" "$url" || die "Không tải được $url"
  [[ -n "$want" ]] || return 0
  got="$(sha256_of "$out")"
  [[ "$got" == "$want" ]] || die "SHA-256 của $(basename "$url") không khớp bản đã ghim (cần $want, tải về $got) — dừng cài."
}

# latest_tag owner/repo → version of the newest release (without the leading v)
latest_tag() {
  local u
  u="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/$1/releases/latest")" \
    || die "Không đọc được bản mới nhất của $1"
  u="${u##*/tag/}"; echo "${u#v}"
}

# core_version XRAY|SINGBOX|REALM owner/repo → sets <NAME>_VERSION and the SHA-256 to check (<NAME>_SUM) for $ARCH
core_version() {
  local name="$1" repo="$2" v s
  if [[ "$CORE_VERSION" == latest ]]; then
    v="$(latest_tag "$repo")"; s=""
    warn "--core-version latest: $repo $v, KHÔNG kiểm SHA-256 (chưa qua lab)."
  else
    v="$(eval "echo \${${name}_VERSION:-}")"
    s="$(eval "echo \${${name}_SHA256_${ARCH^^}:-}")"
    [[ -n "$v" && -n "$s" ]] || die "Thiếu phiên bản / SHA-256 ghim cho $repo (core-versions.env) — tải lại install.sh từ panel."
  fi
  eval "${name}_VERSION=\$v; ${name}_SUM=\$s"
}

# core_user NAME DESCRIPTION — a system user without login for a core, like the official packages create
core_user() {
  id -u "$1" >/dev/null 2>&1 && return 0
  if command -v systemd-sysusers >/dev/null; then
    echo "u $1 - \"$2\" /var/empty" | systemd-sysusers - >/dev/null 2>&1 || true
  fi
  id -u "$1" >/dev/null 2>&1 || useradd --system --no-create-home --home-dir /var/empty --shell /usr/sbin/nologin "$1" \
    || die "Không tạo được user $1"
}

install_xray() {
  core_version XRAY XTLS/Xray-core
  info "Cài Xray-core $XRAY_VERSION (file phát hành chính thức XTLS${XRAY_SUM:+, đã kiểm SHA-256})…"
  local asset tmp
  [[ "$ARCH" == amd64 ]] && asset=Xray-linux-64.zip || asset=Xray-linux-arm64-v8a.zip
  tmp="$(mktemp -d)"
  fetch "https://github.com/XTLS/Xray-core/releases/download/v$XRAY_VERSION/$asset" "$XRAY_SUM" "$tmp/xray.zip"
  unzip -q -o "$tmp/xray.zip" xray geoip.dat geosite.dat -d "$tmp/x" || die "Giải nén $asset thất bại"
  core_user xray Xray
  # same layout as the official Xray-install script (the agent writes /usr/local/etc/xray/config.json)
  install -m 755 -o 0 -g 0 "$tmp/x/xray" /usr/local/bin/xray.new && mv -f /usr/local/bin/xray.new /usr/local/bin/xray
  install -d -m 755 /usr/local/share/xray
  install -m 644 "$tmp/x/geoip.dat" "$tmp/x/geosite.dat" /usr/local/share/xray/
  rm -rf "$tmp"
  install -d -m 750 -o 0 -g xray /usr/local/etc/xray
  if [[ ! -s /usr/local/etc/xray/config.json ]]; then
    echo '{}' >/usr/local/etc/xray/config.json; chgrp xray /usr/local/etc/xray/config.json; chmod 640 /usr/local/etc/xray/config.json
  fi
  install -d -m 700 -o xray -g xray /var/log/xray
  cat >/etc/systemd/system/xray.service <<'EOF'
[Unit]
Description=Xray Service
Documentation=https://xtls.github.io/
After=network.target nss-lookup.target

[Service]
User=xray
Group=xray
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
NoNewPrivileges=yes
UMask=0077
ExecStart=/usr/local/bin/xray run -config /usr/local/etc/xray/config.json
Restart=on-failure
RestartPreventExitStatus=23
LimitNPROC=10000
LimitNOFILE=1000000
RuntimeDirectory=xray
RuntimeDirectoryMode=0755

[Install]
WantedBy=multi-user.target
EOF
  eval "$CERT_PERMS"
  systemctl daemon-reload
  systemctl enable xray >/dev/null 2>&1 || true
  if systemctl is-active -q xray; then systemctl restart xray; fi   # a re-install runs the new binary
}

# 24.1: the patched Xray (per-user speed limit) from the panel, over the official one installed just before
install_xray_neo() {
  local want="" tmp
  if [[ "$CORE_VERSION" == latest ]]; then
    warn "--core-version latest: xray-neo của panel KHÔNG kiểm SHA-256 (và có thể khác bản Xray chính thức mới nhất)."
  else
    want="$(eval "echo \${XRAY_NEO_SHA256_${ARCH^^}:-}")"
    [[ -n "$want" ]] || die "Thiếu SHA-256 ghim của xray-neo (core-versions.env) — tải lại install.sh từ panel."
  fi
  info "Cài xray-neo ${XRAY_NEO_VERSION:-} (Xray có giới hạn tốc độ theo khách) từ panel…"
  tmp="$(mktemp -d /usr/local/bin/.neonode-dl.XXXXXX)"   # not /tmp: often noexec, and the file is run once to check it
  curl -fsSL "$PANEL/download/xray-neo-linux-$ARCH" -o "$tmp/xray-neo" \
    || die "Không tải được $PANEL/download/xray-neo-linux-$ARCH — admin cần build xray-neo vào dist/ (scripts/build-dist.sh)."
  if [[ -n "$want" ]]; then
    local got; got="$(sha256_of "$tmp/xray-neo")"
    [[ "$got" == "$want" ]] || die "SHA-256 của xray-neo-linux-$ARCH không khớp bản đã ghim (cần $want, tải về $got) — dừng cài."
  fi
  chmod 755 "$tmp/xray-neo"
  "$tmp/xray-neo" version 2>/dev/null | head -1 | grep -q neo || die "File tải về không phải xray-neo."
  install -m 755 -o 0 -g 0 /usr/local/bin/xray /usr/local/bin/xray.official
  install -m 755 -o 0 -g 0 "$tmp/xray-neo" /usr/local/bin/xray.new && mv -f /usr/local/bin/xray.new /usr/local/bin/xray
  rm -rf "$tmp"
  if systemctl is-active -q xray; then systemctl restart xray; fi
}

# 25.1: environment of sing-box-neo's local API — exactly what agent 0.8.0 writes (neo_setup), so it keeps it as is
neo_env() {
  local secret
  secret="$(grep -s '^NEO_API_SECRET=' /etc/neonode/sing-box-neo.env | cut -d= -f2)"
  [[ ${#secret} -ge 32 ]] || secret="$(od -An -tx1 -N24 /dev/urandom | tr -d ' \n')"
  install -d -m 755 /etc/neonode /etc/systemd/system/sing-box.service.d
  ( umask 077
    printf '# sing-box-neo (managed by neonode): local API for per-user traffic / speed / devices / users\nNEO_API=127.0.0.1:9096\nNEO_API_SECRET=%s\nNEO_STATE=/etc/neonode/neo-state.json\n' "$secret" \
      >/etc/neonode/sing-box-neo.env )
  if [[ ! -s /etc/neonode/neo-state.json ]]; then
    echo '{"speeds":{},"blocks":{}}' >/etc/neonode/neo-state.json
    if getent group sing-box >/dev/null; then chgrp sing-box /etc/neonode/neo-state.json; chmod 640 /etc/neonode/neo-state.json
    else chmod 600 /etc/neonode/neo-state.json; fi
  fi
  printf '# sing-box-neo (managed by neonode)\n[Service]\nEnvironmentFile=-/etc/neonode/sing-box-neo.env\n' \
    >/etc/systemd/system/sing-box.service.d/neo.conf
  systemctl daemon-reload
}

# 25.1: the patched sing-box from the panel, over the official one installed just before
install_singbox_neo() {
  local want="" tmp
  if [[ "$CORE_VERSION" == latest ]]; then
    warn "--core-version latest: sing-box-neo của panel KHÔNG kiểm SHA-256 (và có thể khác bản sing-box chính thức mới nhất)."
  else
    want="$(eval "echo \${SINGBOX_NEO_SHA256_${ARCH^^}:-}")"
    [[ -n "$want" ]] || die "Thiếu SHA-256 ghim của sing-box-neo (core-versions.env) — tải lại install.sh từ panel."
  fi
  info "Cài sing-box-neo ${SINGBOX_NEO_VERSION:-} (đếm GB theo khách, giới hạn thiết bị / tốc độ, đổi khách không restart) từ panel…"
  tmp="$(mktemp -d /usr/local/bin/.neonode-dl.XXXXXX)"   # not /tmp: often noexec, and the file is run once to check it
  curl -fsSL "$PANEL/download/sing-box-neo-linux-$ARCH" -o "$tmp/sing-box-neo" \
    || die "Không tải được $PANEL/download/sing-box-neo-linux-$ARCH — admin cần build sing-box-neo vào dist/ (scripts/build-dist.sh hoặc ảnh Docker)."
  if [[ -n "$want" ]]; then
    local got; got="$(sha256_of "$tmp/sing-box-neo")"
    [[ "$got" == "$want" ]] || die "SHA-256 của sing-box-neo-linux-$ARCH không khớp bản đã ghim (cần $want, tải về $got) — dừng cài."
  fi
  chmod 755 "$tmp/sing-box-neo"
  "$tmp/sing-box-neo" version 2>/dev/null | head -1 | grep -q neo || die "File tải về không phải sing-box-neo."
  "$tmp/sing-box-neo" check -c /etc/sing-box/config.json >/dev/null 2>&1 || die "sing-box-neo không nhận config hiện tại (/etc/sing-box/config.json)."
  install -m 755 -o 0 -g 0 /usr/bin/sing-box /usr/bin/sing-box.official
  neo_env
  install -m 755 -o 0 -g 0 "$tmp/sing-box-neo" /usr/bin/sing-box.new && mv -f /usr/bin/sing-box.new /usr/bin/sing-box
  rm -rf "$tmp"
  if systemctl is-active -q sing-box; then systemctl restart sing-box; fi
}

install_singbox() {
  core_version SINGBOX SagerNet/sing-box
  info "Cài sing-box $SINGBOX_VERSION (file phát hành chính thức SagerNet${SINGBOX_SUM:+, đã kiểm SHA-256})…"
  local dir="sing-box-$SINGBOX_VERSION-linux-$ARCH" tmp
  tmp="$(mktemp -d)"
  fetch "https://github.com/SagerNet/sing-box/releases/download/v$SINGBOX_VERSION/$dir.tar.gz" "$SINGBOX_SUM" "$tmp/sb.tar.gz"
  tar -xzf "$tmp/sb.tar.gz" -C "$tmp" "$dir/sing-box" || die "Giải nén $dir.tar.gz thất bại"
  core_user sing-box "sing-box Service"
  # where the official package puts it (the agent looks for /usr/bin/sing-box first). libcronet.so of the archive
  # is only for the naive outbound, which the panel never configures.
  install -m 755 -o 0 -g 0 "$tmp/$dir/sing-box" /usr/bin/sing-box.new && mv -f /usr/bin/sing-box.new /usr/bin/sing-box
  rm -rf "$tmp"
  install -d -m 755 /etc/sing-box
  [[ -s /etc/sing-box/config.json ]] || echo '{}' >/etc/sing-box/config.json
  # the official unit, except -c (one file) instead of -C /etc/sing-box (every *.json in the folder)
  cat >/etc/systemd/system/sing-box.service <<'EOF'
[Unit]
Description=sing-box service
Documentation=https://sing-box.sagernet.org
After=network.target nss-lookup.target network-online.target

[Service]
User=sing-box
StateDirectory=sing-box
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_RAW CAP_NET_BIND_SERVICE CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_RAW CAP_NET_BIND_SERVICE CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
ExecStart=/usr/bin/sing-box -D /var/lib/sing-box -c /etc/sing-box/config.json run
ExecReload=/bin/kill -HUP $MAINPID
Restart=on-failure
RestartSec=10s
LimitNOFILE=infinity

[Install]
WantedBy=multi-user.target
EOF
  eval "$CERT_PERMS"
  systemctl daemon-reload
  systemctl enable sing-box >/dev/null 2>&1 || true
  if systemctl is-active -q sing-box; then systemctl restart sing-box; fi
}

install_realm() {
  core_version REALM zhboner/realm
  info "Cài realm $REALM_VERSION (port forwarding${REALM_SUM:+, đã kiểm SHA-256})…"
  local tmp; tmp="$(mktemp -d)"
  fetch "https://github.com/zhboner/realm/releases/download/v$REALM_VERSION/realm-${RARCH}-unknown-linux-gnu.tar.gz" \
    "$REALM_SUM" "$tmp/realm.tar.gz"
  tar -xzf "$tmp/realm.tar.gz" -C "$tmp" realm || die "Giải nén realm thất bại"
  install -m 755 "$tmp/realm" /usr/local/bin/realm.new && mv -f /usr/local/bin/realm.new /usr/local/bin/realm
  rm -rf "$tmp"
  mkdir -p /etc/realm
  [[ -f /etc/realm/config.toml ]] || printf '[log]\nlevel = "warn"\n' >/etc/realm/config.toml
  cat >/etc/systemd/system/realm.service <<'EOF'
[Unit]
Description=realm port forwarding (managed by neonode)
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/local/bin/realm -c /etc/realm/config.toml
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  # on relays realm always runs; on nodes the agent starts it only when tunnel rules exist
  if [[ "${REALM_ENABLE:-1}" == "1" ]]; then systemctl enable realm >/dev/null 2>&1; fi
  if systemctl is-active -q realm; then systemctl restart realm; fi
}

# The `neo` command: menu / subcommands to look after this box (status, restart, logs, update, uninstall).
install_menu() {
  local src=panel
  [[ -n "$RELEASE_BASE" ]] && src=github
  cat >/etc/neonode/source <<EOF
# written by install.sh, read by the neo command
NEONODE_SOURCE=$src
NEONODE_INSTALLER=${INSTALLER:-$PANEL/install.sh}
NEONODE_RELEASE_BASE=$RELEASE_BASE
NEONODE_MODE=$MODE
NEONODE_CORE=$([[ "$MODE" == node ]] && echo "$CORE")
EOF
  chmod 644 /etc/neonode/source
  cat >/usr/local/bin/neo.new <<'MENU'
#!/usr/bin/env bash
# neo — quản lý neonode trên máy này (do install.sh của NeoPanel cài). `neo help` để xem các lệnh.
set -uo pipefail
NEONODE_SOURCE=panel; NEONODE_INSTALLER=""; NEONODE_RELEASE_BASE=""; NEONODE_MODE=node; NEONODE_CORE=""
# shellcheck disable=SC1091
[[ -r /etc/neonode/source ]] && . /etc/neonode/source
G='\033[32m'; Y='\033[33m'; R='\033[31m'; N='\033[0m'

need_root() { [[ $EUID -eq 0 ]] || { echo -e "${R}Hãy chạy bằng root (sudo -i).${N}"; exit 1; }; }
core_unit() { case "$NEONODE_CORE" in xray*) echo xray ;; singbox|sing-box*) echo sing-box ;; esac; }
units() {
  local u="neonode" c; c="$(core_unit)"
  [[ -n "$c" ]] && u="$u $c"
  systemctl is-enabled -q realm 2>/dev/null && u="$u realm"
  echo "$u"
}
state() {
  local s; s="$(systemctl is-active "$1" 2>/dev/null)"
  if [[ "$s" == active ]]; then echo -e "${G}đang chạy${N}"; else echo -e "${R}${s:-không có}${N}"; fi
}
sha() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else openssl dgst -sha256 -r "$1" | cut -d' ' -f1; fi; }

status() {
  local c; c="$(core_unit)"
  echo -e "  Agent : $(/usr/local/bin/neonode --version 2>/dev/null || echo '?') — $(state neonode)"
  [[ -n "$c" ]] && echo -e "  Core  : $c ($NEONODE_CORE) — $(state "$c")"
  systemctl is-enabled -q realm 2>/dev/null && echo -e "  realm : $(state realm)"
  echo    "  Panel : $(grep -s '^NEONODE_PANEL=' /etc/neonode/env | cut -d= -f2-)"
  echo    "  Loại  : $NEONODE_MODE, cài từ $NEONODE_SOURCE"
}

update() {
  need_root
  if [[ "$NEONODE_SOURCE" != github || -z "$NEONODE_RELEASE_BASE" ]]; then
    echo "Agent này cài từ panel: cập nhật bằng nút \"Cập nhật agent\" trên trang Node của panel."
    return 0
  fi
  local arch tmp want got v
  case "$(uname -m)" in x86_64|amd64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; *) echo "Kiến trúc không hỗ trợ"; return 1 ;; esac
  tmp="$(mktemp -d)"
  if ! curl -fsSL --retry 3 "$NEONODE_RELEASE_BASE/SHA256SUMS" -o "$tmp/sums"; then
    echo -e "${R}Không tải được SHA256SUMS từ $NEONODE_RELEASE_BASE${N}"; rm -rf "$tmp"; return 1
  fi
  want="$(awk -v f="neonode-linux-$arch" '$2 == f || $2 == "*" f {print $1}' "$tmp/sums")"
  if [[ "$want" == "$(sha /usr/local/bin/neonode)" ]]; then
    echo -e "${G}Đã là bản mới nhất:${N} $(/usr/local/bin/neonode --version)"; rm -rf "$tmp"; return 0
  fi
  rm -rf "$tmp"
  # next to the binary, not in /tmp: /tmp is often mounted noexec and the new build has to run once first
  local new=/usr/local/bin/neonode.new
  curl -fsSL --retry 3 "$NEONODE_RELEASE_BASE/neonode-linux-$arch" -o "$new" || { echo -e "${R}Tải agent thất bại${N}"; rm -f "$new"; return 1; }
  got="$(sha "$new")"
  if [[ ! "$want" =~ ^[0-9a-f]{64}$ || "$got" != "$want" ]]; then
    echo -e "${R}SHA-256 không khớp (cần $want, tải về $got) — không cập nhật.${N}"; rm -f "$new"; return 1
  fi
  chmod 755 "$new"
  v="$("$new" --version 2>/dev/null || true)"
  [[ "$v" == "neonode "* ]] || { echo -e "${R}Bản mới không chạy được trên máy này.${N}"; rm -f "$new"; return 1; }
  cp -f /usr/local/bin/neonode /usr/local/bin/neonode.old
  mv -f "$new" /usr/local/bin/neonode
  systemctl restart neonode
  echo -e "${G}Đã cập nhật:${N} $v (bản cũ giữ ở /usr/local/bin/neonode.old)"
}

run_installer() {
  [[ -n "$NEONODE_INSTALLER" ]] || { echo "Không biết địa chỉ install.sh (thiếu /etc/neonode/source)."; return 1; }
  bash <(curl -fsSL "$NEONODE_INSTALLER") "$@"
}

uninstall() {
  need_root
  local a c=""
  read -r -p "Gỡ neonode khỏi máy này? [y/N]: " a </dev/tty || true
  [[ "$a" == [yY]* ]] || { echo "Không gỡ."; return 0; }
  read -r -p "Gỡ luôn Xray / sing-box? [y/N]: " a </dev/tty || true
  [[ "$a" == [yY]* ]] && c="--cores"
  run_installer uninstall $c
}

logs() { journalctl -u "$1" -n 100 -f --no-hostname; }

help() {
  cat <<'H'
neo              menu
neo status       trạng thái agent, core, realm
neo restart      khởi động lại agent và core      (start / stop tương tự)
neo log          xem log agent (Ctrl+C để thoát)
neo core-log     xem log core
neo update       cập nhật agent lên bản mới nhất trên GitHub
neo reinstall    cài lại / chuyển sang node khác (hỏi lệnh cài mới)
neo uninstall    gỡ neonode
neo version      phiên bản agent
H
}

menu() {
  local c
  while true; do
    echo
    echo -e "  ${G}neonode${N} — quản lý node NeoPanel"
    status
    echo
    echo "  1) Trạng thái chi tiết       2) Khởi động lại     3) Dừng       4) Bật lại"
    echo "  5) Log agent                 6) Log core          7) Cập nhật agent"
    echo "  8) Cài lại / đổi node        9) Gỡ cài đặt        0) Thoát"
    read -r -p "  Chọn: " c </dev/tty || exit 0
    case "$c" in
      1) systemctl --no-pager status $(units) ;;
      2) need_root; systemctl restart $(units); echo -e "${G}Đã khởi động lại.${N}" ;;
      3) need_root; systemctl stop $(units); echo -e "${Y}Đã dừng.${N}" ;;
      4) need_root; systemctl start $(units); echo -e "${G}Đã bật.${N}" ;;
      5) logs neonode ;;
      6) [[ -n "$(core_unit)" ]] && logs "$(core_unit)" || echo "Relay không có core." ;;
      7) update ;;
      8) need_root; run_installer; exit ;;
      9) uninstall; exit ;;
      0|q) exit 0 ;;
      *) echo "Chọn 0–9." ;;
    esac
  done
}

case "${1:-}" in
  "") menu ;;
  status) status ;;
  start|stop|restart) need_root; systemctl "$1" $(units) ;;
  log|logs) logs neonode ;;
  core-log) [[ -n "$(core_unit)" ]] && logs "$(core_unit)" ;;
  update) update ;;
  reinstall) need_root; run_installer ;;
  uninstall) uninstall ;;
  version|-v|--version) /usr/local/bin/neonode --version ;;
  help|-h|--help) help ;;
  *) echo "Lệnh không rõ: $1"; help; exit 2 ;;
esac
MENU
  chmod 755 /usr/local/bin/neo.new && mv -f /usr/local/bin/neo.new /usr/local/bin/neo
}

finish() {
  install_menu
  systemctl daemon-reload
  info "Đồng bộ lần đầu với panel…"
  set -a; . /etc/neonode/env; set +a
  /usr/local/bin/neonode --once || true
  systemctl enable --now neonode >/dev/null 2>&1
  systemctl restart neonode
  echo
  info "Hoàn tất! Trạng thái sẽ chuyển Online trên panel trong vài giây."
  echo "   Quản lý:   gõ  neo  (menu: trạng thái, khởi động lại, log, cập nhật, gỡ)"
  echo "   Xem log:   journalctl -u neonode -f"
  echo "   Nhớ mở cổng trên firewall/security group của nhà cung cấp VPS."
}

need_auth() {
  [[ -n "$PANEL" ]] || die "Thiếu --panel"
  [[ -n "$CODE" || -n "$TOKEN" ]] || die "Thiếu --code (lệnh cài trên panel) hoặc --token"
  [[ -z "$CODE" || -z "$TOKEN" ]] || die "Chỉ dùng một trong --code / --token"
  [[ "$CORE_VERSION" == pinned || "$CORE_VERSION" == latest ]] || die "--core-version chỉ nhận pinned hoặc latest"
}

# 26.3: stop XrayR / V2bX (V2Board / Xboard node backends) on this box — keep their files, remember what was stopped.
replace_xrayr() {
  local rec=/etc/neonode/replaced-xrayr found=0 u c
  mkdir -p /etc/neonode
  : >"$rec"; chmod 600 "$rec"
  if command -v systemctl >/dev/null; then
    for u in $(systemctl list-unit-files --type=service --no-legend 2>/dev/null | awk '{print $1}' \
               | grep -iE '^(xrayr|v2bx)(@[^ ]*)?\.service$' || true); do
      found=1
      info "Dừng và tắt dịch vụ $u (giữ nguyên file và cấu hình)"
      systemctl disable --now "$u" >/dev/null 2>&1 || systemctl stop "$u" >/dev/null 2>&1 || true
      echo "systemd $u" >>"$rec"
    done
  fi
  if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
    while read -r c; do
      [[ -n "$c" ]] || continue
      found=1
      info "Dừng container $c (giữ nguyên, không tự chạy lại)"
      docker update --restart=no "$c" >/dev/null 2>&1 || true
      docker stop "$c" >/dev/null 2>&1 || true
      echo "docker $c" >>"$rec"
    done < <(docker ps --format '{{.Names}} {{.Image}}' 2>/dev/null | grep -iE 'xrayr|v2bx' | awk '{print $1}' || true)
  fi
  # started by hand (screen / nohup …): stop the process, the binary stays
  for c in XrayR xrayr V2bX v2bx; do
    if pgrep -x "$c" >/dev/null 2>&1; then
      found=1
      info "Dừng tiến trình $c"
      pkill -x "$c" || true
      echo "process $c" >>"$rec"
    fi
  done
  sleep 1
  for c in XrayR xrayr V2bX v2bx; do
    if pgrep -x "$c" >/dev/null 2>&1; then pkill -9 -x "$c" || true; fi
  done
  if [[ "$found" == 0 ]]; then
    warn "--replace-xrayr: không thấy XrayR / V2bX trên máy này — cài bình thường."
    rm -f "$rec"
  else
    warn "XrayR / V2bX đã dừng; file và cấu hình giữ nguyên ($rec ghi những gì đã dừng)."
    echo "   Muốn quay lại: bash <(curl -fsSL ${INSTALLER:-${PANEL}/install.sh}) uninstall --cores, rồi"
    grep '^systemd ' "$rec" | awk '{print "     systemctl enable --now " $2}' || true
    grep '^docker ' "$rec" | awk '{print "     docker update --restart=unless-stopped " $2 " && docker start " $2}' || true
  fi
}

case "$MODE" in
  node)
    need_auth
    [[ "$CORE" == "xray" || "$CORE" == "xray-neo" || "$CORE" == "singbox" || "$CORE" == "sing-box-neo" ]] \
      || die "--core phải là xray, xray-neo, singbox hoặc sing-box-neo"
    enroll
    if [[ "$REPLACE_XRAYR" == 1 ]]; then replace_xrayr; fi
    if [[ "$CORE" == xray* ]]; then EXTRA_PKGS="unzip"; fi
    install_pkgs; tune_kernel; install_agent; make_cert
    case "$CORE" in
      xray) install_xray ;;
      xray-neo) install_xray; install_xray_neo ;;
      sing-box-neo) install_singbox; install_singbox_neo ;;
      *) install_singbox ;;
    esac
    REALM_ENABLE=0 install_realm   # used for encrypted relay tunnels terminating on this node
    finish ;;
  relay)
    need_auth
    enroll
    EXTRA_PKGS="nftables"; install_pkgs; tune_kernel; install_agent; install_realm; finish ;;
  uninstall)
    systemctl disable --now neonode realm >/dev/null 2>&1 || true
    nft delete table inet neonode >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/neonode.service /etc/systemd/system/realm.service /usr/local/bin/neonode /usr/local/bin/realm \
      /usr/local/bin/neonode.old /usr/local/bin/neo
    rm -rf /etc/neonode /etc/realm
    if [[ "$CORES" == 1 ]]; then
      systemctl disable --now xray sing-box >/dev/null 2>&1 || true
      if command -v dpkg >/dev/null && dpkg -s sing-box >/dev/null 2>&1; then dpkg --purge sing-box >/dev/null 2>&1 || true; fi
      rm -rf /etc/systemd/system/xray.service /etc/systemd/system/xray@.service /etc/systemd/system/xray.service.d \
        /etc/systemd/system/xray@.service.d /etc/systemd/system/sing-box.service /etc/systemd/system/sing-box.service.d \
        /usr/local/bin/xray /usr/local/bin/xray.official /usr/local/bin/xray.prev /usr/local/bin/xray.rejected /usr/local/bin/xray.switch-error \
        /usr/local/share/xray /usr/local/etc/xray /var/log/xray \
        /usr/bin/sing-box /usr/bin/sing-box.official /usr/bin/sing-box.prev /usr/bin/sing-box.rejected /usr/bin/sing-box.switch-error \
        /etc/sing-box /var/lib/sing-box
      systemctl daemon-reload
      info "Đã gỡ neonode, realm, Xray và sing-box."
    else
      systemctl daemon-reload
      warn "Đã gỡ neonode/realm. Xray / sing-box giữ nguyên; gỡ luôn bằng:"
      echo "   bash <(curl -fsSL ${INSTALLER:-${PANEL:-https://PANEL}/install.sh}) uninstall --cores"
    fi
    ;;
  *) die "Cách dùng: install.sh node|relay --panel URL --code CODE [--core xray|xray-neo|singbox|sing-box-neo] [--domain d] [--replace-xrayr] | uninstall [--cores]  (chạy không tham số để được hỏi từng bước)" ;;
esac
