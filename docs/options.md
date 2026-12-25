# UKI TOOLS OPTIONS

## Table of contents

- [Model behavior](#model-behavior)
  - [Single](#single)
  - [Dual](#dual)
  - [Rolling](#rolling)
- [Hardened command-line defaults](#hardened-command-line-defaults)
- [Hook activation and refresh behavior](#hook-activation-and-refresh-behavior)
- [Kernel and initrd selection order](#kernel-and-initrd-selection-order)
- [Key and certificate options](#key-and-certificate-options)
- [Override precedence](#override-precedence)
- [Dry-run behavior](#dry-run-behavior)

## Model behavior

The location of images and labels in EFI are different based on the model chosen.

- Single UKI: `$UKI_EFI_DIR/<source-kernel-name>.efi`
- Dual UKIs: `$UKI_EFI_DIR/vmlinuz.efi` and `$UKI_EFI_DIR/vmlinuz.old.efi`
- Rolling UKIs: `$UKI_EFI_DIR/<source-kernel-name>-<timestamp>.efi`

### Single

- One persistent EFI entry.
- Signed UKI filename defaults to the source kernel basename with `.efi` (for example, `vmlinuz-7.3.0-15-generic.efi`).
- Default label also follows the source kernel basename unless `UKI_SINGLE_LABEL` (or `--label`) is explicitly set.

### Dual

- Always rebuilds current target (`vmlinuz` source kernel).
- Rebuilds old target (`vmlinuz.old` source kernel) only when old signed UKI does not already exist.
- Signed UKI targets are `vmlinuz.efi` and `vmlinuz.old.efi`.
- Default EFI entry labels are distro-aware:
  `<Distro> Kernel Current` and `<Distro> Kernel Old`.
- Labels can be overridden with `UKI_DUAL_CURRENT_LABEL` and `UKI_DUAL_OLD_LABEL`.

### Rolling

- Builds one signed UKI per run using source kernel name + timestamp: `vmlinuz-<version>-YYYYmmdd-HHMMSS.efi`.
- EFI entry label includes distro name + kernel + timestamp.
- Optional retention with `UKI_ROLLING_KEEP_COUNT`.

For managed entries, `uki-install.sh` reconciles existing EFI entries by
label/loader so configured labels are applied consistently without creating
duplicate labels for the same managed target.

The managed target is marked active and placed first in `BootOrder`. In dual
mode this means the `vmlinuz` entry is prioritized over `vmlinuz.old`.
The existing `BootOrder` is retained after the prioritized entry, with inactive
and unrelated entries not unnecessarily discarded.

`UKI_EFI_DIR` controls where `uki-build.sh` writes UKI artifacts and where
`uki-install.sh` looks for the default signed UKI.
If unset, the default is distro-aware:
`/boot/efi/EFI/<distro-id>` from `/etc/os-release` `ID`.

When `UKI_ROLLING_KEEP_COUNT` is set in `rolling` mode, old EFI entries are
deleted and their corresponding UKI files are removed.

Dual-mode paths and labels are also configurable with:
`UKI_KERNEL_BOOT_DIR`, `UKI_DUAL_CURRENT_FILE`, `UKI_DUAL_OLD_FILE`,
`UKI_DUAL_CURRENT_INITRD_FILE`, `UKI_DUAL_OLD_INITRD_FILE`,
`UKI_DUAL_CURRENT_LABEL`, and `UKI_DUAL_OLD_LABEL`.

## Hardened command-line defaults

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

## Hook activation and refresh behavior

- Hook refresh is active only when `UKI_AUTO=1` is set in `/etc/default/uki-tools`.
- If `UKI_AUTO` is unset or not `1`, hooks skip UKI workflow.
- Refresh calls `uki-install.sh` and passes kernel/initrd context from hooks.
- A lock file prevents concurrent refresh runs.

## Kernel and initrd selection order

- Explicit `--kernel` and `--initrd` take priority.
- Otherwise `--kver` resolves `/boot/vmlinuz-<kver>` and `/boot/initrd.img-<kver>`.
- Otherwise latest matching pair is autodetected.

## Key and certificate options

- `MOK_KEY_PATH` and `MOK_CERT_PATH` set signing paths.
- `MOK_KEY_DIR` controls default key directory behavior.
- Certificates can be DER or PEM input; signing uses PEM.

You can override key and certificate paths in `/etc/default/uki-tools`,
by setting `MOK_KEY_PATH` and `MOK_CERT_PATH` in the environment, or by passing
explicit `key cert` arguments.

## Override precedence

- CLI arguments override environment/config.
- Environment variables override `/etc/default/uki-tools`.
- `/etc/default/uki-tools` overrides built-in defaults.

## Dry-run behavior

- `--dry-run` prints build and EFI actions without mutating files or NVRAM.
- Reports whether EFI would be updated or unchanged.
