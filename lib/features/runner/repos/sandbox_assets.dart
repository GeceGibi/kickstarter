part of 'repos.dart';

/// Shared sandbox Dockerfiles and firewall scripts materialized under `~/.kickstarter/sandbox/`.
///
/// Both isolated GitHub Actions runners and optional containerized workers share the exact
/// same egress guard (`ks-egress-guard`) so security policy is enforced in one single place.
abstract final class SandboxAssets {
  /// Minimal Alpine egress-guard image (~8 MB) providing `iptables` and `ip6tables`.
  static const egressDockerfile = r'''
FROM alpine:3.21
RUN apk add --no-cache iptables ip6tables
COPY ks-egress-guard.sh /usr/local/bin/ks-egress-guard.sh
RUN chmod +x /usr/local/bin/ks-egress-guard.sh
ENTRYPOINT ["/usr/local/bin/ks-egress-guard.sh"]
''';

  /// Firewall entrypoint for the shared `egress` network-namespace sidecar.
  ///
  /// Public internet (GitHub, PyPI, scraping) stays open. All private/LAN/Tailscale/OrbStack
  /// ranges are rejected by default except explicit `KS_ALLOWED_TARGETS`, DinD (`docker:2376`),
  /// DNS nameservers from `/etc/resolv.conf`, and optional `KS_ALLOW_HOST=true`.
  static const egressGuardScript = r'''
#!/bin/sh
set -eu

iptables -F OUTPUT

# Always allow loopback and return traffic for established outbound connections.
iptables -A OUTPUT -o lo -j ACCEPT
iptables -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

# Allow DNS resolution only to nameservers configured in /etc/resolv.conf.
if [ -f /etc/resolv.conf ]; then
  awk '/^nameserver[ \t]+/ { print $2 }' /etc/resolv.conf | while read -r ns; do
    [ -n "$ns" ] || continue
    case "$ns" in
      *:*) continue ;;
    esac
    iptables -A OUTPUT -p udp -d "$ns" --dport 53 -j ACCEPT
    iptables -A OUTPUT -p tcp -d "$ns" --dport 53 -j ACCEPT
  done
fi

# Allow GitHub Runner container to reach its paired DinD daemon on tcp:2376.
if [ "${KS_ALLOW_DIND:-false}" = "true" ]; then
  dind_ip=""
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    dind_ip="$(getent hosts docker 2>/dev/null | awk '{print $1; exit}' || true)"
    [ -n "$dind_ip" ] && break
    sleep 0.5
  done
  if [ -n "$dind_ip" ]; then
    iptables -A OUTPUT -p tcp -d "$dind_ip" --dport 2376 -j ACCEPT
  fi
fi

# Allow explicit internal IP:PORT targets.
if [ -n "${KS_ALLOWED_TARGETS:-}" ]; then
  old_ifs="$IFS"
  IFS=','
  for entry in $KS_ALLOWED_TARGETS; do
    IFS="$old_ifs"
    ip="${entry%:*}"
    port="${entry##*:}"
    if [ -n "$ip" ] && [ -n "$port" ]; then
      iptables -A OUTPUT -p tcp -d "$ip" --dport "$port" -j ACCEPT
    fi
    IFS=','
  done
  IFS="$old_ifs"
fi

# Optional opt-in Mac Mini host access (disabled by default).
if [ "${KS_ALLOW_HOST:-false}" = "true" ]; then
  for hname in host.docker.internal host.orb.internal; do
    host_ip="$(getent ahostsv4 "$hname" 2>/dev/null | awk '{print $1; exit}' || true)"
    if [ -n "$host_ip" ]; then
      iptables -A OUTPUT -d "$host_ip" -j ACCEPT
    fi
  done
else
  for hname in host.docker.internal host.orb.internal; do
    host_ip="$(getent ahostsv4 "$hname" 2>/dev/null | awk '{print $1; exit}' || true)"
    if [ -n "$host_ip" ]; then
      iptables -A OUTPUT -d "$host_ip" -j REJECT --reject-with icmp-port-unreachable
    fi
  done
fi

# Reject all non-public IPv4 ranges (OrbStack 0.250.250.x, Tailscale, LAN, bridges, link-local, multicast).
for cidr in \
  0.0.0.0/8 \
  10.0.0.0/8 \
  100.64.0.0/10 \
  127.0.0.0/8 \
  169.254.0.0/16 \
  172.16.0.0/12 \
  192.0.0.0/24 \
  192.168.0.0/16 \
  198.18.0.0/15 \
  224.0.0.0/4 \
  240.0.0.0/4; do
  iptables -A OUTPUT -d "$cidr" -j REJECT --reject-with icmp-port-unreachable
done

# Block non-public IPv6 ranges (OrbStack fd07::, Tailscale fd7a::, link-local, IPv4-mapped).
if command -v ip6tables >/dev/null 2>&1; then
  ip6tables -F OUTPUT 2>/dev/null || true
  ip6tables -A OUTPUT -o lo -j ACCEPT 2>/dev/null || true
  ip6tables -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
  if [ "${KS_ALLOW_HOST:-false}" = "true" ]; then
    for hname in host.docker.internal host.orb.internal; do
      host_ip6="$(getent ahostsv6 "$hname" 2>/dev/null | awk '{print $1; exit}' || true)"
      if [ -n "$host_ip6" ]; then
        ip6tables -A OUTPUT -d "$host_ip6" -j ACCEPT 2>/dev/null || true
      fi
    done
  fi
  for cidr6 in ::1/128 ::ffff:0:0/96 fc00::/7 fe80::/10 ff00::/8; do
    ip6tables -A OUTPUT -d "$cidr6" -j REJECT 2>/dev/null || true
  done
fi

touch /tmp/ks-egress-ready
echo "ks-egress-guard active (targets=${KS_ALLOWED_TARGETS:-none} host=${KS_ALLOW_HOST:-false} dind=${KS_ALLOW_DIND:-false})"

trap 'exit 0' TERM INT
while true; do
  sleep 3600 &
  wait "$!"
done
''';

  /// Firewall wrapper for `docker:27-dind` inside GitHub Runner stacks.
  ///
  /// Protects both `OUTPUT` (docker push/pull) and `DOCKER-USER` (nested docker build containers)
  /// across IPv4 and IPv6 while keeping local DinD bridges (`docker0`/`br-+`) and public internet open.
  static const dindEntrypointScript = r'''
#!/bin/sh
set -eu

apply_policy_v4() {
  chain="$1"
  out_iface="${2:-}"

  if [ -n "$out_iface" ]; then
    iptables -A "$chain" ! -o "$out_iface" -j RETURN
  else
    iptables -A "$chain" -o lo -j ACCEPT
    iptables -A "$chain" -o docker0 -j ACCEPT
    iptables -A "$chain" -o br-+ -j ACCEPT
  fi

  iptables -A "$chain" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

  if [ -f /etc/resolv.conf ]; then
    awk '/^nameserver[ \t]+/ { print $2 }' /etc/resolv.conf | while read -r ns; do
      [ -n "$ns" ] || continue
      case "$ns" in
        *:*) continue ;;
      esac
      iptables -A "$chain" -p udp -d "$ns" --dport 53 -j ACCEPT
      iptables -A "$chain" -p tcp -d "$ns" --dport 53 -j ACCEPT
    done
  fi

  if [ -n "${KS_ALLOWED_TARGETS:-}" ]; then
    old_ifs="$IFS"
    IFS=','
    for entry in $KS_ALLOWED_TARGETS; do
      IFS="$old_ifs"
      ip="${entry%:*}"
      port="${entry##*:}"
      if [ -n "$ip" ] && [ -n "$port" ]; then
        iptables -A "$chain" -p tcp -d "$ip" --dport "$port" -j ACCEPT
      fi
      IFS=','
    done
    IFS="$old_ifs"
  fi

  if [ "${KS_ALLOW_HOST:-false}" = "true" ]; then
    for hname in host.docker.internal host.orb.internal; do
      host_ip="$(getent ahostsv4 "$hname" 2>/dev/null | awk '{print $1; exit}' || true)"
      if [ -n "$host_ip" ]; then
        iptables -A "$chain" -d "$host_ip" -j ACCEPT
      fi
    done
  else
    for hname in host.docker.internal host.orb.internal; do
      host_ip="$(getent ahostsv4 "$hname" 2>/dev/null | awk '{print $1; exit}' || true)"
      if [ -n "$host_ip" ]; then
        iptables -A "$chain" -d "$host_ip" -j REJECT --reject-with icmp-port-unreachable
      fi
    done
  fi

  for cidr in \
    0.0.0.0/8 \
    10.0.0.0/8 \
    100.64.0.0/10 \
    127.0.0.0/8 \
    169.254.0.0/16 \
    172.16.0.0/12 \
    192.0.0.0/24 \
    192.168.0.0/16 \
    198.18.0.0/15 \
    224.0.0.0/4 \
    240.0.0.0/4; do
    iptables -A "$chain" -d "$cidr" -j REJECT --reject-with icmp-port-unreachable
  done

  if [ -n "$out_iface" ]; then
    iptables -A "$chain" -j RETURN
  fi
}

apply_policy_v6() {
  chain="$1"
  out_iface="${2:-}"

  if [ -n "$out_iface" ]; then
    ip6tables -A "$chain" ! -o "$out_iface" -j RETURN 2>/dev/null || true
  else
    ip6tables -A "$chain" -o lo -j ACCEPT 2>/dev/null || true
    ip6tables -A "$chain" -o docker0 -j ACCEPT 2>/dev/null || true
    ip6tables -A "$chain" -o br-+ -j ACCEPT 2>/dev/null || true
  fi

  ip6tables -A "$chain" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true

  if [ "${KS_ALLOW_HOST:-false}" = "true" ]; then
    for hname in host.docker.internal host.orb.internal; do
      host_ip6="$(getent ahostsv6 "$hname" 2>/dev/null | awk '{print $1; exit}' || true)"
      if [ -n "$host_ip6" ]; then
        ip6tables -A "$chain" -d "$host_ip6" -j ACCEPT 2>/dev/null || true
      fi
    done
  fi

  for cidr6 in ::1/128 ::ffff:0:0/96 fc00::/7 fe80::/10 ff00::/8; do
    ip6tables -A "$chain" -d "$cidr6" -j REJECT 2>/dev/null || true
  done

  if [ -n "$out_iface" ]; then
    ip6tables -A "$chain" -j RETURN 2>/dev/null || true
  fi
}

iptables -F OUTPUT
apply_policy_v4 OUTPUT ""

iptables -N DOCKER-USER 2>/dev/null || iptables -F DOCKER-USER
apply_policy_v4 DOCKER-USER "eth0"

if command -v ip6tables >/dev/null 2>&1; then
  ip6tables -F OUTPUT 2>/dev/null || true
  apply_policy_v6 OUTPUT ""

  ip6tables -N DOCKER-USER 2>/dev/null || ip6tables -F DOCKER-USER 2>/dev/null || true
  apply_policy_v6 DOCKER-USER "eth0"
fi

exec dockerd-entrypoint.sh "$@"
''';

  /// Lightweight Python 3.12 runtime image for API-only / non-browser workers.
  static const pythonDockerfile = r'''
FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    TZ=Europe/Istanbul

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       bash zsh curl ca-certificates tzdata git \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m -u 1000 -s /bin/zsh worker

WORKDIR /workspace
''';

  /// Python 3.12 runtime image with Chromium/Playwright OS dependencies preinstalled.
  static const pythonBrowserDockerfile = r'''
FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    TZ=Europe/Istanbul \
    CHROMIUM_NO_SANDBOX=true \
    PLAYWRIGHT_USE_BUNDLED=true \
    PLAYWRIGHT_BROWSERS_PATH=/var/cache/ks/ms-playwright

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       bash zsh curl ca-certificates tzdata git libatomic1 \
       libnss3 libnspr4 libatk1.0-0 libatk-bridge2.0-0 libcups2 \
       libdrm2 libdbus-1-3 libxkbcommon0 libxcomposite1 libxdamage1 \
       libxfixes3 libxrandr2 libgbm1 libasound2t64 libpango-1.0-0 \
       libcairo2 fonts-liberation \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /var/cache/ks/ms-playwright \
    && chmod -R 1777 /var/cache/ks

WORKDIR /workspace
''';

  /// Generic worker execution wrapper inside containerized workers.
  ///
  /// Runs the selected script/file inside `/workspace`, respects `KS_RESTART_DELAY`,
  /// and responds cleanly to SIGTERM/SIGINT.
  static const workerRunScript = r'''
#!/bin/sh
set -u

target="/workspace/${KS_TARGET_FILE:?KS_TARGET_FILE is required}"
delay="${KS_RESTART_DELAY:-10}"

trap 'exit 0' TERM INT

run_once() {
  case "$target" in
    *.py)
      python3 "$target" "$@"
      ;;
    *)
      if [ -x "$target" ]; then
        "$target" "$@"
      elif command -v zsh >/dev/null 2>&1; then
        zsh "$target" "$@"
      else
        sh "$target" "$@"
      fi
      ;;
  esac
}

if [ "$delay" -le 0 ] 2>/dev/null; then
  run_once "$@"
  exit $?
fi

while true; do
  run_once "$@"
  code=$?
  echo "Worker exited with code ${code}. Restarting in ${delay}s..." >&2
  sleep "$delay" &
  wait "$!"
done
''';

  /// Native macOS host runner wrapper supporting ephemeral wipe-and-reregister cycles.
  ///
  /// Downloads and caches the official `actions/runner` macOS binary once under
  /// `~/.kickstarter/runner-bin/`, clones it via APFS copy-on-write into each runner's
  /// `runtime/` directory, acquires a fresh GitHub registration token using `ACCESS_TOKEN`,
  /// executes `./run.sh`, and wipes + re-registers after every job when `EPHEMERAL=true`.
  static const hostRunnerScript = r'''
#!/bin/zsh
set -uo pipefail

RUNNER_DIR="${1:?runner directory is required}"
ENV_FILE="${RUNNER_DIR}/.env"
RUNTIME_DIR="${RUNNER_DIR}/runtime"
BIN_CACHE="${KS_RUNNER_BIN_DIR:-${HOME}/.kickstarter/runner-bin}"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "[host-runner] Missing .env file: $ENV_FILE" >&2
  exit 1
fi

set -a
source "$ENV_FILE"
set +a

# Ensure UTF-8 locale (required by CocoaPods & Fastlane) and common macOS toolchains.
export LANG="${LANG:-en_US.UTF-8}"
export LC_ALL="${LC_ALL:-en_US.UTF-8}"

extra_paths=(
  "/opt/homebrew/opt/openjdk@17/bin"
  "/opt/homebrew/opt/ruby/bin"
  "/opt/homebrew/lib/ruby/gems/3.4.0/bin"
  "/opt/homebrew/lib/ruby/gems/3.3.0/bin"
  "/opt/homebrew/bin"
  "/usr/local/bin"
  "${HOME}/.pub-cache/bin"
  "${HOME}/fvm/default/bin"
  "${HOME}/flutter/bin"
  "${HOME}/development/flutter/bin"
  "${HOME}/Library/Android/sdk/cmdline-tools/latest/bin"
  "${HOME}/Library/Android/sdk/platform-tools"
)

for p in "${extra_paths[@]}"; do
  if [[ -d "$p" && ":${PATH}:" != *":${p}:"* ]]; then
    export PATH="${p}:${PATH}"
  fi
done

if [[ -d "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home" ]]; then
  export JAVA_HOME="/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
fi

if [[ -d "${HOME}/Library/Android/sdk" ]]; then
  export ANDROID_HOME="${HOME}/Library/Android/sdk"
  export ANDROID_SDK_ROOT="${HOME}/Library/Android/sdk"
fi

SCOPE="${RUNNER_SCOPE:-org}"
TOKEN="${ACCESS_TOKEN:-}"
NAME="${RUNNER_NAME_PREFIX:-host-runner}"
LABELS_VAL="${LABELS:-self-hosted,macOS,ARM64}"
EPHEMERAL_VAL="${EPHEMERAL:-true}"

if [[ -z "$TOKEN" ]]; then
  echo "[host-runner] ACCESS_TOKEN is empty in $ENV_FILE" >&2
  exit 1
fi

if [[ "$SCOPE" == "org" ]]; then
  TARGET="${ORG_NAME:-}"
  if [[ -z "$TARGET" ]]; then
    echo "[host-runner] ORG_NAME is empty" >&2
    exit 1
  fi
  REG_URL="https://github.com/${TARGET}"
  API_BASE="https://api.github.com/orgs/${TARGET}/actions/runners"
else
  TARGET="${REPO_URL:-}"
  if [[ -z "$TARGET" ]]; then
    echo "[host-runner] REPO_URL is empty" >&2
    exit 1
  fi
  OWNER_REPO="${TARGET#https://github.com/}"
  OWNER_REPO="${OWNER_REPO#http://github.com/}"
  OWNER_REPO="${OWNER_REPO%.git}"
  OWNER_REPO="${OWNER_REPO%/}"
  REG_URL="https://github.com/${OWNER_REPO}"
  API_BASE="https://api.github.com/repos/${OWNER_REPO}/actions/runners"
fi

ensure_runner_bin() {
  if [[ -x "${BIN_CACHE}/config.sh" && -x "${BIN_CACHE}/run.sh" ]]; then
    return 0
  fi

  local arch="osx-arm64"
  if [[ "$(uname -m)" != "arm64" ]]; then
    arch="osx-x64"
  fi

  echo "[host-runner] Fetching latest GitHub Actions runner (${arch})..."
  local release_json ver url tmp_dir tarball
  release_json="$(curl -fsSL \
    -H "Accept: application/vnd.github+json" \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "https://api.github.com/repos/actions/runner/releases/latest")" || {
      echo "[host-runner] Failed to query GitHub runner release API" >&2
      return 1
    }

  ver="$(printf '%s' "$release_json" | sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p' | head -n 1)"
  if [[ -z "$ver" ]]; then
    echo "[host-runner] Could not parse latest actions/runner version" >&2
    return 1
  fi

  url="https://github.com/actions/runner/releases/download/v${ver}/actions-runner-${arch}-${ver}.tar.gz"
  tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/ks-runner-dl.XXXXXX")"
  tarball="${tmp_dir}/runner.tar.gz"

  echo "[host-runner] Downloading v${ver}..."
  if ! curl -fsSL -L -o "$tarball" "$url"; then
    rm -rf "$tmp_dir"
    echo "[host-runner] Download failed: $url" >&2
    return 1
  fi

  mkdir -p "$BIN_CACHE"
  tar -xzf "$tarball" -C "$BIN_CACHE"
  rm -rf "$tmp_dir"
  echo "[host-runner] Cached actions/runner v${ver} at ${BIN_CACHE}"
}

fetch_github_token() {
  local kind="$1"
  local resp tok
  resp="$(curl -sS -w "\n%{http_code}" -X POST \
    -H "Accept: application/vnd.github+json" \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "${API_BASE}/${kind}")"
  local http_code="${resp##*$'\n'}"
  local body="${resp%$'\n'*}"
  if [[ "$http_code" -lt 200 || "$http_code" -ge 300 ]]; then
    echo "[host-runner] GitHub API ${kind} failed (HTTP ${http_code}): ${body}" >&2
    return 1
  fi
  tok="$(printf '%s' "$body" | sed -n 's/.*"token": *"\([^"]*\)".*/\1/p' | head -n 1)"
  if [[ -z "$tok" ]]; then
    echo "[host-runner] Empty token from GitHub API ${kind}" >&2
    return 1
  fi
  printf '%s' "$tok"
}

clone_runtime() {
  rm -rf "$RUNTIME_DIR"
  mkdir -p "$RUNTIME_DIR"
  if ! cp -cR "${BIN_CACHE}/." "${RUNTIME_DIR}/" 2>/dev/null; then
    cp -R "${BIN_CACHE}/." "${RUNTIME_DIR}/"
  fi
}

deregister_runner() {
  if [[ -f "${RUNTIME_DIR}/.runner" && -x "${RUNTIME_DIR}/config.sh" ]]; then
    local rem_tok
    if rem_tok="$(fetch_github_token remove-token)"; then
      (cd "$RUNTIME_DIR" && ./config.sh remove --token "$rem_tok") >/dev/null 2>&1 || true
    fi
  fi
}

STOPPING=0
RUN_PID=""

handle_stop() {
  STOPPING=1
  echo "[host-runner] Shutdown signal received — stopping runner..."
  if [[ -n "$RUN_PID" ]] && kill -0 "$RUN_PID" 2>/dev/null; then
    kill -TERM "$RUN_PID" 2>/dev/null || true
    wait "$RUN_PID" 2>/dev/null || true
  fi
  deregister_runner
  if [[ "$EPHEMERAL_VAL" == "true" ]]; then
    rm -rf "$RUNTIME_DIR"
  fi
  exit 0
}

trap handle_stop TERM INT

ensure_runner_bin || exit 1

while [[ "$STOPPING" -eq 0 ]]; do
  if [[ "$EPHEMERAL_VAL" == "true" || ! -f "${RUNTIME_DIR}/.runner" ]]; then
    echo "[host-runner] Preparing clean runtime (ephemeral=${EPHEMERAL_VAL})..."
    clone_runtime

    reg_tok="$(fetch_github_token registration-token)" || {
      echo "[host-runner] Retrying registration in 10s..." >&2
      sleep 10 &
      wait "$!" || true
      continue
    }

    cfg_args=(
      --unattended
      --url "$REG_URL"
      --token "$reg_tok"
      --name "$NAME"
      --labels "$LABELS_VAL"
      --work "_work"
      --replace
    )
    if [[ "$EPHEMERAL_VAL" == "true" ]]; then
      cfg_args+=(--ephemeral)
    fi

    echo "[host-runner] Registering '${NAME}' on ${REG_URL} (labels: ${LABELS_VAL})..."
    if ! (cd "$RUNTIME_DIR" && ./config.sh "${cfg_args[@]}"); then
      echo "[host-runner] Registration failed. Retrying in 10s..." >&2
      sleep 10 &
      wait "$!" || true
      continue
    fi
  fi

  echo "[host-runner] Starting runner '${NAME}' on macOS host..."
  (cd "$RUNTIME_DIR" && exec ./run.sh) &
  RUN_PID=$!
  wait "$RUN_PID"
  exit_code=$?
  RUN_PID=""

  if [[ "$STOPPING" -ne 0 ]]; then
    break
  fi

  if [[ "$EPHEMERAL_VAL" == "true" ]]; then
    echo "[host-runner] Job finished (exit ${exit_code}) — wiping runtime & re-registering..."
    rm -rf "$RUNTIME_DIR"
    sleep 2 &
    wait "$!" || true
  else
    echo "[host-runner] Runner exited with code ${exit_code}. Restarting in 5s..." >&2
    sleep 5 &
    wait "$!" || true
  fi
done
''';
}
