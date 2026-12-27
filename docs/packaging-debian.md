# Debian packaging and install

## Prerequisites

Install Debian runtime dependencies and packaging tools:

```bash
sudo apt update
sudo apt install efibootmgr initramfs-tools mokutil openssl sbsigntool systemd-ukify util-linux
sudo apt install build-essential debhelper dpkg-dev
```

## Build

From the repository root:

```bash
./scripts/build-deb.sh
```

Artifacts are written next to the repository directory (parent of the repo),
for example:

- `../uki-tools_<version>_all.deb`
- `../uki-tools_<version>_amd64.buildinfo`
- `../uki-tools_<version>_amd64.changes`

## Install

Install the generated package with apt:

```bash
sudo apt install ../uki-tools_<version>_all.deb
```

## Clean build artifacts

```bash
./scripts/build-deb.sh clean
```
