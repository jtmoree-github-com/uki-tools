# ukify and uki-tools

## Overview

`ukify` is the systemd utility that builds a Unified Kernel Image (UKI).
It combines a Linux kernel, initrd, kernel command line, and optional PE
sections into a single EFI executable.

`uki-tools` is a package that provides a complete MOK and UKI
workflow around `ukify`. It manages signing keys and certificates, calls
`ukify` and `sbsign`, maintains UKI output files, creates an EFI boot entry,
and rebuilds the UKI after kernel or initrd updates.

The package does not replace `ukify`. Its main build script delegates UKI
assembly to `ukify`:

```sh
ukify build \
  --linux="$kernel" \
  --initrd="$initrd" \
  --cmdline="$(cat /proc/cmdline)" \
  --output="$img"
```

## What a UKI contains

A UKI is a PE/EFI executable containing the components required to start Linux.
A typical UKI includes:

- Linux kernel
- initrd or initial RAM filesystem
- kernel command line
- OS release information
- optional Secure Boot Advanced Targeting (SBAT) information
- optional TPM PCR policy or profile information
- optional device tree, splash image, and firmware

Combining these components into one EFI image gives UEFI firmware and EFI
boot managers a single signed object to boot.

## ukify

`ukify` is a general-purpose UKI assembly and inspection tool.

Its primary commands are:

- `ukify build` to assemble a UKI
- `ukify genkey` to generate signing material
- `ukify inspect` to inspect a UKI

`ukify build` accepts the kernel, initrd, command line, output path, and many
optional PE sections and signing options. It can accept kernel and initrd
separate from the command line and can use a configuration file.

`ukify` also supports more advanced features, including:

- kernel and PCR signing
- TPM PCR profile and signature sections
- SBAT policy information
- device trees and hardware-ID information
- embedded splash images
- custom EFI architecture and systemd stub selection
- signing-engine and signing-provider configuration
- `sbsign`, `pesign`, or `systemd-sbsign`

These are general capabilities of `ukify`; they are not all exposed by the
`mkuki.sh` wrapper in `uki-tools`.

`ukify` does not itself provide a MOK enrollment workflow. It builds and, if
configured, signs the UKI, but it is not responsible for the surrounding
Linux package hooks or EFI boot configuration.

## uki-tools

The `uki-tools` package provides a specific Secure Boot workflow:

1. Generate an RSA private key and matching X.509 certificate.
2. Convert the MOK certificate to DER and PEM representations.
3. Queue the DER certificate for MOK enrollment.
4. Build an unsigned UKI with `ukify`.
5. Sign the UKI with `sbsign`.
6. Rotate the previous signed UKI.
7. Create an EFI NVRAM boot entry when it is missing.
8. Refresh the UKI after kernel or initrd updates.

The package includes:

- `mok-manage.sh`: generates and imports MOK signing material and reports status
- `mkuki.sh`: validates inputs, runs `ukify`, signs the UKI, rotates outputs,
  and creates an EFI boot entry
- `uki-refresh.sh`: resolves a kernel/initrd pair and rebuilds it under a lock
- `kernel-postinst-uki`: refreshes the UKI after a kernel package update
- `initramfs-post-update-uki`: refreshes the UKI after initrd regeneration

## Key and certificate handling

By default, `uki-tools` uses:

| Purpose | Default path |
|---|---|
| Private signing key | `/root/secureboot/keys/MOK.key` |
| DER certificate for MOK enrollment | `/root/secureboot/keys/MOK.crt` |
| PEM certificate for signing | `/root/secureboot/keys/MOK.pem` |

These are defaults. You can override key and certificate paths in
`/etc/default/uki-tools`, by passing explicit `key cert` arguments to
`mkuki.sh`, or by setting `MOK_KEY_PATH` and `MOK_CERT_PATH`.

The DER and PEM files contain the same certificate, but different encodings:

- **DER** is used by `mokutil --import`.
- **PEM** is accepted by `sbsign`.

`mok-manage.sh generate` creates all of the default key material.
`mok-manage.sh import` validates the DER certificate and asks `mokutil` to
queue its enrollment. The enrollment itself is completed in MokManager at the
next reboot.

`mkuki.sh` does not generate or enroll signing material. It requires an existing
private key and DER certificate and derives the PEM certificate path by
replacing the certificate file suffix with `.pem`. If the PEM file is missing
or invalid, `mkuki.sh` regenerates it from the DER certificate automatically.

## Build and signing workflow

The normal `uki-tools` workflow is:

```sh
mok-manage.sh generate
mok-manage.sh import
# Reboot and complete enrollment in MokManager.
mok-manage.sh status

mkuki.sh /boot/vmlinuz-<version> /boot/initrd.img-<version>
```

`mkuki.sh` defaults to `/boot/vmlinuz` and `/boot/initrd.img` when kernel and
initrd are not provided. You can also pass them via options:

```sh
mkuki.sh --kernel /boot/vmlinuz-<version> --initrd /boot/initrd.img-<version>
```

The build script:

1. Resolves bare kernel and initrd names under `/boot`.
2. Validates the kernel, initrd, private key, and DER certificate.
3. Derives and validates the PEM certificate.
4. Runs `ukify build` using the current `/proc/cmdline`.
5. Writes the unsigned UKI to `/boot/efi/EFI/Linux/linux-unsigned.efi`.
6. Moves a previous signed UKI to `linux-signed-old.efi`.
7. Signs the unsigned UKI as `linux-signed.efi`.
8. Creates a persistent EFI boot entry named `UKI Direct` if absent.
9. Bakes hardened kernel command-line parameters into the UKI.

The unsigned output is useful for confirming that the UKI was assembled, but
the signed output is the one intended for Secure Boot.

## Hardened command-line defaults

By default, `mkuki.sh` adds the following parameters to the UKI command line:

```text
systemd.emergency_shell=0
lockdown=confidentiality
```

The emergency-shell setting prevents systemd from starting an interactive
emergency shell by default. The kernel lockdown setting is the default
`confidentiality` mode.

The scripts remove conflicting `lockdown=*` and
`systemd.emergency_shell=*` values inherited from `/proc/cmdline`, then add
the selected values so that the UKI has an unambiguous result.

### Emergency shell

Emergency-shell access is disabled by default. It can be enabled explicitly:

```sh
mkuki.sh --allow-emergency-shell <kernel> <initrd>
```

`--disable-emergency-shell` keeps the hardened default explicitly.
`--no-emergency-shell` is accepted as an alias.

### Kernel lockdown mode

The lockdown parameter supports these modes:

| Mode | Meaning |
|---|---|
| `none` | No kernel lockdown |
| `integrity` | Prevent modification of the running kernel and signed/verified code |
| `confidentiality` | Integrity protections plus stronger restrictions on reading confidential kernel memory and hardware secrets |

Select a mode explicitly:

```sh
mkuki.sh --lockdown=none <kernel> <initrd>
mkuki.sh --lockdown=integrity <kernel> <initrd>
mkuki.sh --lockdown=confidentiality <kernel> <initrd>
```

If no lockdown option is supplied, `mkuki.sh` defaults to:

```text
lockdown=confidentiality
```

## Automatic refresh

The Debian package installs refresh hooks in:

- `/etc/kernel/postinst.d/zz-uki-tools`
- `/etc/initramfs/post-update.d/zz-uki-tools`

The kernel hook provides the installed kernel version or image to
`uki-refresh.sh`. The initramfs hook provides the generated initrd.
`uki-refresh.sh` resolves the latest matching kernel/initrd pair when an exact
pair is not provided.

Before rebuilding, it:

- verifies that the default key and certificate exist
- verifies that the resolved kernel and initrd exist
- acquires `/run/lock/luks-root-smartcard-uki.lock`
- skips the rebuild if another build already holds the lock
- calls `mkuki.sh` with the default key and certificate

Automatic rebuilds persist their settings in `/etc/default/uki-tools`:

```sh
UKI_LOCKDOWN_MODE=confidentiality
UKI_ALLOW_EMERGENCY_SHELL=0
MOK_KEY_PATH=/root/secureboot/keys/MOK.key
MOK_CERT_PATH=/root/secureboot/keys/MOK.crt
```

Edit this file to change automatic rebuild behavior. Environment variables
take precedence over the persisted file for manual invocations and testing:

- `UKI_LOCKDOWN_MODE=none|integrity|confidentiality`
- `UKI_ALLOW_EMERGENCY_SHELL=0|1`
- `MOK_KEY_PATH=/path/to/MOK.key`
- `MOK_CERT_PATH=/path/to/MOK.crt`

This is the background automation supplied by `uki-tools`; `ukify` itself has
no package-hook or kernel-update integration.

## Comparison

| Area | `ukify` | `uki-tools` |
|---|---|---|
| Primary purpose | Build, sign, generate, and inspect UKIs | Operate a complete MOK and UKI update workflow |
| UKI assembly | Core implementation | Delegates assembly to `ukify` |
| Kernel/initrd input | Explicit command options | `mkuki.sh` arguments or automatic pair resolution |
| Kernel command line | Configurable through `ukify` | Uses the current `/proc/cmdline` |
| Signing | Optional `ukify` integration | Separate `sbsign` invocation |
| Key generation | `ukify genkey` | `mok-manage.sh generate` |
| MOK enrollment | Not provided | `mok-manage.sh import` via `mokutil` |
| Certificate handling | Signing-tool dependent | Manages DER and PEM representations |
| EFI boot entry | Not provided | Creates `UKI Direct` with `efibootmgr` |
| Previous-image fallback | Caller responsibility | Moves the signed image to `linux-signed-old.efi` |
| Concurrent builds | Caller responsibility | Protected by `flock` |
| Package update hooks | Not provided | Kernel and initramfs post-update hooks |
| PCR policies and profiles | Supported | Not currently configurable through `mkuki.sh` |
| Custom sections | Extensive support | Wrapper uses only kernel, initrd, command line, and output |

## Practical guidance

Use `ukify` directly when you need to construct or inspect a UKI outside this
package, require a custom `ukify` configuration, or need to configure advanced
PCR, profile, SBAT, or PE-section behavior.

Use `uki-tools` when you want a conventional Ubuntu/Debian installation to:

- maintain MOK signing material
- rebuild after kernel or initrd changes
- sign a fixed UKI layout
- keep a previous signed UKI
- create and reuse a direct EFI boot entry

For the wrapper's supported workflow, `ukify` is the UKI builder and
`uki-tools` supplies the surrounding lifecycle and automation.
