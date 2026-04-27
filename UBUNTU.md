# sniproxy on Ubuntu

This guide covers installing and running [sniproxy](https://github.com/mosajjal/sniproxy) on **Ubuntu** (and generally Debian-based systems), including system requirements, common port conflicts, and **troubleshooting**. For generic usage, see the [README](README.md).

---

## Supported environments

- **Ubuntu**: 20.04 LTS, 22.04 LTS, 24.04 LTS, or later (x86_64 or arm64). Other Debian derivatives often work the same way.
- **Network**: A public IP (or a reachable private IP in front of a router with port forwarding) is typical for a DNS+proxy host.
- **Permissions**: Default listeners use **port 53** (DNS) and well-known ports **80** and **443** (HTTP/HTTPS), which on Linux are privileged (ports &lt; 1024). Run as `root` or a user granted `CAP_NET_BIND_SERVICE` (and ensure the process can read certs and any GeoIP files).

---

## System requirements (summary)

| What | Why |
|------|-----|
| **Linux** with **systemd** (standard on Ubuntu server/desktop) | Official installer script and examples assume systemd. |
| **curl** (or `wget`) | Downloading releases, GeoIP, installer. |
| **64-bit CPU** (amd64 or arm64) | Prebuilt release binaries. |
| **Open ports** (inbound) | **53/udp** (and optionally **53/tcp**), **80/tcp**, **443/tcp**; optional DoH/DoT/DoQ ports if you enable them. |
| **Build from source: Go** version **≥** the `go` line in **`go.mod`** | `go build` / `go test` — if your distro’s Go is older, use `./ubuntu-setup.sh go` or [go.dev/dl](https://go.dev/dl/). |
| **Firewall** | Allow the ports you use (ufw, cloud security groups, etc.). |

No separate runtime dependency stack is required for the static binary: **sniproxy is a single Go binary**.

---

## Four ways to install

### 1) Official one-line installer (binary + systemd)

Requires **root**; sets up `/opt/sniproxy`, a default config, and a `sniproxy` service:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/mosajjal/sniproxy/master/install.sh)
```

**Notes:**

- The script is **interactive** (stub DNS, DoT, domain list, etc.).
- On **ARM64 (aarch64)**, the sniproxy archive is `linux-arm64`, but the script currently downloads a **yq** build named `yq_linux_amd64`. If yq fails on arm64, install `yq` from the distro or from [mikefarah/yq releases](https://github.com/mikefarah/yq/releases) and edit config manually.

### 2) Release tarball (manual)

1. Open [releases](https://github.com/mosajjal/sniproxy/releases) and download `sniproxy-<tag>-linux-amd64.tar.gz` or `linux-arm64`.
2. Extract, place the `sniproxy` binary on your `PATH` or in `/opt/sniproxy/`.
3. Generate a config: `sniproxy --defaultconfig > config.yaml`
4. Run: `sniproxy --config config.yaml` (often via systemd; see *systemd* below).

### 3) Install with Go (no local clone)

```bash
go install github.com/mosajjal/sniproxy/v2@latest
```

Ensure `$(go env GOPATH)/bin` is on your `PATH`. You still need a **config file** and correct **port 53/80/443** setup.

### 4) Build from this repository (development)

```bash
sudo apt update
sudo apt install -y git build-essential curl ca-certificates

git clone https://github.com/mosajjal/sniproxy.git
cd sniproxy
go mod download
go build -v -o sniproxy ./cmd/sniproxy
./sniproxy --defaultconfig > config.yaml
# edit config.yaml, then e.g. sudo ./sniproxy --config config.yaml
```

**Tests and lint (optional, matches CI):**

```bash
go test -v -race ./...
go install github.com/golangci/golangci-lint/cmd/golangci-lint@latest
golangci-lint run
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the full dev workflow.

---

## Helper script in this repo

This repository includes [`ubuntu-setup.sh`](ubuntu-setup.sh) for a **non-interactive** path on Ubuntu:

- **`./ubuntu-setup.sh deps`** (needs `sudo`): installs `git`, `build-essential`, `curl`, `ca-certificates`.
- **`./ubuntu-setup.sh go`**: if Go is missing or too old for this module, downloads the Go toolchain (version aligned with `go.mod`) into `/usr/local/go` (requires `sudo` once).
- **`./ubuntu-setup.sh build`**: `go mod download` and `go build` for `cmd/sniproxy`.

```bash
chmod +x ubuntu-setup.sh
./ubuntu-setup.sh deps
./ubuntu-setup.sh go
./ubuntu-setup.sh build
./sniproxy --version
```

---

## Configuration

- **Defaults reference**: [cmd/sniproxy/config.defaults.yaml](cmd/sniproxy/config.defaults.yaml)
- **Generate a starting file**: `sniproxy --defaultconfig > config.yaml`
- **Environment overrides**: prefix `SNIPROXY_`, use `__` between nested keys (see README).

---

## Port 53 vs systemd-resolved (very common on Ubuntu)

Ubuntu often runs **systemd-resolved** with a **local stub** on `127.0.0.53:53`, which can block sniproxy from binding `0.0.0.0:53`.

**Option A – disable the stub and use a real upstream in `/etc/systemd/resolved.conf`:** (same idea as README; adjust `DNS=` to your resolver)

```bash
sudo sed -i 's/#DNS=/DNS=9.9.9.9/; s/#DNSStubListener=yes/DNSStubListener=no/' /etc/systemd/resolved.conf
sudo systemctl restart systemd-resolved
```

**Option B – do not use port 53 for sniproxy** (e.g. test lab): in `config.yaml` set e.g. `bind_dns_over_udp` to another port and point clients to that port (unusual for standard DNS; clients may need a forwarder or non-standard config).

**Option C – cloud VM**: if something else already uses 53, stop that service or use another instance.

**Verify** nothing else is listening on UDP 53:

```bash
ss -ulnp | grep ':53 '
# or: sudo lsof -iUDP:53 -P -n
```

---

## Firewall (ufw)

If `ufw` is enabled, allow the ports you need, for example:

```bash
sudo ufw allow 53/udp
sudo ufw allow 53/tcp    # if you enable DNS over TCP
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw allow 853/tcp   # if you enable DoT
sudo ufw reload
sudo ufw status
```

Cloud providers (AWS, GCP, Azure, Hetzner, etc.) have **separate** security group / network ACL rules: open the same ports there or traffic will not reach the host.

---

## systemd (manual unit example)

If you did not use `install.sh`, a minimal service can look like:

```ini
[Unit]
Description=sniproxy
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/local/bin/sniproxy --config /etc/sniproxy/config.yaml
Restart=on-failure
AmbientCapabilities=CAP_NET_BIND_SERVICE
# Or run as root; match your hardening policy.

[Install]
WantedBy=multi-user.target
```

Then:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now sniproxy
sudo journalctl -u sniproxy -f
```

(Adjust `ExecStart` and config path to your layout.)

---

## Docker

On Ubuntu, install Docker from Docker’s documentation or the distro, then (example from README):

```bash
docker run -d --pull always \
  -p 80:80 -p 443:443 -p 53:53/udp \
  -v "$(pwd)/config.yaml:/tmp/config.yaml" \
  ghcr.io/mosajjal/sniproxy:latest --config /tmp/config.yaml
```

**Host port 53** still conflicts with **systemd-resolved**; resolve that on the host *or* map a different host port. `--network host` on Linux avoids Docker NAT for DNS but has other trade-offs.

---

## Common issues and fixes

### `bind: address already in use` (port 80, 443, or 53)

- **80/443**: another web server (nginx, Apache, Caddy) is using the port. Stop the other service, or change `bind_http` / `bind_https` in the config and front sniproxy with a reverse proxy (more advanced).
- **53**: usually **systemd-resolved** or **dnsmasq** (see *Port 53* above).

### `permission denied` binding to 80/443/53

- Run with sufficient privileges, or use **capabilities** for low ports, or **change ports** in config for non-production tests.

### Service `active` but no logs in `journalctl`

- The [install.sh](install.sh) message notes: after major resolver changes, a **reboot** can help; also verify `log_level` in the YAML and `NO_COLOR` if you pipe logs to a file.
- If logging to a file, ensure the service user can write that path.

### Upstream or outbound failures (SOCKS, GeoIP, DoH)

- If **SOCKS5** is enabled, use **non-UDP** upstream DNS in the config (comment in [config.defaults.yaml](cmd/sniproxy/config.defaults.yaml) warns about this).
- **GeoIP** requires a valid **MMDB** path; if the file is missing, behaviour is “fail open” (see `acl.geoip` in defaults).
- **DoH/DoT** upstreams need correct URLs and working TLS on the machine (time sync, root CAs: `apt install ca-certificates`).

### `go: module requires go 1.xx`

- Install a **newer Go** from [go.dev/dl](https://go.dev/dl/) or use `./ubuntu-setup.sh go` in this repo, then re-run `go build`.

### Release download fails (curl, TLS, corporate proxy)

- `curl: (60) SSL certificate problem`: fix system time (`timedatectl`), update CA store, or proxy settings.
- Behind a proxy: export `https_proxy` / `HTTP_PROXY` as appropriate for `curl` and `go`.

### ARM64 and `install.sh` yq

- If the script’s bundled **yq** is the wrong arch, install **yq** for `linux_arm64` manually and set **YAML** (or env overrides) by hand; sniproxy itself is arch-matched in the script.

### Docker: DNS from LAN does not hit the container

- Default **bridge** publishing maps ports on the **host**; the host must not hold port 53 if you publish `53:53/udp`. For split-DNS or advanced setups, consider **host networking** (Linux-only) or run sniproxy **without** Docker on the host that owns the public IP.

---

## Security checklist (short)

- Exposing **recursive DNS to the world** is abuse-prone. Restrict **ACLs**, rate-limit at the network edge, and read [config.defaults.yaml](cmd/sniproxy/config.defaults.yaml) for domain / Geo / CIDR options.
- Keep the **host** patched (`apt upgrade`); for Docker, `pull` updated images.
- **TLS** for DoT/DoH/DoQ: use real certificates where clients validate them, or know the limits of self-signed for internal use only.

---

## See also

- [README](README.md) – overview, flags, env vars  
- [CONTRIBUTING.md](CONTRIBUTING.md) – build, test, lint  
- [install.sh](install.sh) – automated install script source  
