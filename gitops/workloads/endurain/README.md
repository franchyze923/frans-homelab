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

## Feed from the fitness archive

The `garmin-sync` CronJob in `../fitness/` uploads each archived `.fit` file to
`POST /api/v1/activities/upload` (up to 40 a run) and records the outcome in
the fitness database: `activities.endurain_status` (`ok`/`failed`),
`endurain_id`, `endurain_error`. Endurain recognises a file it already has, so
a repeat is harmless. To send a file again: set its `endurain_status` to NULL.

After an upload it also titles the activity in Endurain (the file carries no
title): the Strava title where Endurain has merged the same effort from the
Strava export (looked up in `strava_export_activities`) unless that title is
one of Strava's automatic ones ("Morning Run"), otherwise the Garmin Connect
title. Pushed once, and again only if the source title changes
(`activities.endurain_name` = last title pushed, `strava_id` = the match).

It authenticates with an Endurain API key (scopes `activities:upload`,
`activities:read`, `activities:write`) in the out-of-band Secret `endurain-api`, key `API_KEY`, in
namespace `fitness`. Keys expire (365 days by default); create a new one in
Endurain under Settings > Security > Sessions & access > API keys:

```sh
kubectl -n fitness create secret generic endurain-api --from-literal=API_KEY='endurain_...' \
  --dry-run=client -o yaml | kubectl apply -f -
```
