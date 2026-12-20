# UKI and MOK Workflow

For a detailed comparison of `ukify` and this package, see [ukify.md](ukify.md).

## Overview

**uki-tools** is a package for building, signing, and managing Unified Kernel Images (UKI) with Secure Boot support using Machine Owner Keys (MOK).

A **Unified Kernel Image (UKI)** is a single EFI executable that combines the kernel, initramfs, and kernel command line into one signed binary, simplifying secure boot workflows.

**Machine Owner Keys (MOK)** provide a way to enroll custom Secure Boot keys without modifying firmware or affecting the OEM key.

Package: `uki-tools`

### Main Tools

- `mok-manage.sh`: manage Secure Boot MOK key and certificate lifecycle
- `mkuki.sh`: build and sign a UKI using an existing key/certificate
- `uki-refresh.sh`: automation helper used by package hooks

## Scripts

- `mok-manage.sh`
- `mkuki.sh`
- `uki-refresh.sh`
- `kernel-postinst-uki`
- `initramfs-post-update-uki`

Installed hook targets:

- `/etc/kernel/postinst.d/zz-uki-tools`
- `/etc/initramfs/post-update.d/zz-uki-tools`

## Default key material paths

- Key directory: `/root/secureboot/keys`
- Private key: `/root/secureboot/keys/MOK.key`
- Certificate (DER, for MOK enrollment): `/root/secureboot/keys/MOK.crt`
- Certificate (PEM, for signing): `/root/secureboot/keys/MOK.pem`

`mkuki.sh` uses these as defaults, but you can override key and certificate
paths in `/etc/default/uki-tools`, by setting `MOK_KEY_PATH` and
`MOK_CERT_PATH` in the environment, or by passing explicit `key cert`
arguments.

## 1) Create key and certificate

Generate once:

```bash
./mok-manage.sh generate
```

Optional custom paths:

```bash
./mok-manage.sh generate /root/secureboot/keys/MOK.key /root/secureboot/keys/MOK.crt /root/secureboot/keys/MOK.pem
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
./mkuki.sh
```

Using explicit kernel and initrd paths:

```bash
./mkuki.sh --kernel /boot/vmlinuz-$(uname -r) --initrd /boot/initrd.img-$(uname -r)
```

Using explicit key/cert paths:

```bash
./mkuki.sh <kernel> <initrd> /root/secureboot/keys/MOK.key /root/secureboot/keys/MOK.crt
```

`mkuki.sh` accepts either positional kernel/initrd arguments or
`--kernel`/`--initrd` options.

Hardened command-line defaults:

```text
systemd.emergency_shell=0
lockdown=confidentiality
```

To allow emergency-shell access:

```bash
./mkuki.sh --allow-emergency-shell <kernel> <initrd>
```

Emergency-shell access is disabled by default. `--disable-emergency-shell`
is the explicit hardened switch; `--no-emergency-shell` is accepted as an
alias.

To choose a different kernel lockdown mode:

```bash
./mkuki.sh --lockdown=integrity <kernel> <initrd>
./mkuki.sh --lockdown=none <kernel> <initrd>
```

Supported lockdown modes are `none`, `integrity`, and `confidentiality`.
Confidentiality is the default. Options remove any conflicting
`lockdown=*` or `systemd.emergency_shell=*` values from `/proc/cmdline`
before adding the selected hardened values.

Outputs:

- Unsigned UKI: `/boot/efi/EFI/Linux/linux-unsigned.efi`
- Signed UKI: `/boot/efi/EFI/Linux/linux-signed.efi`
- Previous signed UKI (rotated): `/boot/efi/EFI/Linux/linux-signed-old.efi`

## 5) Automatic refresh on updates

After package installation, hooks will automatically refresh the signed UKI when:

- a new kernel is installed (`kernel/postinst.d`)
- an initrd is regenerated (`initramfs/post-update.d`)

The hooks call `uki-refresh.sh`, which:

- resolves the best kernel/initrd pair
- uses a lock file to avoid concurrent rebuild races
- calls `mkuki.sh` as the single build/sign implementation

Automatic rebuild settings are persisted in
`/etc/default/uki-tools`:

```bash
UKI_LOCKDOWN_MODE=confidentiality
UKI_ALLOW_EMERGENCY_SHELL=0
MOK_KEY_PATH=/root/secureboot/keys/MOK.key
MOK_CERT_PATH=/root/secureboot/keys/MOK.crt
```

Valid lockdown modes are `none`, `integrity`, and `confidentiality`.
Set `UKI_ALLOW_EMERGENCY_SHELL=1` only when emergency-shell access is
intentionally required.

## Notes

- `mkuki.sh` does not generate key/cert.
- `mkuki.sh` does not import MOK certificates.
- `mkuki.sh` requires a DER certificate input and verifies the format.
- `mkuki.sh` signs using the matching PEM sibling file (`.pem`) and regenerates it from DER when missing or invalid.
- `mok-manage.sh` maintains both DER and PEM certificate files.
- Hooks skip safely if key/cert are not present yet.

## Typical flow

```bash
./mok-manage.sh generate
./mok-manage.sh import
# reboot and complete MokManager enrollment
./mok-manage.sh status
./mkuki.sh /boot/vmlinuz-$(uname -r) /boot/initrd.img-$(uname -r)
# after this, hooks keep the UKI refreshed on kernel/initrd updates
```
