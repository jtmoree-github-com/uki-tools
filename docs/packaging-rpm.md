# RPM packaging and install (Fedora 45)

## Prerequisites

Install the RPM runtime dependencies and build toolchain:

```bash
sudo dnf install efibootmgr mokutil openssl sbsigntools systemd-ukify util-linux rpm-build
```

`scripts/build-rpm.sh` will fail fast if `rpmbuild` is not present.

## Build

From the repository root:

```bash
./scripts/build-rpm.sh
```

Artifacts are written under:

- `.rpmbuild/RPMS/`
- `.rpmbuild/SRPMS/`

## Install

Install the generated RPM:

```bash
sudo dnf install .rpmbuild/RPMS/noarch/uki-tools-<version>-1.fc45.noarch.rpm
```

The package installs a default config file at:

- `/etc/default/uki-tools`

If the package is unsigned and your policy blocks it, use a local install override:

```bash
sudo dnf install --nogpgcheck .rpmbuild/RPMS/noarch/uki-tools-<version>-1.fc45.noarch.rpm
```

## Clean build artifacts

```bash
./scripts/build-rpm.sh clean
```
