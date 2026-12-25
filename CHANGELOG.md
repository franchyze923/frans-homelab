# Changelog

All notable changes to the homelab are recorded here — both **cluster**
(provisioning, nodes, storage) and **GitOps** (apps). Newest first. Going
forward, every change gets an entry here.

## 2026-12-25

### Fitness: Strava API sync
Strava subscription renewed, so the API app (client_id 32172) is active
again. New hourly CronJob `strava-sync` (`workloads/fitness/strava-sync.yaml`,
:37, out-of-band Secret `strava-api` built from
`cluster/strava-credentials.txt`): lists every Strava activity into the new
table `strava_activities` (title, description, gear, kudos, Strava's JSON),
and stores workouts no Garmin recording covers (Apple Watch, Strava app) in
`activities` as `source = 'strava'` with per-second streams and laps; Strava's
JSON is archived under `raw/strava/<year>/<id>.strava.json.gz` (the API has no
original file). First runs added the 3 activities the 12-18 export import had
missed. `garmin-sync` now takes Strava titles for Endurain from
`strava_activities` instead of the hand-loaded export, and uses the Strava id
`strava-sync` matched by start time. Activities added this way are not fed to
Endurain.

### garmin-sync: stale NFS handle again
`garmin-sync` failed hourly for ~4 h (CreateContainerError, `stale NFS file
handle` on `fitness-archive-pv`, node `ubuntu-26-desktop-node`), same as
12-19. Cleared the same way: deleted the stuck Job, dropped caches on the
node. The durable fix on the NAS is still open.

## 2026-12-21

### Immich: v4.0.0 -> v4.0.1
Server + ML (`-cuda`) bumped to `v4.0.1` (bug-fix release, mostly image
processing; plugin version upgrade fixed). Its one breaking note, VectorChord
minimum 0.4, is already met (`vchord` 1.5.0 on the pg19 image), so no database
image change. Fresh DB dump taken first (`immich-db-backup-20261221T193228`).

### Frigate restarted: detection was stuck
`kubectl rollout restart deploy/frigate` at 11:38 EST. The ONNX detector hung
three times after the GPU node's unclean reboot on 12-20 (20:46, 21:50, 07:49
EST); the watchdog restarted it each time, but after the third the camera
processor never resumed (`process_fps` 0.1, `detection_fps` 0), so no alerts
were created after 07:39 and recording segments were being discarded from
cache. No manifest change. Cause of the detector hangs not found (no Xid/NVRM
errors, no OOM, no thermal slowdown).

### GPU exporters restarted: no GPU after the node reboot
`nvidia-gpu-exporter` and `nvidia-gpu-process-exporter` had been running since
the 12-20 reboot without their GPU slice injected (no `NVIDIA_VISIBLE_DEVICES`,
no `nvidia-smi` in the container), so every scrape failed and Prometheus had no
GPU metrics. `kubectl rollout restart` of both fixed it. No manifest change.

## 2026-12-20

### Tried and removed: Agent DVR
Deployed Agent DVR (iSpy, `mekayelanik/ispyagentdvr:8.4.3.0`) alongside
Frigate for a few hours as a simple traditional NVR, then removed it the same
day. Agent DVR gates "remote access" behind a subscription and decides what
is remote from the client address it sees; behind the gateway it saw a
cluster-internal IP and showed a subscription page, and behind a LoadBalancer
on `192.168.40.201:8090` the page loaded but the UI sat on "Connecting". Not
worth fighting for a trial. Everything was reverted: Argo app, workload,
homepage tile, and the temporary `rtsp` 8554 port on the `frigate` Service.
Frigate was never touched otherwise. If an NVR trial comes up again, pick
one without a local/remote licence check (Viseron, MotionEye, Kerberos.io).

### Removed the unused Immich library PV (`FranData/immich`)
Dropped the static NFS PV/PVC `immich-library` and its `/data/library` mount
on `immich-server`. It was provisioned in June as the home for uploaded
originals, but the share only ever held Immich's `.immich` marker file: all
129k assets are external-library assets indexed in place from
`FranData/FranHomeMedia` and `FranData/FamilyHomeMedia`, and nothing has been
uploaded directly. Having an empty `immich` folder on the NAS was just
confusing. The PV had `Retain`, so nothing on Unraid was touched; the empty
`/mnt/user/FranData/immich` folder can be deleted by hand. Any future direct
upload lands in `/data/upload` on the `immich-data-lh` Longhorn volume.

Gotcha hit on rollout: Immich records which storage folders it has verified
(`mountChecks` in system metadata) and refuses to start if a previously
verified folder loses its `.immich` marker, treating it as an unmounted
volume. After the NFS mount went away, `/data/library` was just an empty
directory on the Longhorn volume and `immich-server` crash-looped with
`Failed to read (/data/library/.immich)`. Fixed by writing the marker by hand
(`printf "$(date +%s%3N)" > /data/library/.immich` inside the pod); it lives
on the persistent volume so this is a one-time fix. A from-scratch install
is unaffected (Immich creates markers itself when the check flag is unset).

## 2026-12-18

### Fitness database: Endurain feed, phone workouts, weight
`garmin-sync` now also (1) uploads each archived Garmin file to Endurain,
(2) pulls back activities that reached Endurain another way (its phone app /
Apple Health) as `source = 'endurain_app'`, and (3) copies Withings scale
readings from `weight-dashboard` into `body_measurements` / `weight_daily`.

### Endurain (trial)
New app `endurain` (v0.22.3 + its own Postgres 18) at
`endurain.franpolignano.com`. Fed from the original activity files archived
by `fitness`/`garmin-sync`, not from Endurain's own Garmin login.

### Steps dashboard reads the fitness database
`steps-dashboard` no longer logs in to Garmin Connect with email/password
(unofficial `garminconnect` library). It now copies daily steps from the
`fitness` database through the read-only `fitness_ro` login (Secret
`fitness-db-ro`). Secret `garmin-creds` and the token store on the PVC were
deleted. `garmin-sync` now refreshes recent health days every run
(`HEALTH_REFRESH_HOURS=0.5`) so today's count stays current.

### Strava Globe and Strava sync removed
Deleted `strava-globe` (Deployment, Service, route `tracks.franpolignano.com`)
and the already-disabled `strava-sync` CronJob from the `geoserver` app,
plus `strava-auth.sh`, the `strava-api` Secret and the dashboard tiles.
GeoServer and PostGIS stay; the empty Strava tables and layers were left in
place. Exercise data now lives in the `fitness` app.

### Fitness database (fresh start for exercise data)
New app `fitness` (`apps/fitness.yaml`, `workloads/fitness/`): Postgres 17 +
PostGIS on a 20 Gi Longhorn volume, reachable on the LAN at
`192.168.40.201:5432`. The hourly `garmin-sync` CronJob pulls activities,
their original FIT files and daily health data through Garmin's Personal API
(read-only key in the out-of-band Secret `garmin-api`); the original files
are kept on the NAS under `FranArchives/fitness/raw` and the database is
dumped there nightly as dated files (30 kept). Independent of the old Strava
tables in `geoserver`'s PostGIS, which are left as they were.

### Three dashboards on trial next to Heimdall
New apps `homepage` (gethomepage `v2.10.0`), `homarr` (`v2.16.0`) and
`glance` (`v0.8.8`), all pinned, at `homepage.`, `homarr.` and
`glance.franpolignano.com`. Heimdall stays at `home.franpolignano.com` until
one is picked. Homepage and Glance are configured from a ConfigMap with a
tile per existing app (no API-key widgets yet); Homarr is configured in its
UI, on a 1 Gi Longhorn volume (`homarr-appdata`, no NFS backup yet), with its
encryption key in the out-of-band Secret `homarr-secrets`.

### Immich v4.0.0 and Postgres 19
Immich server + ML `v3.4.3` -> `v4.0.0` (new `/cache` emptyDir on the
server). Its Postgres went 14 -> 19 (`19-vectorchord1.5.0`) through the
`-upgrade` image; the cluster moved from `data/pgdata` to `data/19` on the
same volume and the backup CronJob uses the pg19 image.

### Garage added (to compare with RustFS)
New app `garage` (`apps/garage.yaml`, `workloads/garage/`): single-node
Garage `v2.6.0` (pinned) on a 50 Gi Longhorn volume (`garage-data`). S3 API
at `s3-garage.franpolignano.com` (path-style, region `garage`), built-in web
UI at `garage.franpolignano.com` (admin-token login; Garage has no OIDC, so
no Keycloak). Secrets are in the out-of-band Secret `garage-secrets`.

### RustFS console login through Keycloak
New Keycloak client `rustfs` (realm `homelab`, confidential, PKCE S256) and
`RUSTFS_IDENTITY_OPENID_*` settings on the RustFS Deployment. Every realm
user gets the `consoleAdmin` policy. Client secret is in the out-of-band
Secret `rustfs-oidc`. The root access key login is unchanged.

### RustFS added (S3-compatible object storage)
New app `rustfs` (`apps/rustfs.yaml`, `workloads/rustfs/`): single-node,
single-disk RustFS `1.0.7` (pinned) on a 50 Gi Longhorn volume
(`rustfs-data`). S3 API at `s3.franpolignano.com` (path-style only), web
console at `rustfs.franpolignano.com/rustfs/console/`, both through `main-gateway`. Root
credentials are in the out-of-band Secret `rustfs-credentials` (not in git).
No NFS backup of the data yet.

### Longhorn and the last apps removed from the M5 (VM being shrunk)
Goal: make the M5 VM as small as possible, so it is now control plane only.
`vaultwarden`, `grafana`, `wavelog` (+db) and `hamclock` lost their M5
tolerations/affinity and run on the amd64 workers. Longhorn no longer runs on
the M5 at all: the `longhorn=true` label was removed from `mac-m5-worker` (by
hand), the UI, driver deployer and global manager are pinned to amd64, and the
CSI sidecars went from 3 to 2 replicas. Consequence: a pod with a Longhorn
volume cannot run on the M5 any more. Trade-off: those four apps no longer
survive an R720 outage by sitting on the M5.

### M5 batch 2 moved back, plus Keycloak (M5 is memory-limited)
`heimdall`, `forgejo`, `gitea`, `navidrome`, `tautulli`, `overseerr` (moved to
the M5 a few hours earlier) and `keycloak` (first batch) are back on the amd64
workers: their M5 tolerations/affinity are removed. Reason: the M5 VM has only
6 GB (cut from 8 GB because the Mac host swaps) and is a control-plane node
(API server ~1 GB); it was at ~72% memory with no swap and limits at 228%.
Still on the M5: `vaultwarden`, `grafana`, `wavelog` (+db), `hamclock`.
Rule: do not add workloads to the M5 without checking its real memory first;
unlike the Proxmox VMs it cannot simply be grown.

## 2026-12-17

### Second batch of apps moved to the M5
`heimdall`, `forgejo`, `gitea`, `navidrome`, `tautulli`, `overseerr`
(~0.9 GB RAM together; all images verified amd64+arm64). `metube` was
included at first and reverted: its Deployment is RollingUpdate with an RWO
volume, so the new pod on the M5 could never attach while the old one ran,
and the M5 VM (6 GB) was already at 72% memory. Same pattern as the
first batch: tolerations for the M5's two taints, required affinity "M5 or any
non-control-plane node", preferred M5; the backup CronJobs got the tolerations
too (they follow the app via podAffinity). Main benefit is resilience, not speed: an
app on the M5 survives an R720 outage (its volume keeps the Ryzen replica).
Volumes attached on the M5 do all I/O over the network (no local replica).
Not moved: the *arr apps and SABnzbd (need more RAM on the M5 VM first).

### VM memory rebalanced: gpu box 33 -> 64 GB, desktop node 32 -> 24 GB
- **R720:** VM 107 `ubuntu24-gpu-box` to 64 GB (host has 188 GB; the two
  retired workers had freed 32 GB). It now carries most workloads.
- **Ryzen:** VM 100 `ubuntu-26-desktop-node` to 24 GB. The host (39 GB) was
  overcommitted at 40 GB of VMs; now 32 GB, ~27 GB free on the host.
- Each VM was drained, shut down, resized and started in turn, waiting for all
  34 Longhorn volumes to be `healthy` in between.

**Incident during this change (cause: the earlier temporary-disk cleanup).**
On the desktop node Longhorn keeps its engine binaries in
`/var/lib/longhorn/engine-binaries` (a hostPath, independent of where the data
disk is). That path was on the temporary disk that was unmounted and deleted,
so the instance-manager pod kept a dead mount: running volumes were fine but
no new engine/replica process could start there (`fork/exec ... input/output
error`). It only showed when the gpu box was drained and pods moved over:
Immich, Jellyfin, Navidrome, Gitea and PostGIS were down ~25 min. No data
loss -- the gpu-box replicas stayed healthy and Longhorn's instance-manager
PDB refused the drain. Repaired in place (bind-mounted the good directory
inside the instance-manager's mount namespace), then cleared for good by the
desktop node's reboot.

**Lessons**
- Never unmount/remove whatever backs `/var/lib/longhorn` on a Longhorn node
  while its instance-manager pod is running, even if no replicas live there.
  On the desktop node that directory is now on the system disk; the data disk
  is `/var/lib/longhorn-ssd`.
- Longhorn does not rebuild or count replicas on a **cordoned** node: uncordon
  before expecting replicas to come back, and expect `kubectl drain` to stall
  on the instance-manager PDB if the *other* storage node is cordoned.
- `qm shutdown` of these VMs can take longer than 3 minutes; don't chain the
  next step on its exit code.

### Longhorn: gpu-box disk grown to match the Ryzen SSD
VM 107 `scsi1` 400 -> 480 GB (`qm resize`, online `resize2fs`), so both data
disks are ~470 GB. Reserve on the gpu-box disk lowered from 30% (117 GB) to
50 GB to match `ssd-477` (set on the Longhorn node, not in Git). With ~420 GB
schedulable per side, `storageOverProvisioningPercentage` dropped 300 -> 200.
Note: `speedy-nvme-drive` is now ~896 GB provisioned of 913 GB (47% actually
used), so there is no more un-overcommitted room to grow VM disks on it.

### `mac-m1-worker` retired (6 nodes -> 5); Longhorn on its permanent disks
- **M1 removed:** with Ceph gone it ran only system pods. Drained,
  `kubeadm reset`, kubelet disabled, node deleted, VM powered off (not
  destroyed -- delete it on the Mac when convenient). `boinc-arm`
  (StatefulSet, Service, M1 prefs override) removed from `boinc.yaml`.
  Cluster is now 5 nodes on 3 machines: master + gpu box (R720), ryzen
  control plane + desktop node (Ryzen), M5.
- **477 GB SSD -> Longhorn:** hot-detached from VM 101
  (`k8s-cp-old-ryzen-node`) and passed through to VM 100
  (`ubuntu-26-desktop-node`) as `scsi3`, no VM stopped. ext4 at
  `/var/lib/longhorn-ssd`, Longhorn disk `ssd-477` (50 GB reserved). The two
  temporary disks were evicted (all 34 replicas rebuilt onto the SSD, volumes
  healthy throughout), removed from Longhorn, unmounted, and their virtual
  disks deleted (120 GB on `local-lvm`, 350 GB on the 4 TB HDD -- both pools
  back to where they started).
- **R720:** the master's 150 GB former-OSD virtual disk (`vm-135-disk-0`,
  `local-lvm`) hot-detached and deleted.
- Final layout: every volume has one replica on the gpu box's NVMe-backed disk
  and one on the Ryzen SATA SSD. ~91 GB used per side.

### Rook-Ceph removed; Longhorn is the default storage class
Done the same day as the migration (no soak, by choice).
- `longhorn` is now the default StorageClass (`persistence.defaultClass: true`).
- The 33 Ceph PVCs kept as rollback were dropped from the manifests and pruned
  by Argo CD; the three leftover BOINC PVCs were deleted by hand. `boinc-arm`
  (M1) is scaled to 0 -- its volume was on Ceph and the M1 is not a Longhorn
  node. Gotcha: `Completed` pods (last night's backup jobs, the copy jobs)
  still hold PVC protection, so those PVCs sat in `Terminating` until the
  finished Jobs were deleted.
- Teardown order: StorageClass -> `CephObjectStoreUser`/`CephObjectStore`
  (`my-store`, never used) -> `CephBlockPool` -> `CephCluster` with
  `cleanupPolicy.confirmation: yes-really-destroy-data` (cleanup jobs ran on
  all four nodes) -> operator, `rook-ceph` namespace, 19 CRDs, cluster RBAC,
  `ceph-mon` node labels, `/var/lib/rook` on every node.
- `ceph-dashboard` Argo CD app and `ceph.franpolignano.com` route removed.
- Former OSD disks verified blank (no signatures): master `sda` 150 GB,
  `k8s-cp-old-ryzen-node` `sdb` 477 GB (the passed-through SATA SSD), M1 `vdb`
  150 GB.

### Longhorn 1.13.1 installed; storage migration off Rook-Ceph started
Goal: replace Rook-Ceph (which still needs the Wi-Fi M1 for a mon + OSD) with
Longhorn, then retire the M1. Longhorn runs **alongside** Ceph;
`rook-ceph-block` is still the default class.

- **Disks:** new virtual disks, ext4 at `/var/lib/longhorn` (fstab by UUID):
  400 GB on `ubuntu24-gpu-box` (VM 107 `scsi1`, `speedy-nvme-drive`) and
  120 GB on `ubuntu-26-desktop-node` (VM 100 `scsi1`, Ryzen `local-lvm`).
  The Ryzen one is temporary/small: that thin pool is only 137 GB and is now
  over-provisioned (170 GB of volumes), so Longhorn's 30% disk reserve
  (82 GB schedulable) is what keeps it from filling. It gets replaced by the
  477 GB SSD once Ceph gives it back.
- **Node prep** (gpu box, desktop node, M5): `iscsid` enabled, `iscsi_tcp`
  loaded at boot (`/etc/modules-load.d/longhorn.conf`), and
  `/etc/multipath/conf.d/longhorn.conf` blacklisting `sd*` (multipathd was
  active on all three and grabs Longhorn devices otherwise).
- **Install:** `gitops/apps/longhorn.yaml` (Helm chart via Argo CD). 2 replicas,
  hard node anti-affinity = one copy per physical machine (R720 + Ryzen).
  Components pinned with node label `longhorn=true` (gpu box, desktop node,
  M5); data disks only where `node.longhorn.io/create-default-disk=true`
  (gpu box, desktop node). **The M5 attaches volumes but stores nothing.**
  StorageClass `longhorn`, reclaim policy `Retain`.
- **Per-app procedure** (proven on `python-demo` and `heimdall`): run the
  app's backup; commit `replicas: 0` + a new `<name>-lh` PVC; run
  `gitops/scripts/migrate-pvc-to-longhorn.sh <ns> <old> <new>` (rsync + a
  checksum verify that must show 0 differences); commit `replicas: 1` with
  every `claimName` (app **and** its backup CronJob) pointed at `-lh`. The
  Ceph PVC stays in the manifest, unused, as the rollback until Ceph teardown.
- **Gotcha:** files written on the old Rocky workers carry SELinux labels the
  Ubuntu nodes refuse to set; the script skips `security.selinux`.
- **Migrated so far:** `python-demo-pvc` (counter 101 -> 102 across the move),
  `heimdall-config`; then batch 1 (small config volumes): `sonarr`, `radarr`,
  `lidarr`, `sabnzbd`, `tautulli`, `overseerr`, `metube`, `hamclock` (the
  first volume attached on the M5, i.e. over the network); then batch 2
  (apps with their own data, 14 volumes): `vaultwarden`, `keycloak`,
  `grafana`, `forgejo`, `gitea`, `navidrome`, `open-webui` (data only;
  `ollama-models` still on Ceph), `wavelog` (files + MariaDB, copied cold),
  `family-tree`, `gift-list`, `networth`, `steps-dashboard`,
  `weight-dashboard`. All copies verified with 0 differences.
- **Batch 3 (the bigger ones, ~31 GB real data):** `plex-config` (15 GB,
  202k files), `jellyfin-config` (9 GB), `geoserver-data`, `postgis-data`,
  `immich-postgres` + `immich-model-cache`, `elasticsearch-pvc`,
  `ollama-models`; all verified with 0 differences. BOINC's amd64 volume was
  recreated empty on Longhorn instead of copied (delete the StatefulSet + PVC
  *after* Argo CD has the new revision, or it recreates them from the old
  template). Longhorn `storageOverProvisioningPercentage` raised to 300 so
  these fit the small temporary Ryzen disk (scheduling counts provisioned
  size; real usage is a fraction).
- **Lessons from batch 3:** reading from Ceph was the bottleneck (~7-13 MB/s;
  Plex took 20 min to copy and ~25 min to checksum), so run the copy jobs in
  parallel and bring each app back as soon as its own volume verifies. Immich:
  the `immich-library-bootstrap` PostSync hook needs the server, so a sync
  that scales Immich to 0 never finishes -- remove the app's `operation` and
  delete the hook Job before the next sync can apply.
- **UI:** https://longhorn.franpolignano.com (chart's built-in HTTPRoute on
  `main-gateway`; LAN-only, and the UI itself has **no login**).
- **`immich-data` (46 GB, 230k files):** needed more Ryzen-side space than
  the temporary SSD disk has, so `ubuntu-26-desktop-node` got a second
  temporary Longhorn disk: 350 GB from the Ryzen's 4 TB HDD (VM 100 `scsi2`,
  `/var/lib/longhorn-hdd`, Longhorn disk `hdd-temp`, scheduling disabled after
  placement so nothing else lands on it). Copied **while Immich was running**
  (copy job pinned to the server's node, RWO allows that), then the server
  was stopped only for a catch-up rsync + size/mtime verify (0 differences) --
  about 8 minutes of downtime instead of an hour. Writes to this volume wait
  on the HDD until its replica moves to the 477 GB SSD.
- **Still on Ceph:** only `boinc-arm` on the M1 (goes away with the M1) and
  the orphaned `boinc-data-boinc-1/2`. Every app's old Ceph PVC is still
  there, unused, as the rollback.

### `k8s-cluster-prod-worker-1` retired (7 nodes -> 6)
It shared the R720 with `ubuntu24-gpu-box`, so it added no hardware
redundancy. Drained with `ubuntu-26-desktop-node` cordoned so everything
(ArgoCD, ELK, GeoServer/PostGIS, Immich postgres/redis, the small dashboards)
landed on the gpu box rather than the RAM-overcommitted Ryzen host; all pods
came back Running. Then `kubeadm reset`, kubelet disabled, node deleted,
VM 136 set `onboot 0` and shut down (**not destroyed**; frees 16 GB / 12 vCPU
on the R720). BOINC amd64 fleet is now the desktop node only (`replicas: 1`,
worker-1 prefs override removed); PVC `boinc-data-boinc-1` is left orphaned
alongside `boinc-data-boinc-2`. General amd64 workers are now one per
physical host: gpu box (R720) and desktop node (Ryzen). If headroom gets
tight, grow the gpu box VM.

## 2026-12-16

### Immich: v3.4.2 -> v3.4.3
Patch release (2026-12-16) fixing a **critical RCE through exiftool on file
upload**, plus the Prometheus exporter listening fix. Release notes checked:
no breaking changes, no postgres/vectorchord image bump (reference compose
still on `14-vectorchord0.4.3-pgvectors0.2.0`, valkey 9). Bumped
`immich-server` + `immich-machine-learning` (`-cuda`) together. Manual DB
backup taken immediately before (`immich-db-backup-pre-v343` job from the
CronJob, 583M dump on NFS). v4.0.0 is still at rc.3 -- not taken.

### hamclock: 800x480 tried and reverted (still 1600x960)
Tried the base canvas to cut CPU. It made no difference: ~91-93m on the M5 at
both sizes (memory 16Mi -> 5Mi), so the cost is a fixed-rate loop, not the
canvas size. Reverted. The real saving was the move to the M5 (~370m on the
R720 -> ~90m).

### First apps moved to the M5: hamclock, keycloak, wavelog (+db), grafana, vaultwarden
Goal: put the M5's faster, lower-power cores to use and take ~1 GiB off
worker-1 (80% memory). Checked all 45 app images: 31 already publish arm64;
the `franchyze923/*` images, `postgis:17-3.5`, `excalidraw-room`, Frigate
(tensorrt) and Immich ML (cuda) do not.
- Each Deployment now tolerates `arch=arm64` and the control-plane taint, with
  node affinity that **prefers** `hardware=m5` and otherwise allows only
  non-control-plane nodes other than the M1 -- so they fall back to amd64
  workers if the M5 is down (and do not move back on their own afterwards).
- The keycloak / grafana / vaultwarden backup CronJobs got the same
  tolerations; their podAffinity pins them to the app's node (RWO RBD).
- wavelog and its MariaDB had no cpu limit; capped at 1 core each, since the
  M5 is an etcd member.
- `nfs-common` was missing on the M5 (needed for the NFS backup PVs);
  installed by hand -- add it to whatever provisions the next node.

### `k8s-cluster-prod-worker-2` retired (8 nodes -> 7)
It shared the R720 with worker-1 and the gpu box, so it added overhead but no
failure-domain. worker-1 was cordoned for the drain so the ~20 evicted pods
(*arr apps, forgejo, gitea, wavelog, cert-manager, rgw, toolbox) landed on
`ubuntu-26-desktop-node` and `ubuntu24-gpu-box` instead of the node already at
80% memory. Then `kubeadm reset -f`, kubelet disabled, `kubectl delete node`,
VM 137 shut down with `onboot 0` (**not destroyed** -- `qm destroy 137` when
sure). BOINC: `boinc` StatefulSet 3 -> 2 replicas, worker-2 dropped from the
node affinity and its prefs override removed; PVC `boinc-data-boinc-2` is now
orphaned.

### Control plane moved from the M1 to the new M5 (`mac-m5-worker`)
The M1 VM is on Wi-Fi: etcd peer round-trip to it averaged ~29 ms (0.9 ms to
the Ryzen node) and it logged 300-400 ms reads. The new M5 VM
(`192.168.40.244`, arm64, 6 vCPU / 8 GiB, wired) pings at ~1 ms and did
~820 Mbit/s to `worker-2` against ~390-450 for the M1.
- **Static IP on the M5:** it came up on DHCP. `/etc/netplan/50-cloud-init.yaml`
  now pins `192.168.40.244/24` (same shape as the M1's); cloud-init network
  config disabled via `/etc/cloud/cloud.cfg.d/99-disable-network-config.cfg`.
  Original saved in `/root/netplan-backup/`. **The address is inside whatever
  the router hands out -- reserve or exclude .244 there.**
- **M5 joined as control plane:** `kubeadm reset` on the node (Node object
  kept), then `kubeadm join --control-plane` via the VIP with
  `--apiserver-advertise-address 192.168.40.244`. No kube-vip static pod on
  it, same reasoning as the M1. kubeadm added the `control-plane:NoSchedule`
  taint next to `arch=arm64`.
- **M1 demoted to a plain worker:** Ceph `noout` set, `kubeadm reset -f`
  (removed its etcd member), control-plane labels removed from the Node,
  rejoined with a worker token, `noout` unset. `mon-l` and `osd.2` were down
  for ~2 min; all 217 PGs back to active+clean. The M1 still hosts that mon
  and OSD.
- etcd = 3 members (pve master / Ryzen / M5), all healthy. M5 WAL fsync is
  about the same as the pve master's (~86% under 8 ms, p99 ~16 ms). Pre-change
  snapshot: `/var/lib/etcd/pre-m5-join-20261216.db` on the pve master.
- Earlier the same day the API was down ~15:54-18:31 UTC: the M1 and the Ryzen
  node were both off, so etcd had 1 of 3 members and the master's apiserver
  crash-looped (36 restarts). Cause of the two nodes being off not established.

## 2026-12-01

### Open WebUI 0.13.2 -> 0.13.5, LM Studio on the M5 Mac Mini as a second backend
- **Second model backend:** Open WebUI now lists models from both Ollama
  (Tesla P4) and LM Studio on the M5 Pro Mac Mini
  (`http://192.168.40.174:1234/v1`, OpenAI-compatible; needs "Serve on Local
  Network" on). `OPENAI_API_BASE_URLS` / `OPENAI_API_KEYS` added to the
  manifest, but those are PersistentConfig: the config table in `webui.db`
  already held the default `api.openai.com` connection and the DB wins, so the
  `openai.api_base_urls` / `openai.api_keys` rows were updated directly.
- **Update:** pinned tag bumped v0.13.2 -> v0.13.5. Release notes checked:
  0.13.5 has a **database migration** (each chat message stored separately;
  old and new formats are incompatible, so no in-place downgrade) and 0.13.4
  turns image settings into image connections on first start. Backup taken
  first: `~/backups/open-webui-data-pre-v0.13.5-*.tgz` (844M, data dir plus a
  consistent sqlite copy `webui-consistent.db`). Still no backup CronJob.

### Frigate: main camera stream 30 fps / 8 Mbit -> 15 fps / 4 Mbit
Scrubbing recent recordings felt sluggish. Frigate itself was fine (28 ms
inference, no skipped frames, ~1.1 of 4 cores, P4 at 5-9%, VOD playlists in
0.5 s); the cost was client-side -- every seek pulled a ~10 MB, 2560x1920 @
30 fps chunk. Changed the **camera's own encoder setting** (Reolink at
`192.168.100.198`, via its `SetEnc` HTTP API from the Frigate pod): main
stream now **15 fps, 4096 kbps**, resolution (2560x1920) and 2 s keyframe
interval unchanged, so 10 s chunks are ~5 MB. This setting lives in the
camera, not in git -- a camera factory reset reverts it. If stills look soft,
raise the bitrate (up to 8192) and keep 15 fps. Sub stream (detect) untouched.

## 2026-11-29

### Rook v1.14.0 -> v1.15.9, Ceph Reef 18.2.4 -> Squid 19.2.3 (+ OSD on the M1)
Goal: retire the TrueNAS R720 (119 W average via IPMI; `pve` draws 163 W) by
moving `k8s-cp-truenas-node`'s roles to the M1 Mac mini. Blocker found on the
way: **`ceph-osd` segfaults on arm64 in Reef 18.2.4 and 18.2.7** (even
`ceph-osd --version` exits 139 on `mac-m1-worker`); 18.2.2, 19.2.3 and 20.2.0
run, and a full bluestore mkfs + fsck passes on 19.2.3. `ceph-mon`/`ceph-mgr`
were never affected. Fix was the upgrade:
- **Rook:** applied v1.15.9 `common.yaml` + `crds.yaml` (CRDs server-side),
  then `set image` on the operator. Mons/mgrs/OSDs/RGWs rolled in ~9 min; CSI
  went to cephcsi v3.12.3. No holder pods, COSI or `spec.hosting` in use, so
  none of the 1.15 breaking changes applied.
- **Ceph:** patched `cephVersion.image` to `quay.io/ceph/ceph:v19.2.3`; rolled
  in ~12 min. Rook did **not** finalize the release flag on its own -- ran
  `ceph osd require-osd-release squid` by hand. Toolbox image bumped too.
- **M1:** VM raised to 4 vCPU / 7.2 GiB, root grown 31 G -> 147 G (test image
  pulls had tripped DiskPressure and evicted the prepare pods), blank 150 G
  `vdb` became **`osd.2`**. Failed pre-upgrade attempts left a never-up
  `osd.2` entry; purged it and zeroed the head of `vdb` before the retry.
- `cluster/ansible/rook-ceph.yml` updated to the new versions.

- **M1 joined as control plane 4/4:** `kubeadm reset` on the node (Node object
  kept, so labels/taints/`osd.2` survived; Ceph `noout` set for the ~2 min),
  then `kubeadm join --control-plane` via the VIP. etcd now has 4 members
  (arm64 + amd64 mixed, all healthy). Pre-join etcd snapshot left at
  `/var/lib/etcd/pre-m1-join-20261129.db` on `k8s-cluster-prod-master`.
  Deliberately **no kube-vip static pod** on the M1 (its NIC is a macOS
  bridge; an ARP-announced VIP landing there is untested). kubeadm added the
  `control-plane:NoSchedule` taint, so `boinc-arm` (tolerates only `arch`)
  keeps running but will not reschedule there until the taint is removed or
  tolerated.

- **Mon moved to the M1 (2026-11-30):** labelled `mac-m1-worker`
  `ceph-mon=true`, unlabelled the truenas node, scaled `rook-ceph-mon-g` to 0
  and let Rook fail over after its 10-min timeout. **First attempt failed:**
  the new `mon-i` pod hit `didn't satisfy existing pods anti-affinity rules`
  against Rook's still-terminating `mon-i-canary` on the same node, and the
  scheduler never retried it after the canary was gone; Rook rolled back after
  5 min and waited another 10. On the second attempt, deleting the Pending
  `mon-i` pod once the canary had disappeared made it schedule in seconds.
  Mons are now `c` (pve) / `h` (Ryzen desktop) / `i` (M1). Cluster ran on 2/3
  mons for ~55 min in total.
- **`osd.0` drain started** (`ceph osd out 0`) once 3 mons were back.

- **`osd.0` purged, `k8s-cp-truenas-node` removed (2026-11-30):** drain
  finished clean (`safe-to-destroy` passed). With the Rook operator scaled to
  0 (so `useAllDevices` could not resurrect it): scaled `rook-ceph-osd-0` to
  0, `ceph osd purge 0`, `ceph osd crush rm k8s-cp-truenas-node`, deleted the
  deployment. Then cordon + drain, `kubeadm reset -f` on the VM (removed its
  etcd member), kubelet disabled, `kubectl delete node`, operator back to 1.
  etcd = 3 members (pve master / Ryzen / M1), mons `c`/`h`/`i`, 3 OSDs,
  all PGs clean. Pre-removal etcd snapshot:
  `/var/lib/etcd/pre-truenas-removal-20261130.db` on the pve master.

- **TrueNAS VM shell created on `pve` (2026-11-30):** VM **240** `truenas`
  -- q35 / OVMF, host CPU, 4 cores, 32 GiB fixed (balloon off, needed for
  passthrough), 32 G boot disk on `local-lvm`, virtio NIC on `vmbr0`,
  `TrueNAS-SCALE-25.10.7.iso` attached (sha256 verified; same version as the
  saved config). Left stopped, not installed, `onboot` off, no `hostpci0` yet.
  `pve` has no SAS/RAID controller of its own (boots from onboard SATA + NVMe),
  IOMMU is on and PCI2/6/7 are free, so the R720's HBA can be passed through
  whole. **`FranPool` is a 5-disk stripe (no redundancy)** -- verify second
  copies before pulling drives.

- **TrueNAS moved into `pve` as VM 240 (2026-11-30):** old R720 shut down;
  its integrated SAS2308 HBA (IT mode) moved into `pve`'s empty controller
  slot, the 5 pool drives into `pve`'s bays; HBA passed through
  (`hostpci0: 0000:03:00.0,pcie=1,rombar=0`), config uploaded, back on `.240`
  (VM NIC reuses the R720's MAC for the existing DHCP reservation). Gotchas:
  console was unreadable until `vga: virtio`; the old `boot-pool` SSD had to
  be pulled before first boot; `pve` was down twice (~45 min in total), during
  which Rook failed mon `c` over to a new mon **`j`** on the same node (mons
  now `h`/`i`/`j`). Ceph `noout` + cordon of `ubuntu-26-desktop-node` during
  the outage, both reverted. node-fencer correctly did nothing (no Ready
  majority). `pve` fans back to manual 20% afterwards (reset by the reboots).
  Net power: `pve` 163 W -> 192 W, R720 -119 W = **~90 W saved**.
  Still to clean up in the TrueNAS UI: stale `VM_Pool` entry, the old k8s VM
  definition, and the 120 GiB `zfs_arc_max` init script.

- **M1 control-plane taint removed (2026-11-30):** `kubectl taint node
  mac-m1-worker node-role.kubernetes.io/control-plane:NoSchedule-` so
  `boinc-arm` can reschedule there; the `arch=arm64` taint still keeps general
  workloads off.

- **Ryzen host: old TrueNAS boot SSD reused as VM storage (2026-11-30):**
  host shut down ~8 min to fit the 256 GB Inland SSD (s/n `21120225603051`;
  SMART passed, 79% life, 36.5k h). Wiped (ZFS labels, GPT, discard) -- this
  ends the TrueNAS rollback path -- and added as LVM-thin storage `ssd-inland`.
  `ubuntu-26-desktop-node`'s disk live-moved onto it and grown 100 G -> 160 G
  (root fs 74% -> 46%), which cleared Ceph's `MON_DISK_LOW` on mon `h`;
  `local-lvm` 81% -> 9%. Ceph `noout` set for the shutdown and cleared after.
  Host has no BMC: CPU package ~50 W by RAPL, whole box estimated 80-95 W.

- **Ceph `TOO_MANY_PGS` silenced (2026-11-30):** `ceph config set global
  mon_max_pg_per_osd 300` (was 250; ~254 PGs per OSD with 3 OSDs, mostly the
  15 RGW pools). Cluster is `HEALTH_OK`.

- **`practice-store` object store deleted (2026-11-30):** no buckets, users or
  OBCs on it. Rook removed the RGW and its pools; the dying gateway re-created
  an orphan `practice-store.rgw.log` pool (32 PGs), removed by hand. PGs
  297 -> 217, `mon_max_pg_per_osd` override removed (default 250 again).
- **Ryzen host apt fixed:** `pve-enterprise` and `ceph` enterprise repos were
  enabled without a subscription (401 on `apt-get update`); set
  `Enabled: false` in both `.sources` files, same as `pve`.
  Then full-upgraded (71 packages) and rebooted: Proxmox VE 9.3.1, kernel
  7.0.14-31-pve. Both VMs, `ssd-inland`, etcd and Ceph came back clean.

- **`pve` upgraded (2026-11-30):** Proxmox VE 9.2.3 -> 9.3.1, kernel 7.0.6 ->
  7.0.14-31-pve, ~10 min outage with Ceph `noout`. HBA passthrough (TrueNAS
  VM 240, autostarted, `FranPool` ONLINE) and Tesla P4 passthrough both
  survived the new kernel; fans re-set to manual 20% (lost on reboot).

**Follow-ups** (M1 VM `.168` DHCP reservation added on the router 2026-11-30; TrueNAS UI cleanup of `VM_Pool`, the old VM and the ARC script done)**:** kube-vip runs on only two masters
now (pve + Ryzen). Found and not fixed: `gitea-data-backup` pod
wedged in ContainerCreating since mid-October (last success 2026-10-16),
`overseerr-config-backup` has never succeeded, and mon `h` warned low disk
(`ubuntu-26-desktop-node` root 70% full; fixed 2026-11-30, see below).

### New: node-fencer -- automatic recovery from a dead node
The Ryzen Proxmox host (.9) went hard-off again (~18:37 UTC), taking
`ubuntu-26-desktop-node` and `k8s-cp-old-ryzen-node` with it. Same failure
as 2026-08-28 and 2026-10-01: pods on the dead node sat in Terminating, their
RWO Ceph volumes stayed attached, and the replacements (immich-server,
geoserver, postgis, open-webui, sonarr) hung in ContainerCreating with
Multi-Attach errors until the `node.kubernetes.io/out-of-service` taint was
added by hand. `gitops/workloads/node-fencer/` now does that automatically: a
every-minute CronJob taints a node once it has been NotReady for 5 minutes
AND its kubelet (10250) and ssh (22) ports both time out (a "connection
refused" means the host is up with a broken kubelet, which is NOT fenced)
AND a majority of nodes are still Ready. It removes the taint when the node
reports Ready again. Expected hands-off recovery: ~6-7 min after a node
dies, plus fsck time for big volumes (immich's 300 Gi took ~2 min).
`DRY_RUN=1` on the CronJob logs decisions without tainting. Not covered:
a node that is alive but network-isolated is fenced without a Ceph-side
blocklist (would need CSI-Addons NetworkFence, currently disabled).

## 2026-11-26

### New app: forgejo (`forgejo.franpolignano.com`) -- trial
Forgejo 17.0.2 (`codeberg.org/forgejo/forgejo`, pinned) deployed alongside
gitea to try it out. ArgoCD Application `gitops/apps/forgejo.yaml`, workload
in `gitops/workloads/forgejo/`: namespace, 5 Gi RBD PVC (`forgejo-data`),
Deployment (Recreate, sqlite), Service, HTTPRoute on `main-gateway`, and
`forgejo-ssh` LoadBalancer on the shared `192.168.40.201` at port **2222**
(gitea keeps 22). Install wizard skipped (`INSTALL_LOCK`) and registration
disabled; admin user created via CLI, credentials in
`cluster/forgejo-credentials.txt` (gitignored). No NFS backup CronJob yet --
add one before keeping anything here that lives nowhere else.

## 2026-11-25

### New app: gift-list (`gift-list.franpolignano.com`)
Polignano family Christmas gift list (Flask/gunicorn + SQLite), image
`franchyze923/gift-list:latest` built from the private `gift-list` repo.
ArgoCD Application `gitops/apps/gift-list.yaml`, workload in
`gitops/workloads/gift-list/`: namespace, 1 Gi RBD PVC (`gift-list-data`,
holds `list.db`), Deployment (Recreate), Service, HTTPRoute on
`main-gateway`. `FAMILY_PASSWORD` comes from an optional out-of-band Secret
`gift-list-password` (not created; no prompt without it). Independent of
the Fly.io copy at `wishlist.polignanofamily.com` -- separate database,
starts empty.

### Removed app: weekly-sitrep (`sitrep.franpolignano.com`)
Deleted the ArgoCD Application (`gitops/apps/weekly-sitrep.yaml`) and its
workload dir; app-of-apps prunes the Application and its finalizer cascades
the namespace `weekly-sitrep` (Deployment, Service, HTTPRoute, 1 Gi RBD PVC,
out-of-band Secret `weekly-sitrep-oidc`). SQLite DB (3 projects, 3 reports,
0 users) copied off the PVC first to `~/backups/weekly-sitrep-2026-11-25/`
on the admin host. Left in place: Keycloak client `weekly-sitrep` (realm
`homelab`), the Docker Hub image, and the source repo.

### Immich: v3.4.1 → v3.4.2
Patch release (2026-11-18), bug fixes only: CSP hashes for external
styles, integrity-report downloads, Prometheus exporter listening,
VAAPI `range=pc` dropped, a few web UI fixes. Release notes checked: no
breaking changes, no postgres/vectorchord image bump (reference compose
still on `14-vectorchord0.4.3-pgvectors0.2.0`, valkey 9). Bumped
`immich-server` + `immich-machine-learning` (`-cuda`) together. Manual DB
backup taken immediately before (`immich-db-backup-pre-v342` job from the
CronJob, 583M dump on NFS).

## 2026-11-15

### Immich: v3.3.6 → v3.4.1
Minor + one patch release (v3.4.0 released 2026-11-10, v3.4.1 on
2026-11-11). Release notes checked first: no breaking changes, no
postgres/vectorchord image bump required (reference compose still on
`14-vectorchord0.4.3-pgvectors0.2.0`, valkey 9). Bumped `immich-server` +
`immich-machine-learning` (`-cuda`) together, per the pin-both-together
rule. Manual DB backup taken immediately before
(`immich-db-backup-pre-v341` job from the CronJob, 583M dump on NFS).
v3.4.0 highlights: a batch of 16 security fixes (shared-link metadata and
album-member exposure, partner timeline/locked-asset scoping, OAuth state
cookies, symlink following, CSP no longer ships `unsafe-inline`), JPEG XL
support, tags on mobile, workflow `missing`/`present` EXIF match types plus
an OCR trigger and OCR text filter, de-duplicated camera make/model
display, faster album and shared-link queries. v3.4.1 fixes the
shared-link performance regression and the Prometheus exporter bind
address. Still not taken: `MACHINE_LEARNING_MODEL_REVISION=v2` -- now the
default in the upstream compose file, but it is an env var and unset here,
so ML stays on the v1 models.

## 2026-11-08

### Updates: Open WebUI 0.9.6 → 0.13.2 (+ Ollama 0.34 → 0.40.15), Radarr 6.3.0 → 6.4.4, Lidarr 3.1.0 → 3.1.6, Sonarr 4.0.19 → 4.0.20, SABnzbd 5.1.3 base-image rebuild
All five had been on the images pulled 2026-09-11. radarr/lidarr/sonarr/
sabnzbd/ollama run floating `:latest` with `imagePullPolicy: Always`, so a
`kubectl rollout restart` was the whole update (nightly config backups
verified fresh first). **Open WebUI was different:** it ran the floating
dev tag `:main` with the default `IfNotPresent`, so no restart would ever
have re-pulled it -- pinned it to the release tag `v0.13.2` in
`open-webui.yaml` instead (comment there says how to bump next time).
0.10 → 0.13 carries two security advisories and several DB migrations; the
`open-webui-data` PVC has **no backup CronJob**, so a manual tarball was
taken first (`~/backups/open-webui-data-pre-v0.13.2-*.tgz`, 805M). All
alembic migrations ran clean, OIDC provider still registered, Ollama
models PVC untouched.

**Found and fixed: RollingUpdate deadlock on single-replica apps.** sonarr,
open-webui and ollama had no `strategy`, so the default RollingUpdate
started the new pod before stopping the old one; when the scheduler put it
on a different node it sat in `Multi-Attach` on the RWO Ceph PVC (sonarr,
open-webui) or `Insufficient nvidia.com/gpu` (ollama) indefinitely, and
deleting the old pod just made the old ReplicaSet recreate it on the node
that holds the volume. Set `strategy: type: Recreate` on all three (radarr,
lidarr, sabnzbd already had it; the rest of the single-replica RWO fleet
should be audited the same way). Follow-up: give `open-webui-data` the
standard nightly NFS backup CronJob like the *arr apps have.

### keycloak: plain-English auth-flow explainer + diagram in the README
Added a "How it works" section to `gitops/workloads/keycloak/README.md` for
re-reading after time away: OIDC vocabulary mapped to this lab (realm
`homelab`, the six clients, discovery URL, the auth/token/userinfo
endpoints, ID/access/refresh tokens, the Keycloak-side SSO cookie and the
12 h / 14 d / 30 d lifespans), a Mermaid sequence diagram of the
Authorization Code flow using Grafana as the worked example, a per-app
table of how each client learns about Keycloak and its callback path
(verified against the live clients via the admin API), and a short
"when it breaks, look here" list. Linked from the gitops README app table.
Docs only, no cluster change.

### Immich: v3.2.4 → v3.3.6
Minor + five patch releases (v3.3.0 released 2026-10-07; v3.3.6 on
2026-11-04; v3.3.2 was a sacrificed release). v3.4.0 is still RC, so not
taken. Release notes checked first: no breaking changes, no
postgres/vectorchord image bump required. Bumped `immich-server` +
`immich-machine-learning` (`-cuda`) together, per the pin-both-together
rule. Manual DB backup taken immediately before
(`immich-db-backup-pre-v336` job from the CronJob, 583M dump on NFS). Also
fixed the Immich README, which still said v3.0.1/v3.1.0 in two places.
v3.3.0 highlights: shared people management, birthday memories,
auto-stacked mobile edits, OAuth claims synced on every login, higher
quality thumbnails (existing ones unchanged unless thumbnail generation is
re-run for all assets), new PP-OCRv6 models. Not taken yet: the opt-in
`MACHINE_LEARNING_MODEL_REVISION=v2` optimized ML models (same outputs,
faster, less memory -- worth trying for the P4 VRAM creep that the
ml-healer papers over; first model load is slower). TensorRT RTX only
applies to Ampere+ GPUs, so not relevant to the Pascal P4.

## 2026-11-02

### geoserver: 30-day silent outage found and repaired (PostGIS data lost)
Health review found the `geoserver` namespace AND its ArgoCD Application had
been recreated 2026-10-02 21:20 UTC (no commit, no changelog entry; the day
after the Ryzen-host hard-off). The rebuild came up without its four
out-of-band Secrets (`geoserver-admin`, `postgis-credentials`, `strava-api`,
`cesium-ion`), so GeoServer/PostGIS sat in CreateContainerConfigError and
the hourly `strava-sync` failed every hour for a month; ArgoCD showed
Synced/Degraded and nothing alerted. Re-applied all four Secrets from
`cluster/*.txt`. GeoServer's `restore-data` init had already restored its
data dir from the NFS tarball, so workspace/layers/datastore came back
intact. **PostGIS data is gone:** the new PVC was empty, and the nightly
`postgis-gis.sql.gz` on NFS was overwritten with a 20-byte empty gzip
during the repair -- deleting the 30-day-stuck `postgis-backup` job made the
CronJob controller fire a catch-up run immediately, which started the
moment the Secret existed and dumped a database that was still booting;
`pg_dump | gzip > file` masks pg_dump's failure (no pipefail, no
`.partial` rename like immich's fix), so the job reported success. No RBD
trash/orphan image exists for the old PVC. Lesson: **suspend the CronJob
(or finish the restore) BEFORE deleting a stuck backup Job.** Bootstrapped
the empty DB by hand (sync-job tables, `strava_activities_globe`
materialized view + unique index, empty `strava_tracks` in OGR GPX shape);
all three layers answer WFS (0 features), globe page serves. Re-backfill
from Strava is blocked: the API app (client_id 32172) is **Inactive** at
Strava's end (`/athlete` -> 403 `Application Status Inactive`); refresh
token itself still works and is persisted in `strava_auth`. Needs manual
reactivation at strava.com/settings/api, then the documented backfill loop
(`kubectl create job --from=cronjob/strava-sync`, ~100 activities per
15-min window, ~1000 total). Follow-ups: harden `postgis-backup` with the
`.partial` pattern; find what deleted the ArgoCD app on 2026-10-02.

### k9s 0.50.18 -> 0.51.0 on the admin host + `update-k9s.sh`
k9s on the kubectl/argocd admin box was a hand-installed release RPM
(`@@commandline`), so dnf never saw updates for it. Bumped to 0.51.0 by
hand (download RPM + `checksums.sha256`, `sha256sum -c`, `dnf upgrade` on
the local file). Wrapped the same steps in
[`gitops/scripts/update-k9s.sh`](gitops/scripts/README.md) (`--check`,
`--force`, pin a tag). Looked at COPR as a repo-based alternative:
`emanuelec/k9s` is the only EL9 build that tracks upstream (0.51.0 within
days; `luminoso/k9s` stale at 0.50.11, `che/k9s` dead since 2023) but
decided to stay on the project's own artifacts for now.

## 2026-10-22

### New app: weekly-sitrep (`sitrep.franpolignano.com`)
Weekly project status reports: one page per week, a card per project with
raw bullets on the left and an executive summary on the right, who-has-
reported progress bar, copy-to-clipboard. LLM summarizer is still a
placeholder. FastAPI + HTMX, SQLite on a 1 Gi Ceph RBD PVC, single replica.
Login via Keycloak (client below) or built-in users (`python -m app.users`
inside the pod). ArgoCD app `weekly-sitrep` → `gitops/workloads/weekly-sitrep`.
Image `franchyze923/weekly-sitrep:latest` (also tagged `0.1.0`), built and
pushed by hand like the other custom apps. Secret `weekly-sitrep-oidc`
(SESSION_SECRET + OIDC_CLIENT_SECRET) applied out-of-band. First rollout
crash-looped with `unable to open database file`: the image runs as uid
10001 (non-root, unlike the other custom apps) and a fresh RBD volume is
root-owned; fixed with pod `securityContext` runAsUser/runAsGroup/fsGroup
10001. Verified: `/healthz` reports v0.1.0 build f8e2e52 over TLS, OIDC
redirect carries the production callback URL, ArgoCD Synced/Healthy.

### Keycloak: new `weekly-sitrep` OIDC client
Registered a confidential client `weekly-sitrep` in realm `homelab` for the
new weekly project status app (repo `weekly-sitrep`, not yet deployed).
Standard flow only; redirect URIs `https://sitrep.franpolignano.com/auth/callback`
and `http://localhost:8000/auth/callback` (the latter for local OIDC testing
against the real realm). Created via the admin REST API. Client secret lives
in Keycloak (Clients → weekly-sitrep → Credentials) and, once deployed, in
the out-of-band Secret `weekly-sitrep-oidc` (ns `weekly-sitrep`). Added to
the SSO client table in `gitops/workloads/keycloak/README.md`.

## 2026-10-02

### Immich: v3.2.1 → v3.2.4
Patch releases only (v3.2.2 reassign-faces fix; v3.2.3 was a sacrificed
release; v3.2.4 base-image update that fixes the reported memory leak, plus
a mobile sync-status fix). v3.3.0 is still RC, so not taken. Release notes
checked first: no breaking changes, no postgres/vectorchord image bump
required. Bumped `immich-server` + `immich-machine-learning` (`-cuda`)
together, per the pin-both-together rule. Manual DB backup taken
immediately before (`immich-db-backup-pre-v324` job from the CronJob).
Found along the way: the 03:00 UTC nightly backup had failed
(BackoffLimitExceeded) because `immich-postgres` was not up overnight — pod
created 2026-10-01 21:02 UTC, container only started 2026-10-02 11:03 UTC.
Each failed attempt left a 20-byte empty `.sql.gz` on the NAS, and those
stubs count toward the keep-7 retention, so the next successful run (the
pre-bump one) pruned the older good dumps — only today's dump remains.

### Immich DB backup: failed runs no longer leave stub dumps
Fix for the retention problem above. `immich-db-backup` now dumps to
`<name>.sql.gz.partial` and renames to `.sql.gz` only after `pg_dumpall`
succeeds; an EXIT trap removes the partial on failure, and each run clears
partials left by killed runs. Failed attempts therefore never match the
retention glob, so keep-7 only ever counts real dumps. The six 20-byte
stubs from the failed 03:00 run were deleted from the NAS by hand.

## 2026-09-14

### Immich: v3.1.0 → v3.2.1
Minor + patch release (v3.2.0 released 2026-09-10, v3.2.1 today). Release
notes checked first: no breaking changes, no postgres/vectorchord image
bump required. Bumped `immich-server` + `immich-machine-learning` (`-cuda`)
together, per the pin-both-together rule. Manual DB backup taken
immediately before (`immich-db-backup-pre-v321` job from the CronJob).
Note for next time: deleting the pod does not pull a new version — the tag
is pinned in `immich.yaml`, so `IfNotPresent` vs `Always` is irrelevant;
the manifest tag has to change and ArgoCD rolls it out.

## 2026-09-05

### mac-m1-worker rebuilt after Mac mini factory reset; new worker-prep script + runbook
The Mac mini was factory-reset, destroying the nested Ubuntu VM that had
been `mac-m1-worker` (NotReady since 2026-09-01). Rebuilt as Ubuntu 26.04.1
arm64 at `.168` (2 vCPU / 3.3 GiB — smaller than the old 6 vCPU / ~5.3 GiB;
bump later if the arm workloads get cramped), prepped with the new
`cluster/k8s-worker-prep.sh` (extracted from the desktop-node recipe:
swap/zram off, rbd/br_netfilter/overlay, containerd SystemdCgroup, kube*
pinned 1.35.6), and rejoined via the VIP. Reusing the exact hostname let
kubeadm re-adopt the old Node object — m1worker label and
`arch=arm64:NoSchedule` taint survived; just needed `kubectl uncordon`.
Runbook now in README under the M1 Mac Mini host entry. boinc-arm-0 and the
node's rook-ceph CSI pods rescheduled cleanly; Ceph HEALTH_OK.

### Old Desktop outage took out a third of the cluster for ~24h
The B450M host (`.9`) went down ~2026-09-04 12:00 UTC (same window the pve
R720 was rebooted), taking `ubuntu-26-desktop-node` + `k8s-cp-old-ryzen-node`
with it — control plane ran 2/3, and everything scheduled on desktop-node
(immich-server, sonarr, sabnzbd, navidrome, metube, wavelog, hamclock,
strava-globe, boinc-0) was down until the host was powered back on
2026-09-05. Recovery was fully automatic but slow-tailed: rescheduled pods
sat in Init/`Multi-Attach`/"rbd image still being used" for a few minutes
until the returned node's csi-rbdplugin registered and the kubelet cleaned
the orphaned RBD mappings, releasing the watchers. Immich came back first
(its Deployment was recreated via Argo sync, landing on ubuntu24-gpu-box).
Leftover cosmetic damage from the R720 reboot itself: Failed pod husks
(`UnexpectedAdmissionError`/`ContainerStatusUnknown`) for the GPU apps —
real replicas were fine throughout; husks deleted by hand.

## 2026-08-20

### Keycloak: 5-minute ArgoCD logouts — realm access-token lifespan 5 min → 12 h
ArgoCD kicked Fran out after ~5 min away despite the 2026-07-16 session
raise (idle 14 d / max 30 d). Those settings govern the Keycloak *session*;
the *access/ID token* still had the 5-min realm default, and ArgoCD's UI —
unlike Grafana/Gitea/Immich — never uses refresh tokens, so its login dies
with the token. Fixed realm-wide per Fran's ask (all homelab-realm apps, not
just argocd): `accessTokenLifespan: 43200` via the admin REST API — command
recorded in `gitops/workloads/keycloak/README.md`, which also now documents
the ArgoCD-never-refreshes gotcha. Like all realm settings this lives only
in the Keycloak DB: re-apply after any realm rebuild.
Fran created the Einstein@Home account (user `francis`) and applied
`boinc-secrets` with just `EINSTEIN_ACCOUNT_KEY` — starting Einstein-only;
MilkyWay/Asteroids are add-a-key-away. All 3 pods attached and crunching
gravitational-wave work units at the intended ~50% core cap (4-5 tasks/pod;
verified ~3.9 cores on 8-core worker-2, ~4.9 on 12-core worker-1). Two bugs
surfaced on the first real rollout (fixed in 44b46af): the attach sidecar's
shell ran as container PID 1 and ignored SIGTERM, so every pod delete ate
the full 120 s grace period ("stuck Terminating") — now traps TERM with
backgrounded sleeps; and Einstein stores its master URL as
`einstein.phys.uwm.edu` (redirect from `einsteinathome.org`), so the
already-attached check never matched and would have retried the attach
every 10 min forever — now matches stored URLs on stable hostname fragments.

### New app: BOINC idle-compute donation (astronomy projects)
Deployed `boinc` — one BOINC client per big amd64 node (worker-1, worker-2,
desktop-node; StatefulSet with per-pod 5Gi rook-ceph-block state) donating
idle CPU to Einstein@Home, MilkyWay@home, and Asteroids@home. Built to be a
pure scavenger: new cluster-wide `idle-compute` PriorityClass (negative
priority, never preempts), 100m CPU request with no limit so contention
throttles it toward zero, plus BOINC-level caps (50% of cores, 20% RAM) for
thermals — desktop-node's Ryzen Proxmox host hits 84°C under sustained load.
An attach sidecar reconciles project attachments from the out-of-band
`boinc-secrets` Secret every 10 min, so pods idle harmlessly until account
keys are provided (see `gitops/workloads/boinc/README.md`). Kept off the GPU
box, control-planes, and the M1 on purpose; GPU crunching and arm64 noted as
possible follow-ups.

## 2026-07-27

### Plex CrashLoopBackOff on `ubuntu24-gpu-box`: NVIDIA driver/library version mismatch
Plex sat in `CrashLoopBackOff` for ~20h with no useful container logs — the
failure was one level down, in containerd itself: `failed to initialize
NVML: Driver/library version mismatch` while generating the CDI device
spec (exit 128, `StartError`). Root cause: `unattended-upgrades` silently
bumped the `nvidia-*-580-server` packages 580.159.03 → 580.173.02 on
2026-07-25 06:44 via the daily `apt-daily-upgrade.timer`, but the
already-loaded kernel module stayed at the old version until a reboot —
so userspace (NVML/`nvidia-smi`) and kernel-space disagreed, and any
container requesting GPU access failed outright. Same pattern had
happened twice before undetected (535-series bumps on 2026-05-21 and
2026-01-29) — it just hadn't collided with something that needed the GPU
badly enough to surface loudly until now.

Fixed by rebooting the node (module refcount was 182, held by
`nvidia_uvm`/`nvidia_modeset`, so a live `rmmod`/`modprobe` reload wasn't
possible). To prevent recurrence: `apt-mark hold` on all `nvidia-*-580-server`
/ `libnvidia-*-580-server` packages, plus an explicit
`Unattended-Upgrade::Package-Blacklist` entry for the same in
`/etc/apt/apt.conf.d/50unattended-upgrades` (backed up as
`50unattended-upgrades.bak.20260727` first) — driver upgrades on this node
now require a deliberate unhold + reboot, not a silent 3am apt run.

Secondary casualty, self-resolved: the `media-reencode-arm` worker
(`mac-m1-worker`) kept running fine throughout, but its 6-hourly
Plex-reachability check (`curl plex.plex.svc.cluster.local:32400`) failed
each cycle during the outage and fell back to "no claimable candidates."
No fix needed — confirmed Plex reachable from the worker pod post-fix, so
its next cycle resolves normally on its own.

## 2026-07-21

### media-reencode: restored app, added toggle.sh, scaled to M1-only
`gitops/apps/media-reencode.yaml` had been deleted from git 2026-07-18 to
temporarily disable the worker — restored it. Added `toggle.sh` (pause/
resume via the existing `STATE/pause` flag over `kubectl exec`) so pausing
no longer means deleting the whole Application and waiting on a resync.
Later in the day, scaled the amd64 (desktop-node) Deployment to
`replicas: 0` for power reasons — M1-only for now, reversible.

### New: Overseerr (`gitops/workloads/overseerr`), migrated to Seerr same day
Deployed on the standard single-container pattern. Same day, Overseerr
displayed an in-app notice that it and Jellyseerr had merged into a new
project, **Seerr** — migrated immediately: new image
(`ghcr.io/seerr-team/seerr`), config path `/config` → `/app/config`,
dropped linuxserver.io `PUID`/`PGID` for a pod `securityContext` (the
official image runs as a fixed non-root `node` user). No manual data
migration — Seerr's own migrator ran against the existing config on first
boot. See `gitops/workloads/overseerr/README.md`.

### Immich: v3.0.1 → v3.0.3
Two patch releases, no breaking changes or DB/extension bumps (checked
release notes first). Bumped `immich-server` + `immich-machine-learning`
together, per the existing pin-both-together rule. Manual DB backup taken
immediately before.

### Frigate: disabled `reolink_2` (basement workout-detection cam)
Camera-level `enabled: false` — stops detect/record/snapshots while
keeping the zone/alert config in place for re-enabling later.

### Plex buffering incident: root-caused to CPU throttling, not GPU
A real buffering report ("last night, ~8:30-9:30pm ET") was traced via
Prometheus (`container_cpu_cfs_throttled_seconds_total`) to CFS throttling
— up to 83% of the time in some 5-minute windows — while the Tesla P4
itself sat at ~20% NVENC/NVDEC utilization the whole time. Kubernetes
enforces CPU *limits* over ~100ms windows, so a bursty transcoder can get
throttled on brief spikes even when the 5-minute average usage looks
fine — the actual lesson here, not specific to Plex. CPU limit raised
6 → 10 (later 10 → 14, see below). Built a **Plex Transcoding** Grafana
dashboard (CPU used/throttled %, later GPU util) specifically so this
shows up on a graph next time instead of getting reconstructed from logs
after the fact.

### GPU passthrough: AMD RX 570 added to `ubuntu-26-desktop-node`, Plex moved there, then moved back
Physically reseated an RX 570 into the Ryzen host (`fran@192.168.40.9`) —
vfio-pci binding and IOMMU group were already configured from a prior
attempt, just needed the card back in, `hostpci0` added to VM 100, and a
stop/start cycle. `generic-device-plugin` (already deployed, already
configured for this exact card) picked it up automatically as
`devic.es/dri`. Moved Plex there for a dedicated non-shared GPU.

Turned out the RX 570 (Polaris/VCE 3.4) has no `VAProfileHEVCMain10`
(10-bit HEVC) *encode* entrypoint — decode-only — and the media-reencode
worker's whole library is 10-bit HEVC, so every HEVC-target transcode
(Apple TV, etc.) was silently falling back to full CPU software encode.
Confirmed independently of Plex with the new `gpu-transcode-bench.sh`
tool (see below), which also found the RX 570 is genuinely *faster* than
the P4 for H264-target encodes when it can use hardware at all — not a
strict downgrade, just wrong for this specific library. Moved Plex back
to the Tesla P4 the same day; CPU limit raised 10 → 14 to match
`ubuntu24-gpu-box` growing 12 → 20 vCPU (see below). RX 570 stays
installed/passed-through but idle.

### New: `gpu-transcode-bench.sh` (`gitops/scripts`)
A/B benchmarking tool — runs the same real source clip through hardware
transcode on whichever GPU is local to the host (NVENC or VAAPI), for
both an HEVC-target and H264-target output, reporting wall-clock time,
ffmpeg's own speed, and peak GPU utilization. Built to settle the P4-vs-
RX570 question with real numbers; reusable for the next card swap.

### New: `nvidia-gpu-exporter` — Tesla P4 metrics in Prometheus/Grafana
`nvidia_smi`-based exporter feeding GPU compute/encoder/decoder
utilization, VRAM, temp, and power into the Plex Transcoding dashboard.
Raised the device-plugin's time-slicing 4 → 5 replicas so the exporter's
own `nvidia.com/gpu` request didn't compete with frigate/immich-ml/
ollama/plex, which already claimed all 4 existing slices.

### AMD RX 570 removed (same day it went in) — power, not worth it
Considered giving the idle RX 570 to Jellyfin (currently has zero GPU
acceleration) since it's a separate card from the P4 with no contention.
Decided against it — not worth keeping a second GPU powered on for that.
Removed `hostpci0` from VM 100, stop/start cycle to cleanly release the
device back to the host, confirmed `/dev/dri/renderD128` gone from the
guest before the physical unplug. Deleted `generic-device-plugin`
(`gitops/apps` + `gitops/workloads`) from git — it only ever existed for
this card, and ArgoCD's `prune: true` took the DaemonSet down with it.

### Cluster: `ubuntu24-gpu-box` CPU 12 → 20 vCPU
Proxmox-side change (not git-tracked) to give frigate/immich-ml/ollama
more headroom now that Plex's own CPU needs are well understood. Caused
a brief `UnexpectedAdmissionError` storm on reboot (kubelet came back
before the nvidia device-plugin re-registered `nvidia.com/gpu`) —
self-inflicted by the restart, not the CPU change; cleared by deleting
the stuck pods so their Deployments recreated them.

## 2026-07-12

### New: Lidarr (`gitops/workloads/lidarr`)
Deployed Lidarr (`lidarr.franpolignano.com`) on the radarr/sonarr pattern
(RBD config + nightly tar backup at 01:15, SABnzbd `Completed_dls` as
`/downloads`). Manages the pre-existing album library at
`FranMedia/Music/Full Albums` (NFS path contains a literal space — verified
kubelet mounts it fine). The same library is also mounted read-only into
Navidrome at `/music-full-albums`; register it there as a second library in
the admin UI (supported since Navidrome 0.55).

## 2026-07-11

### New: music stack (`gitops/workloads/music`)
Deployed Navidrome (`navidrome.franpolignano.com`) with a nightly library
sync CronJob. Standard storage/backup patterns.

## 2026-07-10

### ArgoCD Keycloak client: mobile-app redirect URI + switched to public
Logging into ArgoCD from the phone app failed twice: Keycloak rejected the
app's `argocd://auth/callback` deep-link redirect (not on the client's
allowlist), then the code-for-token exchange failed because the client was
confidential and the app can't hold a secret. Fixed out-of-band in Keycloak
(admin API): added the redirect URI and made the `argocd` client **public**
per RFC 8252 (native apps can't keep secrets). Web UI unaffected — it still
posts the secret and Keycloak ignores it. Trade-off: the `fran` password is
now the only gate on the OIDC flow. Runbook updated in
`workloads/keycloak/README.md`.

### Backup CronJobs were silently down — etcd 3.5 days, Gitea 36 h
Routine pod sweep found three casualties of one NFS event on the Unraid NAS
around the 2026-07-07 HA work, none of which alarmed:
- **etcd snapshots**: the 07-07 job's pod hung forever in `PodInitializing`
  on `k8s-cp-truenas-node` (dead NFS mount), and `concurrencyPolicy: Forbid`
  let that one stuck pod block every run since. Deleted the job, manual run
  succeeded (64 M to NAS), verified the truenas node mounts the share again.
- **Gitea backup**: the 07-07 hostPath→RBD migration made `gitea-data` RWO,
  so backup pods on any other node die with Multi-Attach — broken since
  07-08. Fixed with required podAffinity on `app=gitea` (same pattern
  heimdall already had); test job co-located and completed.
- **Heimdall**: pod looked Ready but held a stale handle on its
  `restore-config` init volume (kubelet retried ~2 min for 3.5 days) — it
  would **not** have survived a restart. Recreated the pod → fresh mount.

Lesson: `Forbid` + a wedged NFS mount = silent backup outage, and
`nfs-mount-healer` only watches the media namespaces. After any NAS event,
sweep non-Running pods and `lastSuccessfulTime` on the backup CronJobs.
Remedy is always **pod deletion** (fresh mount); container restarts don't
remount. Would-be follow-up: alert on backup CronJob staleness.

## 2026-07-07

### Keycloak SSO: realm + five apps, and a pile of fixes it flushed out
Stood up real SSO on the existing Keycloak (`keycloak.franpolignano.com`):
new realm **`homelab`**, user `fran`, OIDC clients for **ArgoCD, Grafana,
Gitea, Immich, Open WebUI** (each app logs in via Keycloak; fran maps to
admin in ArgoCD/Grafana). Client secrets in out-of-band Secrets per app;
runbook in `workloads/keycloak/README.md`. Flushed out along the way:
- **Keycloak admin password was `changeme`, committed in git** — rotated to a
  strong password, Secret moved out-of-band (`keycloak-admin-creds`), image
  pinned `latest`→26.6.3.
- **Gitea had never been installed** (sat at the setup wizard since deploy)
  because its data was a **hostPath** — every reschedule to another node
  reset it. Now: Ceph PVC + `Recreate` + nightly NFS backup CronJob + image
  pinned `latest`→1.26.4; install completed (`INSTALL_LOCK`, domain/ROOT_URL,
  admin user `fran`) and Keycloak added as auth source.
- **Open WebUI got a hostname** (`openwebui.franpolignano.com` HTTPRoute) —
  OIDC needs a stable redirect URL; wildcard DNS made it free.
- **In-cluster DNS couldn't resolve LAN names**: CoreDNS forwarded straight
  to 1.1.1.1/8.8.8.8, so pods couldn't reach `keycloak.franpolignano.com`
  (would have broken every OIDC login). Added a `franpolignano.com:53`
  forward zone → the Pi-holes (.167/.49) in the CoreDNS Corefile — general
  DNS still goes public, so cluster egress doesn't depend on the Pi-holes.
  ⚠️ kubeadm upgrades can rewrite the Corefile; re-check after upgrades.
No native OIDC (skipped): media stack, *arrs, prometheus, heimdall, frigate,
ELK (paid), ceph dashboard (SAML). Grafana still has `admin/admin` in git as
break-glass — change it in the UI.

### Ceph OSDs: one per physical drive — any single drive can now die
Restructured from 3 OSDs all on the `pve` NVMe to 3 OSDs on 3 drives:
moved master-1's OSD disk to the 870 EVO (live `qm disk move`, Ceph never
noticed), added a 135 G zvol (`VM_Pool/for-ceph`) to `k8s-cp-truenas-node` —
Rook auto-consumed it (`useAllDevices: true`; the disk only appears in the VM
after a TrueNAS VM restart) — then drained (`ceph osd out`) and purged the
now-redundant worker-2 OSD and deleted its virtual disk (else Rook re-eats
it). Also fixed stale CRUSH weights (the 150 G disks were weighted as 100 G,
so the slowest/1GbE OSD was getting the *largest* data share). With
one-OSD-per-node and `failureDomain: host`, replicas now always span two
drives — no CRUSH zone config needed. Benchmarked all OSDs on the idle
cluster (`ceph tell osd.N bench`, medians of repeat runs): 4M writes
175 / 165 / 65 MiB/s and 4K sync 7.6 k / 4.2 k / 5.9 k IOPS for
osd.4 (870 EVO) / osd.3 (980 PRO) / osd.0 (TrueNAS); the TrueNAS DRAM-less
SSD had looked awful **mid-backfill** (641 IOPS) — never benchmark during
recovery. Cluster-level `rados bench`: 67 MB/s write (gated by size=2 over
1 GbE), 90 MB/s seq read. NVMe allocation dropped ~300 G. ~185 GiB usable,
HEALTH_OK. Caveat unchanged: whole-R720 loss can still strand PGs whose
replica pair was 980+870.

### Control plane is now HA: 3 masters on 3 physical machines
Converted the kubeadm cluster from a single control plane to three, one per
physical host: `k8s-cluster-prod-master` (R720), `k8s-cp-old-ryzen-node`
(192.168.40.108, Ryzen Proxmox), `k8s-cp-truenas-node` (192.168.40.249,
TrueNAS VM on the reclaimed SSD). The API lives on a **kube-vip VIP,
`192.168.40.171`** (ARP mode, static pods on all three masters, leader
election; gotcha: the static-pod manifest needs `hostAliases` mapping
`kubernetes` → 127.0.0.1 or it can't reach the API). `controlPlaneEndpoint`
set via `kubeadm init phase upload-config`, apiserver cert regenerated with
the VIP SAN (hot-reloaded by the apiserver, zero downtime), `cluster-info` +
every `kubelet.conf` + Cilium's `KUBERNETES_SERVICE_HOST` (DaemonSet +
operator env) re-pointed at the VIP. etcd: 3 voting members, one per machine.

Also spread the **Rook Ceph MONs** across the same three machines (they were
all on R720 VMs): nodes labeled `ceph-mon=true`, CephCluster mon placement
pinned to that label, `allowMultiplePerNode: false`, then failed over mon-a→d
(ubuntu-26-desktop-node) and mon-b→e (k8s-cp-truenas-node) one at a time.

**Failover tested for real**: powered off the original master VM — VIP moved,
API stayed up, etcd served 2/3, Ceph went degraded-but-serving (OSDs are
still all on R720 — next project), steps/networth apps answered fine. Powered
back on, everything rejoined, HEALTH_OK. ubuntu24-gpu-box's kubelet was
re-pointed later the same day, and mac-m1-worker on 2026-07-08 when it came
back online — **every node now talks to the VIP**; conversion fully complete.
`vcluster.sh` updated to use the VIP.

## 2026-07-06

### etcd-backup: nightly etcd snapshots to the NAS
New `etcd-backup` app: CronJob at 2:15 AM snapshots etcd (via `etcdctl` on a
control-plane node, hostNetwork + kubeadm healthcheck-client cert) to the
Unraid NFS share `k8s-pvs/etcd-snapshots`, keeping 14 days. First step of the
control-plane HA plan — staged two new master VMs the same day:
`k8s-cp-old-ryzen-node` (192.168.40.108, Ryzen Proxmox) and
`k8s-cp-truenas-node` (192.168.40.249, TrueNAS `VM_Pool` SSD, freed by
destroying the legacy "Plex Pool"), both Rocky 9.8, 2 vCPU / 8 GiB / 50 GiB,
static IPs. Also that day: Pi-hole wildcard DNS
(`address=/*.franpolignano.com/192.168.40.202` + www exception in
`misc.dnsmasq_lines`) on both Pi-holes (.49, .167) — no more per-app DNS
entries.

### steps-dashboard: Garmin daily-steps dashboard
New app at `steps.franpolignano.com` showing daily step counts from the Garmin
watch. Flask/gunicorn (`franchyze923/steps-dashboard`, source in
`~/repos/steps-dashboard`), background thread pulls Garmin Connect hourly via
the unofficial `garminconnect` library (official API needs business approval),
SQLite + OAuth token store on a 1 Gi `rook-ceph-block` PVC, first sync
backfills a year. Stat cards (today vs. goal, 7/30-day averages, best day,
goal streak) + SVG bar chart with goal line; `/metrics` for Prometheus.
Credentials in an out-of-band `garmin-creds` Secret (template in the workload
README) — only used to mint tokens; MFA accounts seed tokens via
`login_local.py` + `kubectl cp`. Chose server-side Garmin pull over
iPhone-pedometer push (Health Auto Export): the watch counts 24/7 without the
phone, and nothing depends on flaky iOS background automations.

## 2026-06-29

### Hardware inventory: audited all 4 physical hosts, uniform README table
SSH'd into every bare-metal box and refreshed the README **Physical hosts**
table with verified CPU / RAM / OS / storage (physical hardware only, VMs split
into their own table):
- `pve` (`.10`) — Dell R720, 2× Xeon E5-2660 v2 (20c/40t), 192 GB DDR3, Proxmox VE 9.2.3.
- `fran` (`.9`) — Gigabyte B450M, Ryzen 5 3600 (6c/12t), 40 GB DDR4, Proxmox VE 9.1.7.
- `UnraidBackup` (`.116`) — Dell EMC Avamar datastore (Intel S2600GZ board), Xeon E5-2603 (4c/4t), 64 GB DDR3, Unraid 7.3.1.
- `truenas` (`.240`) — **second Dell R720**, 2× Xeon E5-2640 (12c/24t), ~110 GiB DDR3,
  TrueNAS SCALE 25.10.3.1, 5× 5 TB Seagate + 2× SSD (ZFS). (Inventoried as the
  unprivileged `fran` user via `/sys` DMI — no root, so DIMM layout not enumerated.)

### Consolidated into a single repo (`frans-homelab`)
Merged the two repos that ran the homelab into one monorepo, **preserving full
git history** from both:
- `k8s-fun` → [`cluster/`](cluster/) — Terraform + Ansible cluster provisioning.
- `app-of-apps` → [`gitops/`](gitops/) — Argo CD app-of-apps.

Rewired GitOps for the new layout: all 29 in-repo Argo CD `Application`s now
point at `frans-homelab.git` with `gitops/`-prefixed paths (root app watches
`gitops/apps`); the external `nfs-provisioner` chart was left untouched. The
cluster bootstrap (`config.yml.example`, `ansible/argocd.yml`) now defaults to
this repo + `gitops/apps`. **Cut Argo CD over live** — all 30 Applications
re-reconciled to the new repo `Synced`/`Healthy` with no manifest changes. The
old `k8s-fun` and `app-of-apps` repos are now **archived** (read-only). Added a
top-level `README.md` (hardware, network, deploy + GitOps guides) and promoted
this changelog to the repo root.

### New node: second Proxmox host + Ryzen worker (`ubuntu-26-desktop-node`)
Added a **second, standalone Proxmox VE 9.1 host** (Gigabyte B450M / **AMD Ryzen 5
3600**, 6c/12t Zen2, 39 GiB) at `192.168.40.9` — the first time the cluster spans
more than the single R720. Stood up **VM 100 `ubuntu-26-desktop-node`** on it
(8 vCPU / 16 GiB / 100 GiB, Ubuntu 26.04 cloud image, IP `192.168.40.75`) which
doubles as an **XFCE desktop** and a **kubeadm worker** (v1.35.6, containerd
2.2.2, Cilium). It has the **fastest per-core CPU** in the cluster (Zen2 vs. the
2013 Xeons), so it's now the preferred home for CPU-bound workloads.

- **Unattended provision:** Ubuntu installed from the **cloud image via Proxmox
  cloud-init** (SSH keys + DHCP, no installer TUI), then worker prep mirrors the
  existing 26.04 node (`mac-m1-worker`): swap/zram off, `rbd`/`br_netfilter`/
  `overlay` modules, `nfs-common`, native containerd with `SystemdCgroup=true`,
  `kube*` pinned to **1.35.6** from `pkgs.k8s.io` v1.35.
- ⚠️ **BIOS gotcha:** the board ships with **SVM (AMD-V) disabled** even though the
  `svm` CPU flag shows (`SVM disabled by BIOS in MSR_VM_CR`) — had to enable
  *SVM Mode* in BIOS or `kvm_amd` won't load and no VM starts.
- **DVD passthrough:** the host's SATA optical drive is passed into the VM
  (`scsi2`, read-only) for ripping/reading discs (first use: copied a 129-photo
  data CD to `FranData/CD-Archives/`).
- **AMD Radeon RX 570 4 GB** discrete GPU is present but **host-owned** (`amdgpu`
  bound, not passed through). Candidate for VA-API transcoding (Plex/Jellyfin/
  Frigate) later; not an ML target (ROCm dropped Polaris).
- **Not in Git** (like the rest of the cluster's kubeadm membership / Proxmox /
  Rook config) — documented in the README **Cluster** section instead.

### Immich: prefer the new Ryzen node (test placement)
Repointed `immich-server`'s soft node-affinity from `mac-m1-worker` to
`ubuntu-26-desktop-node` (fastest cores, on its own host) to test import
performance — still **preferred** (not hard-pinned), and **ML stays GPU-pinned**
on the Tesla P4. The RWO Ceph volume re-attached cleanly on the new node (Ceph
CSI plugin already runs there); `Recreate` strategy avoided a Multi-Attach.

## 2026-06-27

### Immich availability: stop the M1 node from taking it down overnight
Two mornings in a row Immich was broken — immich-server stuck (one pod
Terminating, one Pending). Root cause: the **M1 node is a UTM VM on the Mac**, and
**macOS was sleeping overnight**, which suspended the VM → node `NotReady` →
immich-server (hard-pinned to it, with an RWO Ceph volume) couldn't terminate or
reschedule. Confirmed via `pmset -g log` (hourly `darkwake` events = the Mac was
sleeping despite the Energy-settings checkbox).

- **Mac fix (out-of-band):** `sudo pmset -a disablesleep 1` + `sleep 0` +
  `powernap 0` — the real always-on switch (the GUI toggle wasn't holding). Plus
  auto-start the UTM VM so it self-recovers.
- **Cluster fix (in Git):** immich-server changed from a **hard
  `nodeSelector: mac-m1-worker`** (M1-only → hung when the M1 was down) to a
  **soft node-affinity preference** (weight 100 for the M1) + faster
  `unreachable`/`not-ready` eviction tolerations (60s vs 300s). It now **prefers**
  the M1 but **fails over to an amd64 node** if the M1 is `NotReady` instead of
  hanging. (Caveat: the RWO Ceph volume must force-detach from the dead node
  first — ~6 min, k8s-enforced — so failover is automatic but not instant, and it
  doesn't auto-move back to the M1 on recovery.)

### Immich database backups → NFS (disaster-safe)
Immich's built-in nightly DB dump goes to `/data/backups` — but that's on the
**same Ceph volume as the live data**, so a cluster/Ceph loss takes both (a copy,
not a backup). Added `workloads/immich/db-backup.yaml`:

- **`immich-db-backup` CronJob** (daily 3am) runs Immich's documented
  `pg_dumpall` (using the matching VectorChord postgres image) **straight to NFS**
  (`FranData/FranArchives/k8s-pvs/immich`), keeps the last 7, `pipefail` so it
  truly fails on error. Connects to the postgres service (no RWO mount conflict
  with the live pod). Tested: a manual run produced a ~716 MB dump on the NAS.
- **Restore procedure documented inline** (incl. the pgvecto-rs `search_path`
  `sed` fix). Now the DB (faces, embeddings, metadata) survives a cluster rebuild.
- Still uncovered (separate 3-2-1 concern): the **photo originals** live only on
  the NAS — a NAS failure loses them; no off-NAS copy yet.

## 2026-06-26

### Overhauled the config-backup jobs (all apps)
The nightly backup CronJobs (plex, jellyfin, radarr, sonarr, sabnzbd, metube,
heimdall, keycloak, grafana, tautulli, elasticsearch) were reworked:

- **tar+gzip to a single `backup.tar.gz`** instead of `cp -r` of thousands of
  small files — far faster over NFS (Plex went from a ~56-min per-file copy to
  one stream) and compressed. Restore untars it, with a **legacy fallback** to
  the old loose-file copy so a disaster-restore still works during the switch.
- **Logs the destination** each run, e.g. `--> backed up to:
  192.168.40.116:/mnt/user/FranData/FranArchives/k8s-pvs/<app>/backup.tar.gz`.
- **Real failure detection** — backup containers switched to `debian` (GNU tar)
  so the job actually **fails** on tar exit ≥2 (NFS down, disk full) while
  tolerating exit 1 (live DB changing mid-read). The old `cp ... | tail -5`
  masked failures behind a fake "Completed". Restore initContainers stay busybox.
- **elasticsearch backup suspended** (`suspend: true`) — not needed.

### Immich operational hardening
- **OCR disabled** — the P4's 8 GB VRAM can't hold face + CLIP + OCR; OCR jobs
  failed in a retry loop (ONNX `BFCArena` OOM) and the allocator held VRAM even
  after, starving face detection. A ML-pod restart clears a stuck arena.
- **immich-server memory limit 3→4 Gi** — OOMKilled on the 6 GB M1 VM under a
  heavy import + software transcode + OCR load.
- **Added immich to `nfs-mount-healer`** — its NFS mounts (library,
  encoded-video, external libraries) now auto-recover from stale Unraid handles
  like the other media apps (confirmed working — it caught a stale handle and
  restarted immich within minutes instead of letting it get stuck).

### Tackled the recurring Unraid NFS stale-handle issue at the source
Root-caused the long-running `Stale file handle` problem (see the
unraid-nfs-stale-handles memory): `/mnt/user` is **shfs (FUSE)**, which gives out
unstable NFS file handles, and the **mover** shuffling files cache→array is the
main trigger. Confirmed `immich-encoded-video` was split across cache *and*
disk2 — proof the mover was actively churning Immich's transcodes.

- **Fix applied:** set the `FranData` share to **array-only** (`shareUseCache="no"`)
  so new writes skip the cache and the mover stops moving files → kills the
  dominant stale trigger. Existing ~24 GB on cache stays put (stable) until the
  next mover sweep relocates it once.
- Mitigation, not a cure — shfs can still rarely recycle an inode; the healer
  remains the safety net. True zero-stale fix is SMB (no file-handle concept).
- Documented the full NAS drive/share layout in the README.

## 2026-06-25

### Added an M1 Mac Mini as an arm64 cluster node
Joined an M1 Mac (Ubuntu 26.04 **arm64** VM, via UTM, bridged networking) as a
worker — the cluster is now **mixed-architecture** (4× amd64 on the R720/gpu-box
+ 1× arm64). The node is **manually managed** (kubeadm join, not in Git); the
README out-of-band section documents the prep.

- Tainted `arch=arm64:NoSchedule` to reserve it for deliberate placement.
- **Out-of-band gotchas** (all in README): rook CSI plugins need an arm64
  toleration (`CSI_PLUGIN_TOLERATIONS`) or no Ceph volumes mount there; the node
  needs the `rbd` kernel module (`/etc/modules-load.d/rbd.conf`) and `nfs-common`;
  and swap must be disabled **persistently** — on 26.04 that means masking zram,
  not just editing fstab, or the kubelet won't start after a reboot.
- Validated it's reboot-proof: node, swap, Ceph RBD, NFS, and pods all
  auto-recover (~3–4 min, gated by CSI driver re-registration).

### Moved immich-server onto the M1 (arm64)
Pinned `immich-server` to the M1 (`nodeSelector: mac-m1-worker` + arm64
toleration), sized for the VM (CPU limit 5, 3Gi). It runs the **native arm64**
Immich image with full Ceph RBD + NFS access. `immich-machine-learning` stays on
the P4 GPU node (CUDA), Postgres/redis on amd64.

- Benchmarked (libvips thumbnails): the M1 at 6 cores ≈ **38 thumbs/s** vs the
  R720 worker at 12 cores ≈ **29** — ~6× faster per core, and wins aggregate
  despite half the cores. (Bumped the M1 VM 4→6 cores; past 6 hits its weaker
  efficiency cores, diminishing returns.)

### Immich: FamilyHomeMedia library, OCR off, resource tuning
- Added a read-only NFS external library for `/mnt/user/FranData/FamilyHomeMedia`
  (mounted at `/mnt/external/FamilyHomeMedia`; `Family Photos` = ~50,940 assets).
- **Disabled the OCR ML job** — the P4's 8 GB VRAM can't hold face + CLIP + OCR
  at once (ONNX/CUBLAS OOM, face detection failing); face + smart search run
  clean without it. (Re-enable later as a separate pass if wanted.)
- Tuned `immich-machine-learning` (CPU 2→6) and `immich-server` CPU during the
  import; worker-1 VM bumped 8→12 cores on the R720 before the move to the M1.

### Misc (out-of-band)
- Labeled the M1 node's role: `node-role.kubernetes.io/m1worker` (cosmetic, not
  in Git — re-apply on rebuild).
- **Ceph dashboard password gotcha:** rook reverts password changes made in the
  dashboard UI — it enforces whatever is in the `rook-ceph-dashboard-password`
  secret. To change it durably: update the secret **and** apply it live
  (`ceph dashboard ac-user-set-password admin -i <file>`), don't use the UI.

## 2026-06-24

### Exposed the Rook-Ceph dashboard
`apps/ceph-dashboard.yaml` + `workloads/ceph-dashboard/` — an `HTTPRoute` putting
the mgr dashboard at `ceph.franpolignano.com` (cluster health, OSDs, pools, PGs,
capacity, RBD images, throughput graphs). Dashboard SSL disabled out-of-band so
the gateway terminates TLS and proxies HTTP to `rook-ceph-mgr-dashboard:7000`.

### Rearchitected Ceph storage (6→3 OSDs, size 3→2, 100→150 GB)
After a disk-full outage (see below), reworked Ceph to be simpler, predictable,
and not overcommitted. Rook-ceph is **manually managed** (not in Git) — see the
README out-of-band section.

- **6 OSDs → 3** (one per node, all on the NVMe `speedy-nvme-drive`). Drained +
  purged the extra OSD per host one at a time (`ceph osd out` → wait clean →
  scale OSD deploy to 0 → `ceph osd purge` → delete the rook deploy → delete the
  Proxmox disk; `useAllDevices:true` means the disk must be removed or the
  operator recreates the OSD). Also freed `local-lvm` (worker-2's OSD had been
  moved there during the outage).
- **OSD disks 100 → 150 GB** (`qm disk resize` live, then restart the OSD pod —
  rook's `expand-bluefs` init grows BlueStore).
- **Pool replication size 3 → 2**, `min_size 1` → usable Ceph went ~150 → ~210
  GiB. Each node now has exactly **1 OS disk + 1 OSD disk**.
- **⚠️ Device-path reboot gotcha:** removing each node's old OSD disk left a gap
  in the SCSI ordering, so on the next reboot the surviving OSD disk shifted
  `/dev/sdc → /dev/sdb`, but the rook OSD deployments had `/dev/sdc` hardcoded →
  OSDs couldn't find their disk → cluster down. Fix: `kubectl -n rook-ceph set
  env deploy/rook-ceph-osd-<id> ROOK_BLOCK_PATH=/dev/sdb` + restart each pod. Now
  stable (paths match), but adding/removing a node disk could shift them again.

### Moved Immich transcodes off Ceph + fixed the disk-full outage
A Proxmox datastore (`speedy-nvme-drive` LVM-thin pool) filled to ~90% — Immich's
`encoded-video` (transcodes) had grown to 58 GB ×3 replication on Ceph and, with
the pool overcommitted, paused all VMs overnight (clock skew → Ceph broke; see
the proxmox-pause-clock-skew memory).

- **`encoded-video` → NFS** at `/mnt/user/FranData/immich-encoded-video` (static
  RWX PV) so Ceph no longer grows with transcodes.
- Enabled BlueStore discard (`bdev_enable_discard`) + `fstrim` so freed space
  actually returns to the thin pool. `speedy-nvme-drive` 90% → ~59%.

## 2026-06-23

### Deployed Immich (v2.7.5) as a cluster app
Fresh in-cluster Immich (photo/video backup) — `apps/immich.yaml` +
`workloads/immich/`. Four components: `immich-server`, `immich-machine-learning`
(CUDA image on the time-sliced P4), VectorChord Postgres, and valkey.

- **Storage split:** Ceph RBD for Postgres data, ML model cache, and the `/data`
  root (thumbnails, encoded-video, profile, upload staging); a **static NFS PV
  (Retain)** at `/mnt/user/FranData/immich` for the original photos
  (`/data/library`). Ceph only had ~169 GB free, so originals must live on NFS.
- DB password via out-of-band Secret `immich-secrets` (`secret.yaml` gitignored).
- Exposed at `immich.franpolignano.com` and the shared LB `192.168.40.201:2283`.
- Gotcha hit along the way: the `nfs-client` dynamic provisioner pod was stuck
  on a stale NFS mount — force-restarted it, and switched Immich's library to a
  static PV instead (more robust + cleaner path).

### Removed headlamp
Deleted the `headlamp` app (k8s dashboard) — no longer used. Removed
`apps/headlamp.yaml` + `workloads/headlamp/`; Argo pruned the Deployment,
Service, HTTPRoute (`headlamp.franpolignano.com`), and namespace.

### Exposed weight-dashboard on the shared LoadBalancer IP
weight-dashboard Service is now `LoadBalancer` on the shared `platform` IP
(`192.168.40.201:5000`) via the sharing-key — reachable directly as well as
through the gateway hostname and in-cluster.

### Migrated weight-dashboard from Docker to a cluster app
Moved the Withings body-composition dashboard (serves `/api/weights` for the
Prometheus `weight-exporter`) off the Docker container on the GPU box into the
cluster as `weight-dashboard`.

- Pushed the running image to `franchyze923/weight-dashboard:latest` (built from
  `~/repos/weight-dashboard`).
- Ceph RBD PVC holds the OAuth `tokens.json` (refreshed in place). Withings
  rotates refresh tokens, so the Docker copy was stopped first, then its final
  `tokens.json` seeded into the PVC — no re-auth, no two-writer conflict.
- Withings `CLIENT_ID`/`CLIENT_SECRET` via out-of-band Secret `withings-api-creds`
  (`secret.yaml` gitignored). Gateway route `weight-dashboard.franpolignano.com`
  + hourly ping CronJob to keep tokens fresh.
- Repointed `weight-exporter` `WEIGHT_API_URL` from `192.168.40.13:5000` to the
  in-cluster service; metrics confirmed flowing. Docker container stopped/disabled.

### Added nfs-mount-healer (auto-recovery for stale Unraid NFS mounts)
Recurring problem: all NFS exports come from Unraid `/mnt/user` (shfs FUSE),
which hands out unstable NFS file handles — clients periodically get ESTALE
("Stale file handle") until remounted, and it had to be fixed by hand. The
Unraid-side knob (`fuse_remember`) isn't exposed in this Unraid version, so the
fix lives in-cluster.

- New app `nfs-mount-healer`: a CronJob (every 3 min) that execs `ls` against
  each media pod's NFS mount and, on a confirmed `Stale file handle`, deletes
  the pod so the kubelet re-mounts it fresh. (A liveness probe can't do this —
  a container restart doesn't re-mount; only pod recreation does.)
- Only acts on confirmed ESTALE (transient/other errors are logged, not
  restarted) so live Plex/Jellyfin streams aren't interrupted needlessly.
- Watches plex, jellyfin, radarr, sonarr, sabnzbd, metube; scoped RBAC
  (exec + delete) via per-namespace RoleBindings.
- Caught and healed a stale Plex `/media` mount on its first run.

### Migrated Radarr + Sonarr config from Unraid into the cluster
Restored the working Radarr/Sonarr configs off the Unraid box (192.168.40.116)
into the cluster instances via each app's native backup/restore API (upload the
System → Backup zip to `/api/v3/system/backup/restore/upload`, then restart).

- Radarr: 476 movies, root folder `/movies` (matches cluster mount).
- Sonarr: 122 series, root folder `/tv` (matches cluster mount).
- Indexers, download clients, quality profiles, and history all carried over;
  API keys are now the original Unraid keys (restored config.xml).
- Backup zips contain API keys + DBs and are gitignored (`*_backup_*.zip`).
- Exposed both on the shared `platform` LoadBalancer IP: `192.168.40.201:7878`
  (Radarr) / `:8989` (Sonarr), plus the existing gateway hostnames.

### Migrated SABnzbd config from Unraid into the cluster
Loaded the Unraid `sabnzbd.ini` (Newshosting server, categories, API keys) into
the cluster SAB. SAB has no restore API, so the file was swapped on the config
PVC via an in-pod s6 stop → overwrite → start (avoids the SQLite/Argo issues).

- `complete_dir` changed to `/downloads` so it matches what Radarr/Sonarr mount
  (`FranMedia/Completed_dls`); `download_dir=/downloads/incomplete`.
- `host_whitelist` extended with `sabnzbd`, `sabnzbd.sabnzbd.svc.cluster.local`,
  and `sabnzbd.franpolignano.com` (else SAB rejects the new hostnames).
- Repointed Radarr/Sonarr download client to
  `sabnzbd.sabnzbd.svc.cluster.local:8080` (cross-namespace FQDN, not the bare
  name) — connection tests pass and both apps are health-clean.
- Exposed SAB on the shared `platform` LB at `192.168.40.201:8080`; to free that
  port, `python-demo` moved to `192.168.40.201:8088` (still a LoadBalancer).
- `sabconfig.ini` is gitignored (Usenet credentials + API keys).

## 2026-06-22

### Moved Frigate config into a ConfigMap + Secret (GitOps-reproducible)
Frigate's `config.yaml` is now managed in git as a ConfigMap
(`workloads/frigate/configmap.yaml`), mounted over `/config/config.yaml` via
subPath. The camera password is no longer in the config file — it's referenced
as `{FRIGATE_REOLINK_PASSWORD}` and injected from a Secret.

- The Secret (`frigate-secrets`) is applied **out-of-band**, not via ArgoCD:
  edit `workloads/frigate/secret.yaml` (gitignored) and `kubectl apply` it.
  See `workloads/frigate/README.md` for the template — it's documented in
  markdown (not a `.yaml`) on purpose, so ArgoCD doesn't apply it and clobber
  the real Secret.
- Only the SQLite DB and recordings remain on hostPath now; the config itself
  is reproducible from the repo.
- Editing config via the Frigate UI no longer persists (read-only mount) —
  change `configmap.yaml` and re-sync; a pod restart picks it up.

### Migrated Frigate from Docker to an ArgoCD app
Moved Frigate (NVR) off the native Docker container on the GPU box and into the
cluster as a managed ArgoCD application (`apps/frigate.yaml`, `workloads/frigate/frigate.yaml`).

- Runs `frigate:stable-tensorrt`, pinned to the GPU node and requesting a
  time-sliced `nvidia.com/gpu` slice — now the 3rd GPU consumer sharing the
  Tesla P4 alongside ollama and Plex.
- Reuses the existing on-disk data in place via `hostPath`
  (`/home/fran/frigate/{config,storage}`), so the config, SQLite DB, and ~105 GB
  of recordings carried over with zero migration.
- Web UI exposed on the shared gateway at `frigate.franpolignano.com`.
- GPU verified: ONNX (yolox) detection + NVDEC decode running on the P4.
- The native Docker container was stopped and disabled as part of cutover.

> [!IMPORTANT]
> **Config is in git; data is not.** As of the ConfigMap/Secret change above,
> `config.yaml` is reproducible from the repo. What still lives only on the GPU
> box (`ubuntu24-gpu-box`, 192.168.40.13) via `hostPath`:
> - **Database (SQLite):** `/home/fran/frigate/config/frigate.db`
> - **Model cache:** `/home/fran/frigate/config/model_cache/`
> - **Recordings (~105 GB):** `/home/fran/frigate/storage`
>
> Also not in git: the `frigate-secrets` Secret (camera password), applied
> out-of-band from `secret.yaml`. If you rebuild the GPU node, **back up
> `/home/fran/frigate/` and re-apply the Secret first** — otherwise you lose
> history/recordings (the config + manifests redeploy from the repo). The pod is
> pinned to this node (`nodeSelector: gpu=true`) because the data is local to it.

Known follow-up: Frigate's recordings keep the GPU node's disk near the
disk-pressure threshold (k8s evicts/taints under disk pressure, unlike Docker).
Mitigate later by trimming retention, moving recordings to NFS, or growing the VM disk.
