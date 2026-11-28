# Amun Lutris

**amun-lutris** is a plugin for [amun](https://github.com/GonzaloAlvarez/amun) that turns an x86_64 Ubuntu/Debian desktop into a Lutris gaming host: i386 multiarch, the GPU driver's **32-bit Vulkan/GL user-space** (NVIDIA twins kept in version lockstep with the amd64 driver), Lutris from the distro, gamemode, MangoHud, gamescope, and Lutris's global defaults — the games directory, GameMode on, and **the GPU every Vulkan game must render on** when the box has more than one.

It is the stack only. Games, prefixes and runners are the operator's business: Lutris 0.5.20+ runs Windows games with GE-Proton through `umu` inside the Steam Linux Runtime container, which it downloads on first use (never inside this role), so no system Wine is installed by default.

Why a plugin: the first target is `aeolus.lan` (Ubuntu 26.04, RTX 2060 driving the display + a GTX 1080 in a Thunderbolt eGPU). Everything here was done by hand once on the 23.10-era install and got lost across two release upgrades; the 32-bit NVIDIA libraries in particular silently drift from the amd64 driver and games then fail to create a Vulkan device.

---

## Usage

```bash
bash <(curl -fsSL https://go.gn.al/amun)   # amun core: sudo, trust, ufw, sshd, no snapd, Firefox from the PPA
amun lutris                                # this plugin
```

Or from a control host:

```bash
cd ~/dev/amun && ./deploy <host> -P lutris -u gonzalo -i ~/.ssh/gonzalo_main_private_key.pem
```

Idempotent on re-run. No reboot. Afterwards launch Lutris once from the desktop: it fetches its runtime, `umu` and GE-Proton (a few hundred MB, one time).

## What it does

1. Refuses anything that is not Debian-family **and x86_64**, before changing a thing (Wine games are x86; an accidental `amun lutris` on a Pi is a clean no-op failure).
2. Enables i386 multiarch (`dpkg --add-architecture i386`, apt refreshed only when that was new).
3. Installs the 32-bit user-space Wine games resolve on the host even under the container: `libvulkan1:i386 libgl1:i386 libgl1-mesa-dri:i386 mesa-vulkan-drivers:i386 libgamemode0:i386` plus the release's 32-bit gnutls (`libgnutls30t64:i386` or `libgnutls30:i386`, probed).
4. For every installed `libnvidia-gl-NNN:amd64`, asserts the archive has the `:i386` twin **at the identical version** and installs it pinned (`Multi-Arch: same` — apt moves both or neither afterwards). Refuses if the archive lags the installed amd64 (mirror mid-sync, `-proposed`, PPA). Mesa GPUs need nothing extra.
5. Dry-runs the package install and refuses if it would pull `snapd` or the archive's `firefox` snap shim, then installs `lutris gamemode mangohud gamescope vulkan-tools mesa-utils mesa-vulkan-drivers python3-evdev python3-pefile python3-protobuf` with recommends off (`libwine` deliberately left out).
6. Creates `~/Games` (Lutris's default install location).
7. Writes `~/.config/lutris/system.yml` by **merging managed keys over whatever is there**: `game_path`, `gamemode: true`, and — when a display GPU is known — `env.DXVK_FILTER_DEVICE_NAME` / `env.VKD3D_FILTER_DEVICE_NAME`. Lutris rewrites that file on every Preferences save (comments do not survive), so a marker edit cannot work; `to_nice_yaml` is deterministic, so re-runs are no-ops.
8. GPU filter (`lutris_gpu_filter: auto`): with `nvidia-smi` present, the GPU whose `display_active` is `Enabled` — the card that owns the monitor, always present, no cross-GPU copy of every frame. Independent of how many GPUs are plugged in today, so an absent eGPU changes nothing. Lutris's own "GPU" option only sets `DRI_PRIME=1`, useless between two NVIDIA cards; DXVK/VKD3D's substring filters are the right tool.
9. Post-run assert: `snapd` not installed, `firefox` not the `1:1snap` shim.

## Variables

| Var | Default | What |
|---|---|---|
| `lutris_user` | `ansible_facts['user_id']` | Owner of `~/Games` and the Lutris config. Never hardcoded: kora VMs log in as `admin`/`kora`, molecule as root. |
| `lutris_require_x86_64` | `true` | Refuse non-x86 hosts before any change. Molecule sets `false` (arm64 container) — the x86-only branches skip there regardless. |
| `lutris_games_dir` | `~/Games` | `system.yml game_path`. |
| `lutris_packages` | see defaults | The stack; recommends off. |
| `lutris_gamescope` | `auto` | gamescope when the release packages it (Debian 12, Ubuntu 25.04+; **not** 24.04); `true` to require, `false` to skip. Per-game toggle in Lutris, off by default. |
| `lutris_system_wine` / `lutris_system_wine_packages` | `false` / `wine wine32:i386 wine64 winetricks` | Opt-in distro Wine as a fallback runner. `winetricks` Depends on `wine`, which is why it lives here and not in the default set (Lutris ships its own winetricks). |
| `lutris_i386_packages` | see defaults | 32-bit Vulkan/GL/gamemode user-space. |
| `lutris_i386_gnutls` | `auto` | `libgnutls30t64:i386` if apt knows it, else `libgnutls30:i386`; a string forces one; `false` skips. |
| `lutris_nvidia_i386` | `true` | Pair every `libnvidia-gl-NNN:amd64` with its `:i386` twin at the same version. |
| `lutris_gpu_filter` | `auto` | `auto` = display GPU via `nvidia-smi`; a string = that substring; `false` = leave `env` alone. |
| `lutris_enable_gamemode_default` | `true` | `system.yml gamemode: true`. |
| `lutris_forbidden_packages` | `[snapd]` | Dry-run guard + post-assert. |

`amun lutris` passes no `-e`; set variables by editing `roles/lutris/defaults/main.yml` in a local tree and running with `AMUN_REPO=<dir>`.

## Known quirks

- **First Lutris launch downloads** its runtime, `umu` and GE-Proton — hundreds of MB. The role never runs Lutris; the e2e sets `LUTRIS_SKIP_INIT=1` to skip exactly that.
- **`system.yml` loses the header** the first time Lutris saves Preferences; the managed keys survive because Lutris round-trips them. The first run on a Lutris-written file reorders keys once (`to_nice_yaml` sorts); after that, `changed=0`.
- **eGPU absent or present** makes no difference: the filter names the display GPU, which never goes away. Never set `lutris_gpu_filter` to the eGPU's name — DXVK fails to create a device when the filter matches nothing.
- **NVIDIA from `-proposed` or a PPA**: the role refuses to install an i386 twin at a different version than the amd64. Wait for the archive or pin the amd64 back.
- **`lutris_system_wine`** only if an installer insists on a classic Wine prefix; GE-Proton's WoW64 runs 32-bit installers (Inno Setup and friends) without it.
- **Wayland**: Lutris is a native GTK client; games run through XWayland. gamescope on NVIDIA under Wayland is best-effort and per-game, off by default.
- **`lutris` lives in `/usr/games`**, which is on Debian/Ubuntu login PATHs but not necessarily in a bare `ssh host cmd` — the checks here use the absolute path.
- **Debian keeps `lutris` in `contrib`** (Ubuntu: `multiverse`, on by default). The role refuses with that message when apt has no candidate; molecule's `prepare.yml` enables `contrib` in the container as a fixture.

## Supported Platforms

| Platform | Method |
|---|---|
| Ubuntu 26.04 Desktop x86_64, NVIDIA 580 (target: `aeolus.lan`) | `apt`; i386 + NVIDIA twins + GPU filter all active |
| Ubuntu 24.04+ / Debian 12+ x86_64, Mesa GPU (VMs) | `apt`; i386 active, NVIDIA block skips, no filter |
| Debian 12 arm64 (molecule container) | arch-neutral parts only, `lutris_require_x86_64: false` |
| Anything else (Raspberry Pi, Arch, macOS) | **clean refusal**, nothing changed |

## Testing — verification is the deliverable

See `homelab/CLAUDE.md` "Provisioning verification" (four layers; `rpid11.lan` is the only real testbed). Graphical roles need a **screenshot**: no screenshot, no done.

### Layer 1 — `./molecule` (Docker, ~5 min)

```bash
PATH="/opt/homebrew/opt/python@3.12/libexec/bin:$PATH" ./molecule test   # ansible-core needs ≤3.14 here
./molecule converge && ./molecule verify                                  # iterate
```

Debian 12 systemd container (arm64 on Apple Silicon). Success = `PLAY RECAP failed=0`, idempotence `changed=0`, `verify.yml` green: the stack installed, `lutris --version` answers headless, `~/Games`, `system.yml` carries `game_path` + `gamemode: true` and no GPU filter, and snapd / system Wine / NVIDIA packages absent. The i386 and NVIDIA branches skip on arm64 — Layer 2 and 4 own them.

### Layer 2 — `./test` (kora VM, amd64, ~15 min, billable)

```bash
KORA_BIN=~/dev/kora/kora AMUN_CORE=~/dev/amun DEBUG=1 ./test ubuntu --cloud --yes
# second terminal, once the harness prints its KORA_HOME:
KORA_HOME=<printed> ~/dev/kora/kora copy vm:/tmp/lutris-l2.png ./lutris-l2.png
```

The wrapper stages amun core + this plugin and converges `amun`, then `amun lutris` on the noble amd64 guest of the `kvm` devbox; `amun/test --post` runs `tests/vm-e2e.sh` inside the VM: host assertions, the NVIDIA pair check (skipped on the GPU-less VM), `vulkaninfo` (llvmpipe), then **Lutris launched headless under Xvfb** with the runtime download skipped, a window-tree check, and a root screenshot `/tmp/lutris-l2.png` that must be 1600x1000 and not blank, with no "`<arch> <lib> missing (needed by …)`" in Lutris's own 32/64-bit library check. Evidence to quote in commits: the `EVIDENCE` lines and `[e2e] PASS`, plus the PNG.

The local `./test ubuntu` (arm64 tart) is refused by the wrapper on purpose: the role would refuse the guest and the harness would count that as a failed platform. The refusal path is Layer 3.

**Visual checklist** (Layer 2 PNG + the target host):

1. ☑ `lutris-l2.png` shows the Lutris main window (header bar, sidebar, empty library) on the Xvfb root.
2. ☑ On the target: Lutris opens from the desktop; Preferences → Global options shows Game directory `~/Games`, GameMode on, and the two `*_FILTER_DEVICE_NAME` entries naming the display GPU.
3. ☑ Preferences → Runners → Wine: GE-Proton (Latest) is the default.
4. ☑ `mangohud vkcube` shows the HUD and names the display GPU.
5. ☑ Add game → Wine → first run fetches `umu` + GE-Proton without error.

Capture screenshots (PrtSc on the target, `scp` back).

### Layer 3 — `rpid11.lan` (the refusal)

```bash
ssh rpid11.lan amun lutris        # must fail at "amun-lutris needs an x86_64 host" with nothing changed
./verify --host rpid11.lan        # non-x86 branch: lutris ABSENT, i386 NOT enabled → PASS
```

### Layer 4 — `./verify`

```bash
./verify --host aeolus.lan        # all PASS after rollout (two GPUs → filter checks active)
./verify --host <vm>              # Mesa host: NVIDIA section SKIPs
```

Pure shell PASS/FAIL/SKIP list: i386, packages (64- and 32-bit), `lutris --version`, every `libnvidia-gl-NNN` amd64/i386 pair at one version, 32-bit `libGLX_nvidia.so.0`, `vulkaninfo` sees NVIDIA, `~/Games`, `system.yml` keys, the GPU filter equals the `display_active` GPU, and the negatives (snapd, firefox shim, system Wine unless `--system-wine`).

## License

GNU GENERAL PUBLIC LICENSE
Version 3, 29 June 2007

Copyright (c) 2026 Gonzalo Alvarez

This program is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.

This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
