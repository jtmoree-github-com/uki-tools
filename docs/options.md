# UKI TOOLS OPTIONS

## Table of contents

- [Model behavior](#model-behavior)
- [EFI naming and retention](#efi-naming-and-retention)
- [Commands](#commands)
- [Hardened command-line defaults](#hardened-command-line-defaults)
- [Hook activation and refresh behavior](#hook-activation-and-refresh-behavior)
- [Kernel and initrd selection](#kernel-and-initrd-selection)
- [Key and certificate options](#key-and-certificate-options)
- [Override precedence](#override-precedence)
- [Important config keys](#important-config-keys)
- [Dry-run behavior](#dry-run-behavior)

## Model behavior

`UKI_INSTALL_MODEL` controls refresh dispatch:

- `sync`: reconcile UKIs for all currently resolvable kernels
- `rolling`: build/register a latest-kernel timestamped UKI entry

`uki-refresh.sh` dispatches to:

- `uki-sync.sh` when model is `sync`
- `uki-rolling.sh` when model is `rolling`

## EFI naming and retention

`UKI_EFI_DIR` controls where UKI artifacts are written.
If unset, the default is distro-aware:
`/boot/efi/EFI/<distro-id>` from `/etc/os-release` `ID`.

Default label prefix is distro name from `/etc/os-release` `NAME`, and can be
overridden with `UKI_BOOT_LABEL` or `--label`.

- `sync` images are deterministic per kernel version:
  `vmlinuz-<kver>.efi`
- `rolling` images are timestamped:
  `vmlinuz-<kver>-YYYYmmdd-HHMMSS.efi`

In `rolling` mode, `UKI_ROLLING_KEEP_COUNT` controls retention. Old managed EFI
entries are removed and their timestamped rolling UKI files are pruned.

## Commands

- `uki-sync.sh`  
  Sync workflow for first-time setup and full reconciliation.

- `uki-rolling.sh`  
  Rolling workflow that creates timestamped entries/files.

- `uki-build.sh`  
  Build/sign implementation used by both workflows.

## Hardened command-line defaults

`uki-build.sh` default cmdline hardening:

```text
systemd.emergency_shell=0
lockdown=confidentiality
```

To allow emergency shell access:

```bash
./uki-build.sh --allow-emergency-shell <kernel> <initrd>
```

To explicitly keep emergency shell disabled:

```bash
./uki-build.sh --disable-emergency-shell <kernel> <initrd>
```

(`--no-emergency-shell` is accepted as an alias.)

To choose lockdown mode:

```bash
./uki-build.sh --lockdown=integrity <kernel> <initrd>
./uki-build.sh --lockdown=none <kernel> <initrd>
```

Supported values are `none`, `integrity`, and `confidentiality`.

## Hook activation and refresh behavior

- Hook refresh is active only when `UKI_AUTO=1` is set in `/etc/default/uki-tools`.
- If `UKI_AUTO` is unset or not `1`, hooks skip UKI workflow.
- A lock file prevents concurrent refresh runs (default: `/run/lock/uki-tools.lock`,
  override with `UKI_LOCK_FILE`).
- In `rolling` mode, hook-triggered refresh processes only the default boot kernel by default.
  Set `UKI_REFRESH_ALL_KVERS=1` to process all kernel versions during hook runs.

## Kernel and initrd selection

Resolver candidates (default):

- Kernels: `/boot/vmlinuz-__KVER__`, `/usr/lib/modules/__KVER__/vmlinuz`
- Initrds: `/boot/initrd.img-__KVER__`, `/boot/initramfs-__KVER__.img`

Selection order:

- Explicit `--kernel`/`--initrd`
- Otherwise `--kver`
- Otherwise resolver default pair
- Otherwise latest matching pair

Rescue kernels are fallback candidates and do not take precedence over non-rescue kernels when both are available.

Override resolver behavior in `/etc/default/uki-tools`:

- `UKI_KERNEL_CANDIDATES`
- `UKI_INITRD_CANDIDATES`
- `UKI_KERNEL_GLOBS`
- `UKI_KERNEL_PAIR_LIB`

## Key and certificate options

- `MOK_KEY_PATH` and `MOK_CERT_PATH` set signing paths.
- `MOK_KEY_DIR` controls default key directory behavior.
- Certificates can be DER or PEM input; signing uses PEM.

You can provide key/cert via:

- explicit CLI args (`uki-build.sh <kernel> <initrd> [key] [cert]`)
- environment (`MOK_KEY_PATH`, `MOK_CERT_PATH`)
- `/etc/default/uki-tools`

## Override precedence

- CLI arguments override environment/config.
- Environment variables override `/etc/default/uki-tools`.
- `/etc/default/uki-tools` overrides built-in defaults.

## Important config keys

- `UKI_INSTALL_MODEL=sync|rolling`
- `UKI_AUTO=1`
- `UKI_LOCK_FILE=/run/lock/uki-tools.lock`
- `UKI_EFI_DIR=/boot/efi/EFI/<distro-id>`
- `UKI_ROLLING_KEEP_COUNT=<n>`
- `MOK_KEY_PATH=...`
- `MOK_CERT_PATH=...`
- `UKI_KERNEL_CANDIDATES=...`
- `UKI_INITRD_CANDIDATES=...`
- `UKI_KERNEL_GLOBS=...`

## Dry-run behavior

- `uki-sync.sh --dry-run`
- `uki-rolling.sh --dry-run`

Dry-run prints build/EFI actions without mutating files or NVRAM.
