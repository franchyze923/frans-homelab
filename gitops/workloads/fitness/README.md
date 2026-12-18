# fitness

My own copy of my exercise and health data, in a database I control. Started
fresh on 2026-12-18; nothing here depends on Strava.

- `fitness-db` — Postgres 17 + PostGIS on a 20 Gi Longhorn volume
- `garmin-sync` — hourly CronJob, Garmin Personal API -> database
  (see the header of `garmin-sync.yaml`)
- `fitness-db-backup` — nightly `pg_dump` to the NAS, 30 dated files kept
- NAS: `FranData/FranArchives/fitness/` — `raw/garmin/<year>/<id>.zip` (the
  original activity files, as downloaded) and `db-backups/`

The raw files are the real archive: the database can always be rebuilt from
them, and any other app can be fed from them.

## Connecting

From the LAN: host `192.168.40.201`, port `5432`, database `fitness`, user
`fitness`. In the cluster: `fitness-db.fitness:5432`. Password:

```sh
kubectl -n fitness get secret fitness-db -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d
```

```sh
kubectl -n fitness exec -it deploy/fitness-db -- psql -U fitness -d fitness
```

## Secrets (out-of-band, not in git)

- `fitness-db` — `POSTGRES_PASSWORD`
- `garmin-api` — `GARMIN_API_KEY`, the personal key from Garmin Connect >
  Settings > Personal API token. It expires; replace it with
  `kubectl -n fitness create secret generic garmin-api --from-literal=GARMIN_API_KEY='...' --dry-run=client -o yaml | kubectl apply -f -`

## Tables

Every row carries `source` (`garmin` today) so other devices and apps can be
added beside it without changing the layout.

| Table | One row per | Notes |
|---|---|---|
| `activities` | activity | sport, times, distance, heart rate..., `summary` (Garmin's own JSON), `fit_session` (totals from the file), `track` (GPS line, SRID 4326), `file_status` / `file_path` |
| `activity_points` | recorded sample (usually 1 s) | time, lat/lon, altitude, distance, speed, heart rate, cadence, power, temperature; `extra` holds the rest (running dynamics...) |
| `activity_laps` | lap | start, duration, distance, heart rate, speed; `raw` has every lap field |
| `health_raw` | day and kind | Garmin's JSON as received; kinds: `daily_summary`, `sleep`, `hrv`, `weight`, `vo2max` |
| `daily_health` (view) | day | steps, resting HR, calories, stress, body battery, sleep stages and score, HRV, VO2 max |
| `sync_state` | — | job bookkeeping (cached session token, history cursors) |

Units are metric and times are UTC (`start_time_local` is wall-clock time).

```sql
-- miles per sport per year
SELECT date_part('year', start_time_local) AS year, sport, count(*),
       round((sum(distance_m) / 1609.34)::numeric, 1) AS miles
FROM activities GROUP BY 1, 2 ORDER BY 1, 2;

-- heart rate and pace through one activity
SELECT ts, heart_rate, speed_ms, altitude_m FROM activity_points
WHERE source_id = '24874967541' ORDER BY seq;

-- last two weeks of health
SELECT * FROM daily_health ORDER BY day DESC LIMIT 14;
```

## Operations

```sh
kubectl -n fitness create job --from=cronjob/garmin-sync garmin-sync-now   # run now
kubectl -n fitness logs job/garmin-sync-now
```

Re-load one activity from Garmin: `UPDATE activities SET file_status = NULL,
file_attempts = 0 WHERE source_id = '...';` — the next run fetches it again.
