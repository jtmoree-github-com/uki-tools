# ukify and uki-tools: architecture and scope

This document explains architecture and boundaries.
For setup and day-to-day usage, see `README.md`.

## Purpose split

- **`ukify`** is a generic UKI construction/signing/inspection tool provided by systemd.
- **`uki-tools`** is an opinionated workflow layer around `ukify` for
  Secure Boot + MOK + automated refresh/install behavior.

`uki-tools` does not replace `ukify`; it orchestrates it.

## Component boundaries in uki-tools

- **`uki-build.sh`**
  - Builds/signs UKI artifacts.
  - Handles kernel cmdline hardening, key/cert validation, DER/PEM sibling handling.
  - Writes UKI files under `UKI_EFI_DIR`.
  - Does **not** modify EFI NVRAM entries.

- **`uki-install.sh`**
  - Manages UEFI boot entries and install model behavior.
  - Supports `single`, `dual`, and `rolling` models.
  - In `rolling` mode, optional retention cleanup removes both old entries and old UKI files.

- **`uki-refresh.sh`**
  - Hook orchestrator.
  - Enforces locking and delegates hook context to `uki-install.sh`.
  - Sources persisted config from `/etc/default/uki-tools`.

- **`mok-manage.sh`**
  - Manages key/cert lifecycle and MOK import/status.

## Control flow

1. Kernel/initramfs hook triggers `uki-refresh.sh`.
2. `uki-refresh.sh` loads config, enforces lock, and invokes `uki-install.sh`.
3. `uki-install.sh` applies selected install model and runs required build/install actions.

Manual operation can run `uki-build.sh` and `uki-install.sh` independently.

## Configuration ownership

`/etc/default/uki-tools` is the persistent control surface.

High-level groups:

- Build/signing and hardening (key/cert paths, lockdown/emergency-shell).
- Output location (`UKI_EFI_DIR` and related image paths).
- Install model and model-specific behavior (`single`, `dual`, `rolling`).

Environment variables override `/etc/default/uki-tools` for one-off runs.

## UEFI install models (design intent)

- **single**: one stable entry for the current signed UKI.
- **dual**: maintain entries tied to `vmlinuz` and `vmlinuz.old` when present.
- **rolling**: create timestamped entries/images; optional retention cap.

When rolling retention is configured, cleanup removes both stale NVRAM entries
and their corresponding UKI files.

## Capability boundary vs ukify

| Area | `ukify` | `uki-tools` |
|---|---|---|
| Core UKI assembly | Yes | Delegates to `ukify` |
| Generic advanced UKI sections/policies | Yes | Limited/opinionated exposure |
| MOK enrollment workflow | No | Yes (`mok-manage.sh`) |
| Debian hook orchestration | No | Yes (`uki-refresh.sh`) |
| UEFI install policy models | No | Yes (`uki-install.sh`) |

## Practical guidance

- Use **`ukify` directly** when you need low-level or advanced UKI composition
  outside this package’s opinionated workflow.
- Use **`uki-tools`** when you want integrated operational behavior:
  hardened build defaults, key/cert lifecycle integration, hook-driven refresh,
  and configurable UEFI install policy.
