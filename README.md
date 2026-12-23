# UKI and MOK Workflow

For a detailed comparison of `ukify` and this package, see [ukify.md](ukify.md).

## Overview

**uki-tools** is a package for building, signing, and managing Unified Kernel Images (UKI) with Secure Boot support using Machine Owner Keys (MOK).

A **Unified Kernel Image (UKI)** is a single EFI executable that combines the kernel, initramfs, and kernel command line into one signed binary, simplifying secure boot workflows.

**Machine Owner Keys (MOK)** provide a way to enroll custom Secure Boot keys without modifying firmware or affecting the OEM key.

Package: `uki-tools`

### Main Tools

- `mok-manage.sh`: manage Secure Boot MOK key and certificate lifecycle
- `uki-build.sh`: build and sign a UKI using an existing key/certificate
- `uki-install.sh`: configure UEFI boot entry for the signed UKI
- `uki-refresh.sh`: automation helper used by package hooks

## Scripts

- `mok-manage.sh`
- `uki-build.sh`
- `uki-install.sh`
- `uki-refresh.sh`
- `kernel-postinst-uki`
- `initramfs-post-update-uki`

Installed hook targets:

- `/etc/kernel/postinst.d/zz-uki-tools`
- `/etc/initramfs/post-update.d/zz-uki-tools`

## Default key material paths

- Key directory: `/root/secureboot-keys`
- Private key: `/root/secureboot-keys/MOK.key`
- Certificate (DER, for MOK enrollment): `/root/secureboot-keys/MOK.crt`
- Certificate (PEM, for signing): `/root/secureboot-keys/MOK.pem`

`uki-build.sh`, `uki-refresh.sh`, and `mok-manage.sh` use these as defaults,
but you can override key and certificate paths in `/etc/default/uki-tools`,
by setting `MOK_KEY_PATH` and
`MOK_CERT_PATH` in the environment, or by passing explicit `key cert`
arguments.

## 1) Create key and certificate

Generate once:

```bash
./mok-manage.sh generate
```

Optional custom paths:

```bash
./mok-manage.sh generate /root/secureboot-keys/MOK.key /root/secureboot-keys/MOK.crt /root/secureboot-keys/MOK.pem
```

## 2) Enroll certificate into MOK

```bash
./mok-manage.sh import
```

You will be prompted by `mokutil` to set a one-time enrollment password.
At next reboot, complete enrollment in MokManager.

## 3) Check Secure Boot / MOK state

```bash
./mok-manage.sh status
```

## 4) Build and sign UKI

Using default kernel/initrd symlinks (`/boot/vmlinuz` and `/boot/initrd.img`)
and default key/cert paths:

```bash
./uki-build.sh
```

Using explicit kernel and initrd paths:

```bash
./uki-build.sh --kernel /boot/vmlinuz-$(uname -r) --initrd /boot/initrd.img-$(uname -r)
```

Using explicit key/cert paths:

```bash
./uki-build.sh <kernel> <initrd> /root/secureboot-keys/MOK.key /root/secureboot-keys/MOK.crt
```

`uki-build.sh` accepts either positional kernel/initrd arguments or
`--kernel`/`--initrd` options.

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
UKI_INSTALL_MODEL=dual        # single | dual | rolling
UKI_EFI_DIR=/boot/efi/EFI
UKI_SINGLE_LABEL="vmlinuz-<kernel-version>" # single mode; leave unset to use kernel image name
UKI_ROLLING_KEEP_COUNT=5      # rolling only; unset means no cleanup
```

Model behavior:

- `single`: one persistent EFI entry for a UKI named from the source kernel
  image (for example, `vmlinuz-7.3.0-15-generic.efi`)
- `dual`: always rebuilds the `vmlinuz` UKI target; rebuilds the
  `vmlinuz.old` UKI target only when the old UKI file does not exist,
  then creates missing EFI entries
- `rolling`: creates a timestamped UKI copy and EFI entry per run
  using the source kernel name and timestamp
  (`vmlinuz-<version>-YYYYmmdd-HHMMSS.efi`)

For managed entries, `uki-install.sh` reconciles existing EFI entries by
label/loader so configured labels are applied consistently without creating
duplicate labels for the same managed target.

The managed target is marked active and placed first in `BootOrder`. In dual
mode this means the `vmlinuz` entry is prioritized over `vmlinuz.old`.
The existing `BootOrder` is retained after the prioritized entry, with inactive
and unrelated entries not unnecessarily discarded.

`UKI_EFI_DIR` controls where `uki-build.sh` writes UKI artifacts and where
`uki-install.sh` looks for the default signed UKI.

In rolling mode, both the EFI file name and entry label use the source
kernel name (normally `vmlinuz-<version>`), followed by
`YYYYmmdd-HHMMSS`.

When `UKI_ROLLING_KEEP_COUNT` is set in `rolling` mode, old EFI entries are
deleted and their corresponding UKI files are removed.

Dual-mode paths and labels are also configurable with:
`UKI_KERNEL_BOOT_DIR`, `UKI_DUAL_CURRENT_FILE`, `UKI_DUAL_OLD_FILE`,
`UKI_DUAL_CURRENT_INITRD_FILE`, `UKI_DUAL_OLD_INITRD_FILE`,
`UKI_DUAL_CURRENT_LABEL`, and `UKI_DUAL_OLD_LABEL`.
In dual mode, UKI artifacts are built under `UKI_EFI_DIR` using the dual file
names, and EFI loader paths are derived from those file names.

Hardened command-line defaults:

```text
systemd.emergency_shell=0
lockdown=confidentiality
```

To allow emergency-shell access:

```bash
./uki-build.sh --allow-emergency-shell <kernel> <initrd>
```

Emergency-shell access is disabled by default. `--disable-emergency-shell`
is the explicit hardened switch; `--no-emergency-shell` is accepted as an
alias.

To choose a different kernel lockdown mode:

```bash
./uki-build.sh --lockdown=integrity <kernel> <initrd>
./uki-build.sh --lockdown=none <kernel> <initrd>
```

Supported lockdown modes are `none`, `integrity`, and `confidentiality`.
Confidentiality is the default. Options remove any conflicting
`lockdown=*` or `systemd.emergency_shell=*` values from `/proc/cmdline`
before adding the selected hardened values.

Outputs:

- Single UKI: `$UKI_EFI_DIR/<source-kernel-name>.efi`
- Dual UKIs: `$UKI_EFI_DIR/vmlinuz.efi` and `$UKI_EFI_DIR/vmlinuz.old.efi`
- Rolling UKIs: `$UKI_EFI_DIR/<source-kernel-name>-<timestamp>.efi`

Unsigned working images are removed after signing.

## 5) Automatic refresh on updates

After package installation, hooks will automatically refresh the signed UKI when:

- a new kernel is installed (`kernel/postinst.d`)
- an initrd is regenerated (`initramfs/post-update.d`)

The hooks call `uki-refresh.sh`, which:

- uses a lock file to avoid concurrent rebuild races
- calls `uki-install.sh` (which applies the configured mode and runs builds as needed)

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

## Notes

- `uki-build.sh` does not generate key/cert.
- `uki-build.sh` does not import MOK certificates.
- `uki-build.sh` accepts DER or PEM certificate input and verifies the format.
- `uki-build.sh` signs with PEM; it regenerates missing PEM/DER sibling files as needed.
- `mok-manage.sh` maintains both DER and PEM certificate files.
- Hooks skip safely if key/cert are not present yet.

## Typical flow

```bash
./mok-manage.sh generate
./mok-manage.sh import
# reboot and complete MokManager enrollment
./mok-manage.sh status
./uki-build.sh /boot/vmlinuz-$(uname -r) /boot/initrd.img-$(uname -r)
./uki-install.sh
# after this, hooks keep the UKI refreshed on kernel/initrd updates
```
