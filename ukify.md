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

- **`uki-sync.sh`**
  - Sync workflow for reconciling all current kernel UKIs/entries.

- **`uki-rolling.sh`**
  - Rolling workflow for adding timestamped latest-kernel UKIs/entries.
  - Optional retention cleanup removes both old entries and old UKI files.

- **`uki-refresh.sh`**
  - Hook orchestrator.
  - Enforces locking and delegates hook context to `uki-sync.sh`/`uki-rolling.sh`.
  - Sources persisted config from `/etc/default/uki-tools`.

- **`mok-manage.sh`**
  - Manages key/cert lifecycle and MOK import/status.

## Control flow

1. Kernel/initramfs hook triggers `uki-refresh.sh`.
2. `uki-refresh.sh` loads config, enforces lock, and dispatches by `UKI_INSTALL_MODEL`.
3. Selected workflow script (`uki-sync.sh` or `uki-rolling.sh`) runs required actions.

Manual operation can run `uki-build.sh`, `uki-sync.sh`, and `uki-rolling.sh` independently.

## Configuration ownership

`/etc/default/uki-tools` is the persistent control surface.

High-level groups:

- Build/signing and hardening (key/cert paths, lockdown/emergency-shell).
- Output location (`UKI_EFI_DIR` and related image paths).
- Install model and model-specific behavior (`sync`, `rolling`).

Environment variables override `/etc/default/uki-tools` for one-off runs.

## UEFI install models (design intent)

- **sync**: reconcile UKIs/entries for all currently installed kernels.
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
| UEFI install policy models | No | Yes (`uki-sync.sh`, `uki-rolling.sh`) |

## Practical guidance

- Use **`ukify` directly** when you need low-level or advanced UKI composition
  outside this package’s opinionated workflow.
- Use **`uki-tools`** when you want integrated operational behavior:
  hardened build defaults, key/cert lifecycle integration, hook-driven refresh,
  and configurable UEFI install policy.
