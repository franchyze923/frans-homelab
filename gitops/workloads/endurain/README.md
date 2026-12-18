# endurain

[Endurain](https://github.com/endurain-project/endurain) — self-hosted
Strava-style activity tracker at https://endurain.franpolignano.com. On trial
since 2026-12-18.

It is a viewer, not the source of truth. Activities reach it from the original
files that the `fitness` app's `garmin-sync` job archives on the NAS; the
`fitness` database stays the master copy. Endurain's own Garmin Connect link
(unofficial email/password login) and Strava link are deliberately not used.

- `endurain` — app, image pinned (`ghcr.io/endurain-project/endurain`), data
  on PVC `endurain-data` (Longhorn).
- `endurain-db` — its own Postgres 18 on PVC `endurain-db` (Longhorn). Not
  backed up: everything in it can be re-imported from the archive, except
  edits made in the Endurain UI.

## Secret (applied out-of-band, NOT in git)

```sh
DBP=$(openssl rand -hex 32)
kubectl -n endurain create secret generic endurain-secrets \
  --from-literal=DB_PASSWORD="$DBP" --from-literal=POSTGRES_PASSWORD="$DBP" \
  --from-literal=SECRET_KEY="$(openssl rand -hex 32)" \
  --from-literal=FERNET_KEY="$(openssl rand -base64 32 | tr '+/' '-_')"
```

## First sign-in

A fresh install has no account. The onboarding page asks for a one-time setup
token printed in the log (valid 24 h, a restart prints a new one):

```sh
kubectl -n endurain logs deploy/endurain | grep setup_token
```
