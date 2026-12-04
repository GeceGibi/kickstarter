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
  host_ip="$(getent hosts host.docker.internal 2>/dev/null | awk '{print $1; exit}' || true)"
  if [ -n "$host_ip" ]; then
    iptables -A OUTPUT -d "$host_ip" -j ACCEPT
  fi
fi

# Reject all remaining private, LAN, Tailscale CGNAT, link-local, and OrbStack internal ranges.
for cidr in \
  100.64.0.0/10 \
  10.0.0.0/8 \
  172.16.0.0/12 \
  192.168.0.0/16 \
  169.254.0.0/16 \
  198.18.0.0/15; do
  iptables -A OUTPUT -d "$cidr" -j REJECT --reject-with icmp-port-unreachable
done

# Block IPv6 ULA and link-local ranges when ip6tables is available.
if command -v ip6tables >/dev/null 2>&1; then
  ip6tables -F OUTPUT 2>/dev/null || true
  ip6tables -A OUTPUT -o lo -j ACCEPT 2>/dev/null || true
  ip6tables -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
  for cidr6 in fc00::/7 fe80::/10; do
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
  /// while keeping local DinD bridge interfaces (`docker0`/`br-+`) and public internet open.
  static const dindEntrypointScript = r'''
#!/bin/sh
set -eu

apply_policy() {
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
    host_ip="$(getent hosts host.docker.internal 2>/dev/null | awk '{print $1; exit}' || true)"
    if [ -n "$host_ip" ]; then
      iptables -A "$chain" -d "$host_ip" -j ACCEPT
    fi
  fi

  for cidr in \
    100.64.0.0/10 \
    10.0.0.0/8 \
    172.16.0.0/12 \
    192.168.0.0/16 \
    169.254.0.0/16 \
    198.18.0.0/15; do
    iptables -A "$chain" -d "$cidr" -j REJECT --reject-with icmp-port-unreachable
  done

  if [ -n "$out_iface" ]; then
    iptables -A "$chain" -j RETURN
  fi
}

iptables -F OUTPUT
apply_policy OUTPUT ""

iptables -N DOCKER-USER 2>/dev/null || iptables -F DOCKER-USER
apply_policy DOCKER-USER "eth0"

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
}
