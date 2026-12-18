# rustfs

[RustFS](https://rustfs.com) — S3-compatible object storage written in Rust.
Single pod, single disk (no erasure coding): durability comes from the
Longhorn volume underneath (2 replicas, one per physical machine).

- **S3 API:** https://s3.franpolignano.com (in-cluster:
  `http://rustfs.rustfs.svc:9000`)
- **Console:** https://rustfs.franpolignano.com/rustfs/console/ (the bare
  hostname answers 403; the UI only lives under that path)
- **Storage:** `rustfs-data` PVC (`longhorn`, RWO, 50 Gi). To grow it, raise
  the request in `rustfs.yaml`; Longhorn expands online.
- **Image:** `rustfs/rustfs`, pinned (the server owns the on-disk format).
- **Logs:** stdout (`kubectl logs -n rustfs deploy/rustfs`).

Internal-only, like every other `*.franpolignano.com` app (Pi-hole wildcard).

## Client settings
Use **path-style** addressing: bucket subdomains (`<bucket>.s3.…`) are not
covered by the wildcard certificate.

```sh
aws --endpoint-url https://s3.franpolignano.com s3 ls
# or: mc alias set rustfs https://s3.franpolignano.com <access-key> <secret-key>
```

The root keys work for S3 but are also the console admin login; create
per-app access keys in the console for anything that only needs a bucket.

## Keycloak login
The console login page has a **Keycloak** button (OIDC, realm `homelab`,
client `rustfs`). Every user in that realm gets the `consoleAdmin` policy
(`RUSTFS_IDENTITY_OPENID_ROLE_POLICY`) -- fine while the realm is one user
with self-registration off; switch to a group claim before adding people.
The root access key still works on the same page, and S3 clients keep using
access keys.

- Keycloak client `rustfs`: confidential, standard flow, PKCE S256, redirect
  URI `https://rustfs.franpolignano.com/rustfs/admin/v3/oidc/callback/default`.
  Created through the admin API, not in git (like the other SSO clients).
- Client secret: out-of-band Secret `rustfs-oidc`
  (key `RUSTFS_IDENTITY_OPENID_CLIENT_SECRET`), copy in
  `cluster/rustfs-credentials.txt`.
- RustFS calls `keycloak.franpolignano.com` from inside the cluster, so the
  CoreDNS forward for `franpolignano.com` must work (see the keycloak README).

## Secret (out-of-band, NOT in git)
`rustfs-credentials` carries the root `RUSTFS_ACCESS_KEY` /
`RUSTFS_SECRET_KEY`. Do **not** add a Secret manifest to this directory.

```sh
kubectl create secret generic rustfs-credentials -n rustfs \
  --from-literal=RUSTFS_ACCESS_KEY=<name> \
  --from-literal=RUSTFS_SECRET_KEY=<random>
```

Current values are in `cluster/rustfs-credentials.txt` (gitignored). After
changing the Secret: `kubectl rollout restart -n rustfs deploy/rustfs`.

## Not done yet
- No nightly NFS backup of the data (unlike gitea/vaultwarden). Longhorn
  replicas cover a node or disk loss, not an accidental delete.
