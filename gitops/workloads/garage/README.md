# garage

[Garage](https://garagehq.deuxfleurs.fr) — S3-compatible object storage,
deployed next to `rustfs` to compare the two. Single node, one copy
(`replication_factor = 1`, `--single-node`): durability comes from the
Longhorn volume underneath (2 replicas, one per physical machine).

- **S3 API:** https://s3-garage.franpolignano.com (in-cluster:
  `http://garage.garage.svc:3900`), region `garage`, path-style only.
- **Web UI:** https://garage.franpolignano.com (built in since v2.6.0, served
  from the admin port under `/ui/`). Log in with the admin token.
- **Storage:** `garage-data` PVC (`longhorn`, RWO, 50 Gi) holding both the
  metadata (LMDB, `meta/`) and the object blocks (`data/`).
- **Image:** `dxflrs/garage`, pinned.
- **Config:** `garage.toml` in the `garage-config` ConfigMap. After editing
  it, bump the `garage/config-rev` annotation on the Deployment to restart.

Internal-only, like every other `*.franpolignano.com` app (Pi-hole wildcard).

## No Keycloak login
Garage has no SSO/OIDC support: the web UI and admin API only accept admin
tokens. (RustFS does it natively, see `../rustfs/README.md`.) Putting
Keycloak in front would need an extra auth proxy; deliberately not done.

## Access keys and buckets
There is no root S3 key. Keys and buckets are made in the web UI or with the
CLI in the pod:

```sh
kubectl exec -n garage deploy/garage -- /garage key create <name>
kubectl exec -n garage deploy/garage -- /garage key allow --create-bucket <name>
kubectl exec -n garage deploy/garage -- /garage bucket list
```

Key `fran` exists and may create buckets:

```sh
aws --profile garage s3 ls     # endpoint + region are in the profile
```

## Secret (out-of-band, NOT in git)
`garage-secrets` carries `GARAGE_RPC_SECRET`, `GARAGE_ADMIN_TOKEN` and
`GARAGE_METRICS_TOKEN`. Do **not** add a Secret manifest to this directory.

```sh
kubectl create secret generic garage-secrets -n garage \
  --from-literal=GARAGE_RPC_SECRET=$(openssl rand -hex 32) \
  --from-literal=GARAGE_ADMIN_TOKEN=$(openssl rand -base64 32) \
  --from-literal=GARAGE_METRICS_TOKEN=$(openssl rand -base64 32)
```

Current values, and the `fran` S3 key, are in
`cluster/garage-credentials.txt` (gitignored).

## Not done yet
- No nightly NFS backup of the data.
- `/metrics` needs the metrics token; not scraped by Prometheus.
