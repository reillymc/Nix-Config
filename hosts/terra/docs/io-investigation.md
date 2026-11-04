# terra IO Performance Investigation

Working document: data points, diagnosis, and remediation for host lag during
rebuilds (`terra-build`) and dev workloads in `mist`. Last updated 2026-10-10;
investigation complete and verified after reboot 2026-10-10.

## Summary

- **Symptom**: severe host lag during terra rebuilds and mist workloads;
  `wa` up to 80%, io PSI full up to 93%, tasks blocked in `D` state.
- **Primary cause (confirmed)**: the Crucial P3 Plus NVMe's FTL had accumulated
  garbage-collection debt because **discards were never enabled through LUKS**
  (`dios=0`, no LUKS2 `allow-discards` flag). Sustained writes collapsed to
  ~30 MB/s. Enabling discards + `fstrim` reclaimed **413.3 GiB** and restored
  sustained writes to **178 MiB/s (5.3x)**.
- **Secondary**: memory overcommit (14 GiB resident microvm + desktop on 32 GiB)
  drove the 8.8 GiB swap to 100% while it shared the same drive; zram removes
  swap writes from the SSD.
- **Refuted**: iocost was not the cause (A/B showed no improvement when off);
  HMB, APST, thermals, and firmware were ruled out.
- **Residual**: the drive is entry-level QLC (DRAM-less). ~178 MB/s sustained
  with periodic folding stalls is its realistic character; builds are slower
  than on TLC but the host no longer stalls.

## System context

- terra: AMD desktop (16 threads), 32 GiB RAM, root `tmpfs` (25%), `/persist`
  ext4 on LUKS (`nvme0n1p2` -> `dm-1`), `/nix` bind from `/persist`, 8.8 GiB
  swap on LUKS (`nvme0n1p3` -> `dm-0`), `/home/reilly` itself is tmpfs with
  selected subdirectories bind-mounted from `/persist`.
- NVMe: **Crucial P3 Plus 1 TB** (`CT1000P3PSSD8`), firmware `P9CR40D`
  (latest on LVFS; no fwupd update), QLC, DRAM-less, 32 MiB HMB enabled,
  volatile write cache enabled.
- mist microvm: 14 GiB mem, 4 vCPU, virtiofs workspace, 72 GiB `var.img`,
  `MemoryMax = 18G`; host units `microvm@mist` and `microvm-virtiofsd@mist`.
- At investigation time: kernel 7.2.8, systemd 260.2 (pinned via
  `nixpkgs-systemd`).

## Timeline

1. Lag reported for mist workloads (devcontainer builds, jest). Static analysis
   found systemd `IOWeight=` inert: on this kernel `io.weight` is implemented
   only by blk-iocost, which is disabled per device until `io.cost.qos` is
   written; nixpkgs ships no iocost hwdb solutions.
2. Added `iocost-enable` oneshot on terra and lowered mist limits
   (`ioWeight = 25`, `cpuWeight = 30`, `nice = 10`). Confirmed iocost active:
   `259:0 enable=1 ctrl=auto rpct=0.00 rlat=25000 wpct=0.00 wlat=25000 min=1.00 max=10000.00`.
3. Added dirty writeback bounds, iterated 512/128 MiB -> 1 GiB/256 MiB ->
   512/128 MiB (final) as part of memory-pressure mitigation.
4. Terra rebuilds still lagged **without mist running**, with plenty of free
   memory -> shifted focus from memory to storage.
5. iocost A/B (enable=0 vs enable=1) during identical rebuilds: OFF was not
   better (more blocked tasks). iocost exonerated.
6. `iostat` attribution showed the NVMe completing only 16-22 MB/s writes with
   second-scale latency; reads were fine. `fio` through LUKS confirmed a ~30 MB/s
   write ceiling.
7. Discovered discards had **never** been issued (`luksDump` no flags, `fstrim`
   unsupported, `dios=0` across 9.43 TB written).
8. Enabled discards persistently, trimmed 413.3 GiB, re-ran fio: 178 MiB/s.
9. Persisted mitigations in Nix config (zram, fstrim timer, `allowDiscards`,
   dirty bounds, swappiness, guest zram tuning).
10. Rebooted terra and verified: zram active and preferred, discards live,
    iocost restored, host and guest sysctls applied, fstrim healthcheck pinging.

## Key measurements

### PSI and memory

With mist running (swap full):

```
memory: some avg10=7.89  full avg10=7.53
io:     some avg10=76.36 full avg10=69.49
Mem:    30Gi total, 26Gi used, 444Mi free, 15Gi buff/cache, 4.2Gi available
Swap:   8.8Gi used (100%)
cgtop:  microvm@mist 11.9G; virtiofsd@mist 1.7G; user.slice 13.9G
```

Without mist (memory fine, IO still stalled):

```
memory: some avg10=0.00  full avg10=0.00
io:     some avg10=92.78 full avg10=89.91
Mem:    30Gi total, 13Gi used, 4.0Gi free, 13Gi buff/cache, 17Gi available
Swap:   2.0Gi used
vmstat: b=16-29, wa=63-83%, bi/bo ~0 with occasional 90-155 MB/s bursts
cgtop:  nix-daemon.service 13.9G
```

### iocost A/B

| | ON | OFF |
|---|---|---|
| PSI io full | 60-93% | not captured |
| vmstat `b` | 15-20 | 25-28 |
| vmstat `wa` | 57-80% | 78-87% |

iocost OFF did not improve anything -> not the cause.

### iostat during build (iocost OFF)

```
nvme0n1: w/s 125-181, wkB/s 15700-22300, w_await 790-1876 ms, aqu-sz 98-602, %util 100
dm-1:    w_await 9000-16000 ms, aqu-sz up to ~2778
reads:   r_await ~1.6-34 ms (reads remained healthy)
boot-average sample: nvme0n1 r_await 3.22 ms, w_await 34.29 ms, aqu-sz 2.05
```

Blocked tasks were the write path: `dmcrypt_write/254:1`, `jbd2/dm-1-8`,
`kworker/...+flush-254:1`, `ext4-rsv-conversion`.

### fio through the full LUKS stack (O_DIRECT)

Before TRIM:

```
seq 1M QD1:   BW=33.8 MiB/s, avg clat 29.6 ms, 21.56% of latencies in 50-100 ms
rand 4K QD1: 7134 IOPS / 27.9 MiB/s, avg clat 140 us
=> uniform write-engine ceiling ~30 MB/s regardless of IO size
```

After `allow-discards` + fstrim (413.3 GiB trimmed):

```
seq 1M QD1:   BW=178 MiB/s, avg clat 5.6 ms
              42.7% < 250 us, 19.1% < 500 us, 22.85% in 10-20 ms (folding stalls)
```

### SMART / features

```
Model:              CT1000P3PSSD8 (Crucial P3 Plus, QLC, DRAM-less)
Firmware:           P9CR40D (latest per fwupd)
Capacity / LBA:     1.00 TB / 512
Percentage Used:    5%
Data Units Written: 9.43 TB
Media Errors:       0
Available Spare:    100% (threshold 5%)
Temperature:        57-69 C (warning 85, critical 95, no throttle transitions)
Volatile Write Cache: Enabled
HMB:                enabled, 32 MiB (hmpre/hmmin 8192)
APST:               enabled, PS3 after 100 ms idle (exit ~1.9 ms) - not causative
Firmware updates:   none available
```

### Trim

```
cryptsetup --allow-discards --persistent refresh luks-17f2f07a-... (passphrase required)
fstrim -v /persist -> 413.3 GiB (443818913792 bytes) trimmed
```

## Confirmed diagnoses / ruled-out theories

| Theory | Verdict | Evidence |
|---|---|---|
| GC debt due to no TRIM through LUKS | **Confirmed** | 413.3 GiB trimmed; 33.8 -> 178 MiB/s |
| iocost throttling | Ruled out | A/B: OFF not better (more blocked tasks) |
| Memory overcommit | Secondary | swap 100% with mist; fine without mist yet IO stalled |
| HMB unavailable | Ruled out | enabled, 32 MiB |
| APST latency | Ruled out | only PS3 (~1.9 ms exit), no throttle transitions |
| Thermal throttling | Ruled out | 57-69 C, 0 warning/critical time |
| Firmware bug | Ruled out | P9CR40D is latest available |
| Disk fullness / inodes / fs corruption | Ruled out | 58% used, 5% inodes, fs clean |

## Changes applied

Repo, `hosts/terra/configuration.nix`:

- mist limits: `ioWeight = 25`, `cpuWeight = 30`, `nice = 10` (applied to
  `microvm@mist` and `microvm-virtiofsd@mist`).
- `iocost-enable` oneshot (`wantedBy = multi-user.target`,
  `after = systemd-udev-trigger.service`, per-device journal logging).
- sysctl: `vm.dirty_background_bytes = 134217728`,
  `vm.dirty_bytes = 536870912`, `vm.swappiness = 100`, `vm.page-cluster = 0`.
- `zramSwap` (33%, zstd, priority 100).
- LUKS `allowDiscards = true` for `luks-17f2f07a-...` (`/persist`).
- healthchecks `"fstrim"` service check (hooks `fstrim.service` with
  start/success/failure pings carrying verbose trim output).
- `services.fstrim` left at its default (`true` in this nixpkgs revision).

Repo, `hosts/mist/configuration.nix` (flows into the terra guest via
`hostConfig`):

- `vm.swappiness = 100` (was 10).
- `vm.page-cluster = 0`.

Runtime (done):

- `cryptsetup --allow-discards --persistent refresh` (LUKS2 header flag).
- `fstrim -v /persist` (413.3 GiB).
- Changed back to worktree only (nothing committed).

## Post-reboot verification (2026-10-10)

```
# zramctl
/dev/zram0 zstd 10.1G DATA 4K COMPR 64B TOTAL 20K [SWAP]

# swapon --show
/dev/dm-0  partition  8.8G   0B   -1
/dev/zram0 partition 10.1G   0B  100

# cryptsetup luksDump /dev/disk/by-uuid/17f2f07a-... | grep -i flags
Flags:          allow-discards

# dmsetup table luks-17f2f07a-...
allow_discards

# cat /sys/fs/cgroup/io.cost.qos
259:0 enable=1 ctrl=auto rpct=0.00 rlat=25000 wpct=0.00 wlat=25000 min=1.00 max=10000.00

# terra sysctl
vm.swappiness = 100
vm.dirty_bytes = 536870912

# mist sysctl
vm.swappiness = 100
vm.page-cluster = 0
```

The `fstrim` healthcheck ping was confirmed arriving in the Healthchecks
dashboard (start/success from `fstrim.service`).

## Remaining risks / options

- QLC sustained ceiling (~178 MB/s) and folding stalls (10-20 ms tail) are
  inherent; expect slower builds than TLC drives.
- Optional: `nix.settings.auto-optimise-store = lib.mkForce false` on terra to
  cut random metadata writes (trade: larger store). Chosen: leave enabled.
- Optional: add a TLC+DRAM NVMe for `/nix` and `/var/lib/microvms`, keeping the
  P3 Plus for bulk/media.
- Optional: `allowDiscards` for the swap LUKS device (low value once zram
  carries swap).
- systemd-oomd: enabled but inert (no slice opts into `ManagedOOM*`); left as-is.
- Unrelated: fwupd offers a UEFI dbx (Secure Boot) update.

## Debug learnings

- **Distinguish PSI sources before acting.** Swap full / low free memory does
  not identify the stall: here memory PSI was 1-2% while io PSI reached 90%+,
  and the rebuild stalled with 17 GiB available and no mist running. Check
  `/proc/pressure/{memory,io}` and per-cgroup `io.pressure`.
- **`io.weight` is iocost-only on modern kernels.** systemd `IOWeight=` writes
  `io.weight`, but blk-iocost implements it and is per-device disabled until
  `io.cost.qos` is written. NixOS has no option for this and systemd ships no
  iocost hwdb data (`90-iocost.rules` is dormant). Without the `iocost-enable`
  service, all `IOWeight=` values are inert.
- **LUKS blocks discards unless `allowDiscards` is set, and fstrim is silent
  without them.** The util-linux unit runs `fstrim --quiet-unsupported`, so the
  service "succeeds" while trimming nothing. Check `luksDump` flags,
  `dmsetup table ... allow_discards`, `fstrim -v`, and `io.stat` `dios`.
  Recurring weekly fstrim plus a healthcheck prevents GC debt from returning.
- **SMART health does not imply performance.** The drive had 0 media errors,
  5% used, HMB on, temps fine - and still collapsed to 30 MB/s writes. QLC
  DRAM-less drives deliver burst (SLC) speeds in reviews; sustained mixed
  writes are the real metric. Characterise with `fio --direct=1` over minutes.
- **Runtime A/B is a cheap discriminator.** Toggling `io.cost.qos` `enable=0/1`
  and comparing `vmstat`/PSI/`io.stat` during identical builds exonerated
  iocost quickly. Throttling manifests as blocked tasks with the device idle.
- **`$HOME` is tmpfs on this host (impermanence).** An early `fio` run reported
  10.4 GiB/s before ENOSPC; large test files must target persisted
  subdirectories (`~/Projects`, `~/Downloads`, ...).
- **Stacking is transparent to blkcg.** dm-crypt clones re-associate bios via
  CSS against the target device (`bio_clone_blkg_association`), so iocost on
  the physical NVMe sees LUKS IOs with correct cgroup attribution. iocost
  itself requires a whole mq device; dm/partitions are rejected.
- **zram is a cluster of settings, not one flag.** Pair it with
  `vm.swappiness` (~100 for zram-only) and `vm.page-cluster = 0`, and keep its
  priority above any disk swap. zram and zswap are mutually exclusive.
- **Know the NixOS defaults you rely on.** `services.fstrim.enable` defaults to
  `true` in this nixpkgs revision; `systemd-oomd` is enabled but monitors
  nothing unless a slice opts into `ManagedOOM*`.
- **Weight semantics:** iocost weights are work-conserving; the root cgroup's
  implicit leaf counts as weight 200. Hard bounds (`io.max` via
  `IORead/WriteBandwidthMax`) are the alternative when predictability matters
  more than headroom.

## References

- Kernel docs: `admin-guide/cgroup-v2.rst` (io.weight, io.cost.qos, io.latency),
  `admin-guide/sysctl/vm.rst` (dirty limits), `admin-guide/blockdev/zram.rst`,
  `block/blk-iocost.c`.
- systemd: `iocost.conf(5)`, `90-iocost.rules`, `systemd.resource-control(5)`,
  `oomd.conf(5)`.
- Community iocost benchmark database: `github.com/iocost-benchmark/iocost-benchmarks`.
