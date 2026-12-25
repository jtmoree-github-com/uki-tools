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
./uki-install.sh
```

## Main Tools

- `mok-manage.sh`: manage Secure Boot MOK key and certificate lifecycle
- `uki-build.sh`: build and sign a UKI using an existing key/certificate
- `uki-install.sh`: configure UEFI boot entry for the signed UKI
- `uki-refresh.sh`: automation helper used by package hooks

Installed hook targets:

- `/etc/kernel/postinst.d/zz-uki-tools`
- `/etc/initramfs/post-update.d/zz-uki-tools`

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

### Easy Button

The *uki-install.sh* script will build images, sign them, and setup EFI for you.   Behavior is driven by defaults and settings in */etc/default/uki-tools*.

Install or refresh the UEFI boot entry for the signed UKI:

```bash
./uki-install.sh
```

Preview actions without changing files or EFI NVRAM:

```bash
./uki-install.sh --dry-run
```

UEFI install behavior is controlled by `/etc/default/uki-tools`:

```bash
UKI_AUTO=1                   # required to enable automatic hook refresh
UKI_INSTALL_MODEL=rolling     # dual | rolling
UKI_EFI_DIR=/boot/efi/EFI/ubuntu
UKI_DISTRO_TOKEN=ubuntu       # optional override for distro-derived defaults
UKI_DISTRO_NAME=Ubuntu        # optional label prefix override
UKI_ROLLING_KEEP_COUNT=5      # rolling only; unset means no cleanup
```

If `UKI_EFI_DIR` is unset, the default is distro-aware:
`/boot/efi/EFI/<distro-id>` (from `/etc/os-release` `ID`).
Dual and rolling labels use `<label-prefix> <kernel-source-name>` by default
(`rolling` also appends timestamp). The default label prefix is distro name.

### Automatic refresh on updates

After package installation, hooks will automatically refresh the signed UKI when:

- a new kernel is installed (`kernel/postinst.d`)
- an initrd is regenerated (`initramfs/post-update.d`)

The hooks call `uki-refresh.sh`, which:

- uses a lock file to avoid concurrent rebuild races
- calls `uki-install.sh` (which applies the configured mode and runs builds as needed)
- skips entirely unless `UKI_AUTO=1` is set in `/etc/default/uki-tools`

Automatic rebuild settings are persisted in
`/etc/default/uki-tools`:

```bash
UKI_LOCKDOWN_MODE=confidentiality
UKI_ALLOW_EMERGENCY_SHELL=0
MOK_KEY_PATH=/root/secureboot-keys/MOK.key
MOK_CERT_PATH=/root/secureboot-keys/MOK.crt
```

Valid lockdown modes are `none`, `integrity`, and `confidentiality`.
Set `UKI_ALLOW_EMERGENCY_SHELL=1` only when emergency-shell access is
intentionally required.

### Only Build and sign UKI

If you only want these tools to build and sign but will manage EFI yourself, use *uki-build.sh*.  Don't enable UKI_AUTO!

The locations and labels used for the images will be different based on the model chosen in */etc/default/uki-tools*.  The build command without arguments uses those settings and defaults.  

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

## Bash completion

Bash completion is installed for `uki-install.sh`, `uki-build.sh`, and
`mok-manage.sh`. It completes long options, modes, lockdown values, kernel
versions, and file paths.

Completion bindings are registered for both command names and installed paths
under `/usr/sbin/*.sh`.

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
