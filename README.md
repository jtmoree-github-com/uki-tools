# UKI and MOK Workflow

Package: `uki-tools`

## Overview

**uki-tools** is a package for building, signing, and managing Unified Kernel Images (UKI) with Secure Boot support using Machine Owner Keys (MOK).

A **Unified Kernel Image (UKI)** is a single EFI executable that combines the kernel, initramfs, and kernel command line into one signed binary, simplifying secure boot workflows.

**Machine Owner Keys (MOK)** provide a way to enroll custom Secure Boot keys without modifying firmware or affecting the OEM key.

This package relies heavily on `ukify`.  For a detailed comparison, see [ukify.md](ukify.md).

### tl;dr;

1. install package
1. [key management](#uefi-key-management)
1. configure /etc/default/uki-tools
1. [build and sign uki images](#image-management)
1. test boot
1. enable automatic uki updates on kernel updates

```bash
./mok-manage.sh generate
./mok-manage.sh import
# reboot and complete MokManager enrollment
./mok-manage.sh status
# configure /etc/default/uki-tools
./uki-sync.sh
```

## Main Tools

- `mok-manage.sh`: manage Secure Boot MOK key and certificate lifecycle
- `uki-build.sh`: build and sign a UKI using an existing key/certificate
- `uki-sync.sh`: create/update UKIs for all currently installed kernels
- `uki-rolling.sh`: build/register latest-kernel rolling UKI entry
- `uki-refresh.sh`: automation helper used by package hooks

Installed hook targets:

- `/etc/kernel/postinst.d/zz-uki-tools`
- `/etc/initramfs/post-update.d/zz-uki-tools`
- `/usr/lib/kernel/install.d/90-uki-tools.install` (Fedora/kernel-install)

## UEFI key management

### 1) Create key and certificate

Generate once:

```bash
./mok-manage.sh generate
```

Optional custom paths:

```bash
./mok-manage.sh generate /root/secureboot-keys/MOK.key /root/secureboot-keys/MOK.crt /root/secureboot-keys/MOK.pem
```

### 2) Enroll certificate into MOK

```bash
./mok-manage.sh import
```

You will be prompted by `mokutil` to set a one-time enrollment password.
At next reboot, complete enrollment in MokManager.

### 3) Check Secure Boot / MOK state

```bash
./mok-manage.sh status
```

## Image management

See [options](./docs/options.md) file for details on modes.

### Synchronize UKI to system kernels

Sync all current kernels (recommended first run after keys are enrolled):

```bash
./uki-sync.sh
```

### Choose a refresh model

Use either `uki-sync.sh` or `uki-rolling.sh` to build images, sign them, and update EFI entries. Behavior is driven by defaults and settings in */etc/default/uki-tools*.

```bash
UKI_INSTALL_MODEL=sync        # sync | rolling
UKI_EFI_DIR=/boot/efi/EFI/custom
```

If `UKI_EFI_DIR` is unset, the default is distro-aware:
`/boot/efi/EFI/<distro-id>` (from `/etc/os-release` `ID`). If an existing
case-insensitive directory matches `ID` or a value from `ID_LIKE`, that
directory is used, so derivatives such as Kubuntu use an existing `ubuntu`
folder instead of creating a separate one.
`sync` and `rolling` labels use `<label-prefix> <kernel-source-name>` by default
and rolling appends a marker selected by `UKI_ROLLING_MARKER_MODE`
(`counter` default, `timestamp` optional).

### Automatic refresh on updates

After package installation, hooks will automatically refresh the signed UKI when:

- a new kernel is installed (`kernel/postinst.d`)
- an initrd is regenerated (`initramfs/post-update.d`)
- a kernel is added through `kernel-install` (Fedora path)

The hooks call `uki-refresh.sh`, which:

- skips entirely unless `UKI_AUTO=1` is set in `/etc/default/uki-tools`
- uses a lock file to avoid concurrent rebuild races
- dispatches to `uki-sync.sh` or `uki-rolling.sh` based on `UKI_INSTALL_MODEL`
- in `sync` mode, resets all uki images to match current kernels
- in `rolling` mode, adds the default boot kernel and optionally clean out old images

Automatic rebuild settings are persisted in
`/etc/default/uki-tools`:

```bash
UKI_AUTO=1                   # required to enable automatic hook refresh
UKI_LOCKDOWN_MODE=confidentiality
UKI_ALLOW_EMERGENCY_SHELL=0
UKI_INSTALL_MODEL=sync       # sync | rolling
UKI_ROLLING_MARKER_MODE=counter
```

### Only Build and sign UKI

If you only want these tools to build and sign but will manage EFI yourself, use *uki-build.sh*.  Don't enable UKI_AUTO!

The locations and labels used for the images will be different based on the distro and model chosen in */etc/default/uki-tools*.  The build command without arguments uses those settings and defaults.  

```bash
./uki-build.sh
```

Using explicit kernel and initrd paths instead of settings from /etc:

```bash
./uki-build.sh --kernel /boot/vmlinuz-$(uname -r) --initrd /boot/initrd.img-$(uname -r)
```

Using explicit key/cert paths:

```bash
./uki-build.sh <kernel> <initrd> /root/secureboot-keys/MOK.key /root/secureboot-keys/MOK.crt
```

`uki-build.sh` accepts either positional kernel/initrd arguments or `--kernel`/`--initrd` options.

## Packaging guides

- Fedora/RPM: [docs/packaging-rpm.md](./docs/packaging-rpm.md)
- Debian/Apt: [docs/packaging-debian.md](./docs/packaging-debian.md)

## Notes

- `uki-build.sh` does not generate key/cert.
- `uki-build.sh` does not import MOK certificates.
- `uki-build.sh` accepts DER or PEM certificate input and verifies the format.
- `uki-build.sh` signs with PEM; it regenerates missing PEM/DER sibling files as needed.
- `mok-manage.sh` maintains both DER and PEM certificate files.
- Hooks skip safely if key/cert are not present yet.
- Unsigned working images are removed after signing.
- Existing EFI entries are reconciled by label+loader.
- Duplicate/stale managed EFI entries are removed.
- Current prioritized EFI entry is activated and moved first in `BootOrder` only when needed.
- bash completion is installed for these utilities
