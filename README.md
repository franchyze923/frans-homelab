# frans-homelab

My homelab, in one repo. Anything I tinker with in the lab lands here — a lot of
it happens to be the Kubernetes cluster and the apps that run on it, but the lab
is bigger than the cluster: the bare-metal fleet underneath, the network, radios
(LoRa mesh + ham), SBCs, and whatever else is on the bench this month (see
[Misc tech](#misc-tech)).

<img src="docs/images/homelab.jpg" width="600" alt="The rack">

The Kubernetes side — the biggest ongoing project here — has two layers:

| Layer | Directory | What it does | Changes |
|---|---|---|---|
| **Cluster** | [`cluster/`](cluster/) | Provisions the cluster from scratch — Proxmox VMs (Terraform) + Kubernetes, CNI, storage (Ansible). Bootstraps Argo CD. | Rarely |
| **GitOps** | [`gitops/`](gitops/) | Every app that runs on the cluster, declared for Argo CD. `git push` is the deploy mechanism. | Often |

```
frans-homelab/
├── cluster/            # was k8s-fun  — terraform + ansible, deploy.sh / destroy.sh
│   ├── terraform/      #   Proxmox VM definitions
│   ├── ansible/        #   k3s/kubeadm, Cilium, Ceph, ArgoCD, ...
│   └── README.md       #   full cluster-deploy docs
├── gitops/             # was app-of-apps  — Argo CD app-of-apps
│   ├── apps/           #   one Argo CD Application per app (root: app-of-apps.yaml)
│   ├── workloads/      #   the actual k8s manifests each Application points at
│   └── README.md       #   full GitOps + ops-runbook docs
├── docs/               # photos + notes
└── README.md           # you are here — hardware inventory, network, misc tech
```

Non-Kubernetes tinkering (Meshtastic, SBCs, one-off experiments) lives in this
README for now and gets its own directories as projects grow legs.

> **Bootstrap order:** `cluster/` builds the cluster **and installs Argo CD**, then points Argo CD at `gitops/apps`, which deploys everything else. So: **cluster first, GitOps second.**

---

## Hardware

### Physical hosts

Six bare-metal machines in use (a second R720 that ran TrueNAS was **retired 2026-11-30** — TrueNAS is now a VM on the ProxMox R720). Three of them carry Kubernetes nodes as **VMs** (ProxMox R720, Old Desktop, M1 Mac Mini — see the next table); the Unraid NAS serves storage; the last two (`fran-lenovo-rocky-9` and the `M5 Pro Mac Mini`) are standalone workstations and are **not part of the cluster**. Inventoried live over SSH, 2026-06-29; devbox added 2026-07-16; M1 Mac Mini added 2026-07-22 (physical specs not yet inventoried — see below); M5 Pro Mac Mini added 2026-11-29.

#### `ProxMox Server` — Dell PowerEdge R720 · `.10`
<details><summary>ProxMox Server Photo</summary>
<img src="docs/images/proxmox-r720-primary.jpg" width="400" alt="ProxMox Server">
</details>

Primary Proxmox host — runs master-1, the Rocky workers, and ubuntu24-gpu-box (P4 GPU passed through), **and since 2026-11-30 the TrueNAS VM (VM 240)** with the storage controller passed through.

- **Storage controller (added 2026-11-30):** integrated-slot Dell mini card
  from the old TrueNAS R720 — LSI SAS2308, IT/HBA mode (`mpt3sas`, PCI
  `03:00.0`, own IOMMU group), passed whole to VM 240 (`hostpci0`). The slot
  was empty before (BIOS hides "Integrated RAID Controller" when no card is
  fitted); the 8-bay 2.5" backplane was already cabled to the board. Bays now
  hold the 5× 5 TB `FranPool` drives — Proxmox itself cannot see them while
  the VM runs.
- **Power:** ~192 W with the NAS drives (was ~163 W before, 2026-11-29 IPMI).

- **CPU:** 2× Xeon E5-2660 v2 — 20c / 40t @ 2.2–3.0 GHz
- **RAM:** 192 GB DDR3-1866 — 12× 16 GB, 188 GiB usable (24 slots, max 1.5 TB)
- **OS:** Proxmox VE 9.2.3 / Debian 13 (kernel 7.0.6)
- **Storage:** 1 TB Samsung 980 PRO NVMe (`speedy-nvme-drive` LVM-thin — all
  k8s VM OS disks + worker-1's 150 G Ceph OSD; ~460 G free) + 500 GB Samsung
  870 EVO SATA SSD (Proxmox OS on `local-lvm`, plus master-1's 150 G Ceph OSD
  disk — moved off the NVMe 2026-07-07 for drive-level Ceph redundancy)

##### Fan control (IPMI)

After a reboot (or iDRAC reset) the R720 loses its manual fan override and the
fans go back to loud auto mode. Re-apply on the host as root (`apt install ipmitool` once):

```bash
ipmitool raw 0x30 0x30 0x01 0x00        # enable manual fan control
ipmitool raw 0x30 0x30 0x02 0xff 0x14   # fans to 20% (quiet — fine at idle, CPUs ~42 °C)
ipmitool raw 0x30 0x30 0x02 0xff 0x1e   # or 30% if temps creep up under sustained load
```

- Speed = last byte in hex: `0x14` 20%, `0x1e` 30%, `0x28` 40%.
- Back to automatic (loud) control: `ipmitool raw 0x30 0x30 0x01 0x01`
- Check temps after changing: `ipmitool sdr type temperature` — the two bare
  `Temp` sensors are the CPUs; bump to 30% if they hit the mid-70s °C.
- The override does **not** survive reboots/iDRAC resets — rerun after every
  reboot (or wire it into a systemd unit).
- If ipmitool says `Could not open device at /dev/ipmi0`:
  `modprobe ipmi_devintf ipmi_si` (add both to `/etc/modules` to persist).

#### `Old Desktop` — Gigabyte B450M DS3H · `.9`
<details><summary>Old Desktop Photo</summary>
<img src="docs/images/old-desktop.jpg" width="400" alt="Old Desktop">
</details>

Secondary standalone Proxmox host — Ryzen worker VM + XFCE desktop. Fastest per-core CPU → preferred home for CPU-bound workloads.

- **CPU:** Ryzen 5 3600 — 6c / 12t @ ≤4.2 GHz (Zen2)
- **RAM:** 40 GB DDR4-2133 — 16+8+16 GB, 39 GiB usable (4 slots, max 128 GB)
- **OS:** Proxmox VE 9.1.7 / Debian 13 (kernel 6.17.13)
- **Storage (added 2026-11-30):** 256 GB "SATA SSD" (Inland, s/n
  `21120225603051` — the old TrueNAS boot disk, wiped; 79% life, ~36.5k h) as
  LVM-thin storage **`ssd-inland`** (225 G) — holds `ubuntu-26-desktop-node`'s
  disk, grown 100 G -> 160 G. `local-lvm` dropped from 81% to 9% used.
- **Storage:** 250 GB Samsung 850 EVO SATA SSD (s/n `S2R5NX0H437857T`,
  ~26k h / ~26 TB written, healthy — `local-lvm`, hosts master-2's 50 G disk)
  + 4 TB Toshiba HDWE140 **internal** SATA HDD (VG `fran-4-tb-external` — the
  name lies) + DVD-RW
- ⚠️ Board ships with **SVM (AMD-V) disabled in BIOS** even though the `svm` flag shows — enable *SVM Mode* or `kvm_amd` won't load and no VM starts.

#### `Unraid NAS` — Dell EMC Avamar datastore (Intel S2600GZ board) · `.116`
<details><summary>Unraid NAS Photo</summary>
<img src="docs/images/unraid-nas.jpg" width="400" alt="Unraid NAS">
</details>

NAS — bulk media + nightly config backups, NFS-exported to the cluster.

- **CPU:** Xeon E5-2603 — 4c / 4t @ 1.8 GHz (no HT)
- **RAM:** 64 GB DDR3-1600 — 8× 8 GB, 63 GiB usable (16 slots, max 256 GB)
- **OS:** Unraid 7.3.1 (kernel 6.18.33)
- **Storage:** 2× 10.9 TB HDD array + 476 GB SSD cache (Intel RMS25CB080 HBA) + 16 GB boot USB

#### `TrueNas backup NAS` — VM 240 on `pve` · `.240` (was a second R720 until 2026-11-30)

NAS — TrueNAS SCALE 25.10.7 (ZFS), now a **VM on the ProxMox R720**: q35/OVMF,
4 cores, 32 GiB fixed (balloon off), 32 G boot disk on `local-lvm`, display
`virtio` (the default `std` VGA gives vertical streaks under OVMF), starts at
boot. The NIC carries the old R720's MAC (`D4:AE:52:AF:16:2D`) so the router's
existing reservation still hands out `.240`. Config restored from the old box
(`truenas-25.10.7-*.tar`, kept outside git).

- **Storage:** 5× 5 TB Seagate ST5000LM000 (2.5" SMR) = ZFS `FranPool`,
  ~23 TB raw. **The pool is a 5-disk stripe — no redundancy, by choice:** this
  NAS is the backup copy of the Unraid NAS, so losing it loses no primary data. Reached through the passed-through SAS2308 HBA.
- **Shares:** SMB `FranArchives`, `FranMedia`, `FranHomeMedia`,
  `FamilyHomeMedia`, `FranSecurityCam`. No replication/snapshot tasks.
- **Retired hardware:** the second R720 (2× E5-2640, ~110 GiB DDR3) is powered
  off — it drew ~119 W. Its two 256 GB SSDs (old `boot-pool`, s/n
  `21120225603051`, and `VM_Pool`, s/n `22082325601847`) are pulled and
  repurposed/spare: the old boot SSD was wiped and moved to the Ryzen host as
  `ssd-inland` (2026-11-30), so **there is no rollback to the old server any
  more**; the `VM_Pool` SSD is a loose spare. The old box's controller is in
  `pve`.

#### `M1 Mac Mini` — Apple M1 · `.96`
<details><summary>M1 Mac Mini Photo</summary>
<img src="docs/images/m1-mac-mini.jpg" width="400" alt="M1 Mac Mini">
</details>

Hosts `mac-m1-worker`, the cluster's only **arm64** node (tainted
`arch=arm64:NoSchedule` — see the next table), as a nested Ubuntu VM. **Since
2026-11-29 that VM is also the third control-plane/etcd member, a Ceph mon
and a Ceph OSD** — it is no longer a throwaway worker. The VM's `.168` has a
DHCP reservation on the router (etcd and the apiserver cert depend on it). Physical
Mac specs (total RAM/storage, macOS version) not yet inventoried; figures
below are what the guest VM reports to Kubernetes, not the host machine's
full hardware. **Rebuilt 2026-09-05** — the Mac mini was factory-reset,
destroying the original VM (see runbook below).

- **vCPU / RAM (VM):** 4 vCPU / 7.2 GiB (raised 2026-11-29 from 2 vCPU / 3.3 GiB
  to carry a Ceph OSD; 150 G root + 150 G `vdb` = `osd.2`)
- **OS (VM):** Ubuntu 26.04.1 LTS (kernel 7.0.0-31-generic), containerd 2.2.2
- **IP (VM):** `.168`, SSH `fran@` (passwordless sudo)

##### Runbook: rebuild the M1 worker VM

> ⚠️ **Outdated since 2026-11-29.** This runbook was written when the node was
> a plain worker. It now holds an etcd member, mon `i` and `osd.2`, so losing
> the VM also means: remove the dead etcd member (`etcdctl member remove`),
> let Rook fail the mon over, purge `osd.2`, then rejoin with
> `kubeadm join --control-plane` and give the new VM a blank 150 G second disk
> for the OSD. The worker-only steps below are kept for reference.

The whole node was disposable — no Ceph OSD/mon, no local state worth keeping —
so a Mac reset just meant: new VM, prep, rejoin. ~10 minutes.

1. **New VM** on the Mac (bridged networking so it gets its own `192.168.40.x`;
   set it to auto-start with macOS): Ubuntu Server **arm64**, hostname
   **`mac-m1-worker`** — reusing the exact hostname lets `kubeadm join` re-adopt
   the existing Node object, keeping its `m1worker` role label and
   `arch=arm64:NoSchedule` taint for free.
2. **Prep** — run [`cluster/k8s-worker-prep.sh`](cluster/k8s-worker-prep.sh) as
   root on the VM: swap/zram off, `rbd`/`br_netfilter`/`overlay` modules,
   sysctls, nfs-common, containerd (`SystemdCgroup=true`), and
   kubelet/kubeadm/kubectl pinned + held at the **cluster's version** (edit
   `K8S_VER` at the top to match before running).
3. **Join** — token from a master (SSH user is `rocky`):
   `ssh rocky@192.168.40.172 'kubeadm token create --print-join-command'`,
   run the printed command with sudo on the VM (it targets the VIP `.171`).
4. **Uncordon** if the old Node object was left cordoned while down:
   `kubectl uncordon mac-m1-worker`. If the old Node was instead *deleted*,
   re-apply identity: `kubectl label node mac-m1-worker node-role.kubernetes.io/m1worker=`
   and `kubectl taint node mac-m1-worker arch=arm64:NoSchedule`.
5. **Verify** — node Ready, `boinc-arm-0` and the rook-ceph CSI plugin pods
   Running on it, Ceph still `HEALTH_OK`.

#### `fran-lenovo-rocky-9 devbox` — Lenovo ThinkCentre M710q (10MR0004US) · `.192`
<details><summary>Devbox Photo</summary>
<img src="docs/images/devbox.jpg" width="400" alt="Devbox">
</details>

Devbox / workstation (`fsp` in SSH config) — **not a cluster member**, deliberately
(2026-07-16): only 4 threads and it's the interactive dev machine, so joining it
would couple the workspace to cluster scheduling for ~5% more capacity. Kaby Lake
has AVX2, so per-core it actually out-encodes the R720's Ivy Bridge Xeons at 35 W.

- **CPU:** i5-7500T — 4c / 4t @ 2.7–3.3 GHz (Kaby Lake, 35 W)
- **RAM:** 16 GB DDR4, 15 GiB usable (layout not enumerated — no passwordless sudo; 2 SODIMM slots, max 32 GB)
- **OS:** Rocky Linux 9.8 (kernel 5.14.0-611.5.1.el9_7)
- **Storage:** 256 GB Samsung PM981 NVMe (`MZVLB256HAHQ`) — OS only, no spare disk for Ceph

#### `M5 Pro Mac Mini` — Apple M5 Pro (Mac17,16) · `.174`
<!-- <details><summary>M5 Pro Mac Mini Photo</summary>
<img src="docs/images/m5-mac-mini.jpg" width="400" alt="M5 Pro Mac Mini">
</details> -->

Workstation / Kubernetes client (`Frans-Mac-Mini-M5-Pro`) — **not a cluster
member**, deliberately (2026-11-29): it's the fastest CPU in the house by a wide
margin (~2× the Ryzen 5 5600 per core, ~3–4× the R720's Ivy Bridge Xeons), but
macOS can't run a kubelet natively, so joining it would mean an arm64 VM that the
x86-only workloads can't use and that can't reach the GPU. Runs `kubectl`, `helm`
and `k9s` against the cluster (`homelab` context) plus a disposable local
single-node cluster via **OrbStack** (`orbstack` context) for experiments. Best
use of the GPU + 24 GB unified memory is native **ollama** inference — larger
models than the P4's 8 GB can hold. Inventoried locally, 2026-11-29.

- **CPU:** Apple M5 Pro — 15 cores (5 performance + 10 efficiency), arm64
- **GPU:** Apple M5 Pro — 16-core integrated, shares the 24 GB unified memory
- **RAM:** 24 GB unified (LPDDR5X, soldered — not upgradeable)
- **OS:** macOS 27.2.1 (build 26B131, Darwin 27.2.0)
- **Storage:** 500 GB Apple SSD `AP0512Z` (460 GiB APFS, ~328 GiB free) — the only drive
- **Network:** both on `192.168.40.x` — Ethernet `en0` `.174` (primary) and
  Wi-Fi `en1` `.162`. Two interfaces on one subnet caused a transient
  `no route to host` to the API VIP on first use; disable Wi-Fi if it recurs
- **Local k8s:** OrbStack 2.2.5, Kubernetes v1.36.5 single node, `local-path`
  storage. Throwaway — toggling `k8s.enable` off/on wipes it

### Kubernetes nodes (VMs)

VMs running **on the physical hosts above** — kubeadm, mixed-arch (6× amd64 +
1× arm64). **HA control plane (2026-07-07; third master moved from the
TrueNAS box to the M1 on 2026-11-29/30):** 3 masters, one per physical
machine, behind **kube-vip VIP `.171`** (kube-vip runs on the two amd64
masters only) (the API endpoint for
kubeconfigs, kubelets, and Cilium):

| Node | Arch | Runs on | Role |
|---|---|---|---|
| `k8s-cluster-prod-master` | amd64 | `pve` (R720), VM 135 (`.172`) | Control plane 1/3 + Ceph OSD (870 EVO) + mon `j` |
| `k8s-cp-old-ryzen-node` | amd64 | `fran` (B450M), VM 101 (`.108`, 2 vCPU / 8 GiB / 50 GiB) | Control plane 2/3 |
| worker ×2 (Rocky Linux) | amd64 | `pve` (R720) | Workers (worker-1 also carries a Ceph OSD on the NVMe) |
| `ubuntu24-gpu-box` | amd64 | `pve` (R720), **Tesla P4** (GPU passthrough), 20 vCPU (raised from 12, 2026-07-21) | GPU workloads (Plex, ollama, Frigate, Immich-ML, nvidia-gpu-exporter) |
| `ubuntu-26-desktop-node` | amd64 | `fran` (B450M), VM 100 (`.76`, 10 vCPU / 16 GiB / 100 GiB, Ubuntu 26.04) | Worker + XFCE desktop + mon `h` |
| `mac-m1-worker` | **arm64** | Ubuntu VM on `M1 Mac Mini` (`.168`, 4 vCPU / 7.2 GiB) | **Control plane 3/3 (joined 2026-11-29; replaced `k8s-cp-truenas-node`, removed 2026-11-30)** + Ceph OSD (`osd.2`, 150 G `vdb`) + mon `i` + arm64 worker. Taint: `arch=arm64:NoSchedule` only — the kubeadm `control-plane:NoSchedule` taint was removed 2026-11-30 so `boinc-arm` (and anything else tolerating `arch`) can still schedule here. **No kube-vip** on this node (VIP stays on the amd64 masters) |

**GPU — Tesla P4:** 8 GB GDDR5, 2,560 CUDA cores (Pascal), 75 W single-slot, NVENC/NVDEC (incl. HEVC Main10/10-bit encode). **Time-sliced** (5 replicas, raised from 4 on 2026-07-21 to fit `nvidia-gpu-exporter`) so Plex + ollama + Frigate + Immich-ML + the exporter share it; consumers pinned with `nodeSelector: gpu=true`.

**GPU — AMD Radeon RX 570** (removed 2026-07-21, same day it went in): briefly passed through to `ubuntu-26-desktop-node` as an alternative to sharing the P4, but VCE 3.4 has **no HEVC Main10 (10-bit) encode entrypoint** -- confirmed with [`gitops/scripts/gpu-transcode-bench.sh`](gitops/scripts/README.md) -- and the media-reencode worker's whole library is 10-bit HEVC, so every HEVC-target transcode (e.g. Apple TV) silently fell back to full CPU software encode. Plex moved back to the P4 the same day; no other current workload (Jellyfin was considered) justified keeping a second GPU powered on, so `hostpci0` was removed from VM 100 and the card physically pulled to save power. `generic-device-plugin` (only ever used for this card) removed from git along with it.

### Storage

**Unraid NFS** (`.116`) — bulk media + nightly config backups (anything too big or recreatable for Ceph):

| Storage | FS | Size | Role |
|---|---|---|---|
| `disk1` / `disk2` | XFS | 11 TB each | Parity-protected array |
| `cache` | btrfs | 476 GB SSD | Write-cache pool |
| `/mnt/user` | shfs (FUSE) | 22 TB | Merged view, NFS-exported as `/mnt/user/FranData` |

> ⚠️ `/mnt/user` is shfs (FUSE) and hands out unstable NFS handles → pods hit `ESTALE`. Mitigated by setting `FranData` array-only (`shareUseCache=no`) + the `nfs-mount-healer` app. See [`gitops/README.md`](gitops/README.md) for detail.
> The healer only covers the media namespaces — **backup CronJobs are not covered**, and with `concurrencyPolicy: Forbid` a single pod wedged on a dead mount silently blocks all future backups (bit etcd for 3.5 days, 2026-07-10). After a NAS event, sweep non-Running pods and each backup CronJob's `lastSuccessfulTime`; the fix is deleting the pod/job (container restarts don't remount).

**Rook-Ceph** — block storage (`rook-ceph-block` / RBD), Rook v1.15.9 / Ceph
Squid 19.2.3 (upgraded 2026-11-29 — Reef 18.2.4+ `ceph-osd` segfaults on
arm64). 3 OSDs on 3 physical hosts since 2026-11-30: `osd.4` 150 G (`pve`
870 EVO, master), `osd.1` 477 G (`k8s-cp-old-ryzen-node`), `osd.2` 150 G
(`mac-m1-worker`, virtual disk). History: the third OSD was `osd.0` on the
TrueNAS box (135 G zvol) until that server was retired.
`mon_max_pg_per_osd` is raised 250 -> 300 (2026-11-30): with 3 OSDs each
carries ~254 PGs, two-thirds of them from the two near-empty RGW object
stores (`my-store`, `practice-store`); deleting `practice-store` would bring it
back under the default.
`size=2` + one-OSD-per-node ⇒ every PG's replicas land on two different
drives — **any single drive can die without data loss** (one OSD per physical host, so a whole-host loss is survivable too). ~185 GiB usable. All three OSDs
bench healthy when idle (65–175 MiB/s 4M writes, ~4.2–7.6 k IOPS 4K). MONs `j`/`h`/`i` (pve / Ryzen desktop / M1, 2026-11-30) pinned
via `ceph-mon=true` node labels to one per physical machine. ⚠️ CephCluster
runs `useAllNodes/useAllDevices: true` — any empty raw disk attached to any
node becomes an OSD automatically. **Managed out-of-band** (not in Git) —
runbook in [`gitops/README.md`](gitops/README.md).

### Windows desktop

The daily-driver gaming / desktop PC — **not a cluster member** and not a lab
host; it's the machine the lab gets managed *from* (Parsec in, SSH out). Lives
here so the exact parts are written down somewhere. Inventoried locally with
PowerShell/CIM, 2026-11-20.

#### `FRANS-WIN-PC-24` — ASUS PRIME B550M-A
<!-- <details><summary>Windows Desktop Photo</summary>
<img src="docs/images/windows-desktop.jpg" width="400" alt="Windows desktop">
</details> -->

- **CPU:** Ryzen 5 5600 — 6c / 12t @ 3.5–4.4 GHz (Zen 3, AM4, 65 W)
- **RAM:** 32 GB DDR4 — 2× 16 GB G.Skill F4-3200C16-16GVK in A2/B2 (4 slots,
  max 128 GB). Rated DDR4-3200 but **running at 2133 MT/s** — DOCP/XMP is not
  enabled in BIOS
- **GPU:** AMD Radeon RX 6700 XT — 12 GB GDDR6, Adrenalin 26.11.2 (driver
  32.0.21045.29003). A Parsec Virtual Display Adapter is also installed for
  headless remote sessions
- **Board / BIOS:** ASUS PRIME B550M-A (micro-ATX), AMI BIOS 3611 (2024-09-28)
- **Storage:** 1 TB Samsung 970 EVO Plus NVMe (932 GiB, single NTFS `C:`) — the
  only drive
- **Displays:** Acer EI322QUR — 2560×1440 @ 165 Hz over DisplayPort (primary) +
  HP E24 G4 — 1920×1080 @ 60 Hz over HDMI (secondary)
- **Network:** Realtek PCIe GbE — 1 Gbps wired, no Wi-Fi. Bluetooth via an ASUS
  USB-BT400 dongle. Hyper-V is enabled (Default Switch present)
- **OS:** Windows 11 Pro 26H2 (build 26300.9974)

##### Display tuning (MPO)

Video in Chrome flickered on the 165 Hz Acer until **multiplane overlays
(MPO)** were disabled on 2026-11-20 — a known Adrenalin + Windows 11
interaction, not a hardware fault. Re-apply from an *elevated* PowerShell if a
driver or Windows update resets it:

```powershell
New-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\Dxgkrnl' -Name OverlayTestMode -PropertyType DWord -Value 5 -Force
```

- Takes effect after a reboot (or sign-out).
- Undo: `Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\Dxgkrnl' -Name OverlayTestMode`.

### Misc tech

The tinkering side of the lab — radios, SBCs, and microcontrollers. This is the
central inventory: exact models live here so I don't have to remember them.
Nothing here is wired into the cluster (yet); some of it may never be, and
that's the point. *Details and photos to come.*

#### Meshtastic

Two [Meshtastic](https://meshtastic.org/) LoRa mesh nodes, both picked up around DEF CON 2026 (August):

##### `SenseCAP Card Tracker T1000-E` — Seeed Studio
<!-- <details><summary>T1000-E Photo</summary>
<img src="docs/images/t1000-e.jpg" width="400" alt="SenseCAP Card Tracker T1000-E">
</details> -->

Credit-card-sized tracker node. Bought the week before DEF CON.

- **MCU / Radio:** Nordic nRF52840 (BLE) + Semtech LR1110 (LoRa)
- **GPS:** onboard GNSS + accelerometer, temp & light sensors
- **Power:** built-in 700 mAh LiPo, magnetic charging cable
- **Form factor:** 85 × 55 × 6.5 mm, IP65
- **Role / config:** TBD

##### `RAK WisBlock 4631` — RAKwireless
<!-- <details><summary>RAK4631 Photo</summary>
<img src="docs/images/rak4631.jpg" width="400" alt="RAK WisBlock 4631">
</details> -->

Modular WisBlock-based node. Picked up at DEF CON itself.

- **MCU / Radio:** RAK4631 core — Nordic nRF52840 (BLE) + Semtech SX1262 (LoRa)
- **Form factor:** WisBlock base board + snap-on modules (expandable — GPS, sensors, e-ink, solar)
- **Base / modules / enclosure:** TBD
- **Role / config:** TBD

#### Ham radio

##### `Baofeng UV-5R`
<!-- <details><summary>UV-5R Photo</summary>
<img src="docs/images/baofeng-uv-5r.jpg" width="400" alt="Baofeng UV-5R">
</details> -->

Dual-band VHF/UHF handheld transceiver.

- **Bands:** 2 m / 70 cm — 136–174 MHz (VHF) + 400–520 MHz (UHF), FM
- **Power:** ~4–5 W high / 1 W low; BL-5 1800 mAh Li-ion battery
- **Programming:** Kenwood 2-pin connector, CHIRP-compatible (cable: TBD)
- **License / callsign / channel plan:** TBD

##### `N9SAB 100W No-Tune EFHW` — end-fed half-wave HF antenna
<!-- <details><summary>EFHW Photo</summary>
<img src="docs/images/n9sab-efhw.jpg" width="400" alt="N9SAB 100W No-Tune EFHW antenna">
</details> -->

Portable multi-band HF wire antenna (eBay, 2026-08). First piece of the HF
station build — resonant, so no tuner needed.

- **Bands:** 40 / 20 / 15 / 10 m, no tuner
- **Power:** 100 W
- **Type:** end-fed half-wave wire + matching transformer
- **Radio to drive it:** none yet — HF rig planned, likely Icom IC-7300
- **Deployment spot:** TBD

##### `ECO-WORTHY 12V 30Ah LiFePO4` — portable power
<!-- <details><summary>LiFePO4 Photo</summary>
<img src="docs/images/eco-worthy-lifepo4-30ah.jpg" width="400" alt="ECO-WORTHY 12V 30Ah LiFePO4 battery">
</details> -->

Battery for the HF station build — will run the rig off-grid / portable
(POTA-style) and double as backup power.

- **Chemistry / capacity:** LiFePO4, 12 V 30 Ah (~384 Wh)
- **BMS:** built-in; 4000+ deep-cycle rated
- **Form factor:** drop-in replacement for a 12 V 35 Ah SLA
- **Charger / powerpole wiring:** TBD

#### SBCs & microcontrollers

| Device | Notes |
|---|---|
| Raspberry Pi 3 | Model/revision, OS, and role TBD |
| Arduino | Board model TBD |
| Arduino Mini | Details TBD |

---

## Network

- **CNI:** Cilium (no kube-proxy) + **Cilium Gateway API** for ingress & LB IPAM.
- **Gateway:** `main-gateway` at **`.202`**, wildcard TLS for `*.franpolignano.com`. Web UIs reach the cluster via `HTTPRoute`.
- **LoadBalancer pool:** `.200–203` (Cilium LB IPAM). Most services share `.201` via the `lbipam.cilium.io/sharing-key: "platform"` annotation.

| IP:port | Service |
|---|---|
| `.200:32400` | plex |
| `.201:7878` | radarr |
| `.201:8989` | sonarr |
| `.201:8080` | sabnzbd |
| `.201:5000` | weight-dashboard |
| `.202:80,443` | main-gateway (all `*.franpolignano.com` web UIs) |
| `.203:80` | open-webui |

(Full list in [`gitops/README.md`](gitops/README.md).)

---

## Deploy a cluster

Full docs: [`cluster/README.md`](cluster/README.md). Quick version:

```bash
cd cluster

# 1. Configure (both files are gitignored)
cp config.yml.example config.yml
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
#   - config.yml: IPs, cluster settings, app toggles, and the argocd block
#                 (already defaulted to this repo: repo_url=frans-homelab, path=gitops/apps)
#   - terraform.tfvars: Proxmox password + SSH public key

# 2. Deploy (Terraform builds VMs, Ansible installs k8s + Cilium + ArgoCD)
./deploy.sh
#   or override: ./deploy.sh kubeadm metallb --memory 8192 --cores 4

# 3. Use it
export KUBECONFIG=$(pwd)/kubeconfig
kubectl get nodes
```

With `apps.argocd: true`, the bootstrap installs Argo CD and applies the root
`app-of-apps` Application pointing at **`gitops/apps`** in this repo — so the
GitOps layer comes up on its own.

**Tear down:** `cd cluster && ./destroy.sh` (`--cluster <name>` for a specific one).

---

## Deploy / change apps (GitOps)

> **SSO / Keycloak:** how the login flow works, with a diagram and every app's
> callback: [`gitops/workloads/keycloak/README.md`](gitops/workloads/keycloak/README.md#how-it-works-plain-english-refresher).

Full docs + ops runbook: [`gitops/README.md`](gitops/README.md). The flow:

1. `gitops/workloads/<name>/` — the k8s manifests.
2. `gitops/apps/<name>.yaml` — an Argo CD `Application` pointing at `gitops/workloads/<name>`.
3. Secrets go in a gitignored `secret.yaml` applied out-of-band (never commit a real Secret).
4. `git push` — the root `app-of-apps` picks it up and Argo syncs within a few minutes.

All apps run with **automated sync, prune, and self-heal**, so `main` and the cluster stay in lock-step.
