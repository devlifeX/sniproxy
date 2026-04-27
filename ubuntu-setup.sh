#!/usr/bin/env bash
# sniproxy — Ubuntu/Debian helper: dependencies, Go toolchain, local build
# Non-interactive. See UBUNTU.md for full instructions and troubleshooting.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${SCRIPT_DIR}"

# Go version from go.mod (e.g. 1.26.0)
read_gomod_version() {
  if [[ ! -f "${REPO_ROOT}/go.mod" ]]; then
    echo "error: go.mod not found at ${REPO_ROOT}/go.mod" >&2
    exit 1
  fi
  awk '/^go[[:space:]]+[0-9]/{gsub(/go[[:space:]]+/,""); gsub(/[[:space:]].*$/,""); print; exit}' "${REPO_ROOT}/go.mod"
}

GOLANG_EXTRACT_DIR="/usr/local"
GOLANG_DIR="${GOLANG_EXTRACT_DIR}/go"
GOLANG_BASE_URL="https://go.dev/dl"

# Returns 0 if $1 >= $2 (dotted semver-like versions)
version_ge() {
  local a="$1" b="$2"
  [[ "$a" == "$b" ]] && return 0
  # sort -V: if first line of sorted (need, have) is "need", then have >= need
  local first
  first=$(printf '%s\n' "$b" "$a" | sort -V | head -1)
  [[ "$first" == "$b" ]]
}

need_sudo() {
  if [[ "$(id -u)" -eq 0 ]] || command -v sudo >/dev/null 2>&1; then
    return 0
  fi
  echo "error: this step needs root or sudo" >&2
  return 1
}

run_apt() {
  need_sudo
  if [[ "$(id -u)" -eq 0 ]]; then
    apt-get update
    apt-get install -y --no-install-recommends "$@"
  else
    sudo apt-get update
    sudo apt-get install -y --no-install-recommends "$@"
  fi
}

cmd_deps() {
  if ! [[ -f /etc/os-release ]]; then
    echo "error: this script is intended for apt-based systems (e.g. Ubuntu, Debian)" >&2
    exit 1
  fi
  echo "Installing: git, build-essential, curl, ca-certificates, pkg-config, libzstd1"
  run_apt git build-essential curl ca-certificates pkg-config libzstd1
  echo "Done."
}

go_arch() {
  case "$(uname -m)" in
    x86_64)  echo amd64 ;;
    aarch64) echo arm64 ;;
    *)       echo "error: unsupported arch $(uname -m)" >&2; exit 1 ;;
  esac
}

cmd_go() {
  need_sudo
  if [[ "$(uname -s)" != "Linux" ]]; then
    echo "error: automated Go install is only implemented for Linux" >&2
    exit 1
  fi
  local want
  want=$(read_gomod_version)
  if command -v go >/dev/null 2>&1; then
    local gver
    gver=$(go env GOVERSION 2>/dev/null | tr -d 'go' | sed 's/-.*$//' || true)
    if [[ -n "$gver" ]] && version_ge "$gver" "$want"; then
      echo "Go ${gver} is installed and satisfies go.mod (>= ${want}). Nothing to do."
      return 0
    fi
  fi
  if [[ -x "${GOLANG_DIR}/bin/go" ]]; then
    local gver2
    gver2=$("${GOLANG_DIR}/bin/go" env GOVERSION 2>/dev/null | tr -d 'go' | sed 's/-.*$//' || true)
    if [[ -n "$gver2" ]] && version_ge "$gver2" "$want"; then
      echo "Go is already at ${GOLANG_DIR}. Add to PATH: export PATH=\"${GOLANG_DIR}/bin:\$PATH\""
      return 0
    fi
  fi
  local arch
  arch=$(go_arch)
  # Official tarball: go1.26.0.linux-amd64.tar.gz
  local tgz="go${want}.linux-${arch}.tar.gz"
  local url="${GOLANG_BASE_URL}/${tgz}"
  local tmp
  tmp=$(mktemp)
  echo "Downloading ${url}"
  if ! curl -fsSL -o "${tmp}" "${url}"; then
    rm -f "${tmp}"
    echo "error: download failed. Open https://go.dev/dl/ and install Go ${want} (or newer) for linux-${arch}" >&2
    exit 1
  fi
  if [[ "$(id -u)" -ne 0 ]]; then
    sudo rm -rf "${GOLANG_DIR}"
    sudo tar -C "${GOLANG_EXTRACT_DIR}" -xzf "${tmp}"
  else
    rm -rf "${GOLANG_DIR}"
    tar -C "${GOLANG_EXTRACT_DIR}" -xzf "${tmp}"
  fi
  rm -f "${tmp}"
  echo "Go installed to ${GOLANG_DIR}."
  echo "Add to your shell profile: export PATH=\"${GOLANG_DIR}/bin:\$PATH\""
  echo "Then run: go version"
}

ensure_go() {
  export PATH="${GOLANG_DIR}/bin:/usr/local/go/bin:${PATH}"
}

cmd_build() {
  ensure_go
  if ! command -v go >/dev/null 2>&1; then
    echo "error: 'go' not in PATH. Run:  $0 go" >&2
    echo "Then:  export PATH=\"${GOLANG_DIR}/bin:\$PATH\"" >&2
    exit 1
  fi
  local want
  want=$(read_gomod_version)
  local gver
  gver=$(go env GOVERSION 2>/dev/null | tr -d 'go' | sed 's/-.*$//' || true)
  if ! version_ge "$gver" "$want"; then
    echo "error: Go $gver is too old; need >= $want (from go.mod). Run:  $0 go" >&2
    exit 1
  fi
  cd "$REPO_ROOT"
  go mod download
  go build -v -o "${REPO_ROOT}/sniproxy" ./cmd/sniproxy
  echo "Built: ${REPO_ROOT}/sniproxy"
  "${REPO_ROOT}/sniproxy" --version
}

cmd_all() {
  cmd_deps
  echo ""
  cmd_go
  if [[ -x "${GOLANG_DIR}/bin/go" ]]; then
    export PATH="${GOLANG_DIR}/bin:$PATH"
  fi
  echo ""
  cmd_build
}

usage() {
  cat <<EOF
Usage: $0 <command>

  deps   Install build deps: git, build-essential, curl, ca-certificates, pkg-config, libzstd1 (needs sudo)
  go     Install Go to ${GOLANG_DIR} matching the version in go.mod (Linux amd64/arm64, needs sudo)
  build  go mod download && go build ./cmd/sniproxy -> ./sniproxy
  all    run deps, go, and build in sequence

See UBUNTU.md for ports, firewall, systemd-resolved, and troubleshooting.
EOF
}

main() {
  case "${1:-}" in
    deps)  cmd_deps ;;
    go)    cmd_go ;;
    build) cmd_build ;;
    all)   cmd_all ;;
    -h|--help|help|'') usage ;;
    *)
      echo "error: unknown command: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
}

main "$@"
