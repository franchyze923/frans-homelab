# steps-dashboard

Flask/gunicorn app that shows daily step counts at `steps.franpolignano.com`
(`/api/steps` JSON, `/metrics` for Prometheus). It copies the counts from the
`fitness` database (see `../fitness/`), which the `garmin-sync` job fills from
Garmin's official Personal API, and caches them in SQLite on the
`steps-dashboard-data` PVC.

A background thread re-reads the last 7 days hourly. The app holds no Garmin
credentials: until 2026-12-18 it logged in to Garmin Connect itself with
email/password (Secret `garmin-creds`, tokens on the PVC), both now deleted.

## Image

Built from `~/repos/steps-dashboard` (Dockerfile) and pushed to
`franchyze923/steps-dashboard:latest`. To update:

```sh
cd ~/repos/steps-dashboard
podman build -t franchyze923/steps-dashboard:latest .
podman push franchyze923/steps-dashboard:latest
kubectl rollout restart deploy/steps-dashboard -n steps-dashboard
```

## Secret (applied out-of-band, NOT in git)

Secret `fitness-db-ro`, key `FITNESS_DB_URL`: the read-only `fitness_ro`
login, whose password is in Secret `fitness-viewer` in namespace `fitness`.

```sh
PW=$(kubectl -n fitness get secret fitness-viewer -o jsonpath='{.data.PGPASSWORD}' | base64 -d)
kubectl -n steps-dashboard create secret generic fitness-db-ro \
  --from-literal=FITNESS_DB_URL="postgres://fitness_ro:$PW@fitness-db.fitness:5432/fitness"
```
