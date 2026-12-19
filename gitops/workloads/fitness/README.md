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

## Weight (Withings)

`garmin-sync` also reads the `weight-dashboard` app's `/api/weights` (that app
keeps the Withings login) and stores every scale reading in
`body_measurements` (`source = 'withings'`; weight, fat %, muscle, bone,
hydration). View `weight_daily` gives one row per day (the day's last reading,
kg and lb). No Withings credentials live in this app.

## Endurain feed

`garmin-sync` also uploads each archived file to Endurain (see
`../endurain/README.md`); columns `endurain_status`, `endurain_id` and
`endurain_error` on `activities` track it. Skipped if Secret `endurain-api`
is absent.

The same job copies the other way too: any Endurain activity that did not come
from the Garmin archive (a workout imported from Apple Health by the Endurain
phone app, or a file uploaded there by hand) is stored here with
`source = 'endurain_app'`, its original file archived under
`raw/endurain_app/<year>/` and its points loaded. Activities from a Strava
account export imported into Endurain are stored as `source = 'strava'` with
the Strava activity id (files under `raw/strava/<year>/`; the untouched export
ZIP is in `strava-export/` on the NAS). If Endurain later merges such
a workout with the Garmin recording of the same effort, the phone copy is
dropped here and Garmin's kept.

## Strava export

`strava_export_activities` holds `activities.csv` from a Strava account export
(one row per Strava activity: title, description, type, every column in
`raw`). Loaded by hand on 2026-12-18 from the ZIP archived in `strava-export/`
on the NAS; reload after a newer export to refresh titles.

## Viewers (`viewers.yaml`)

- pgweb — https://pgweb.franpolignano.com — browse tables, run SQL, export
  CSV. No login; read-only.
- Metabase — https://metabase.franpolignano.com — charts and dashboards. Its
  own admin account is created in the first-run wizard. Connect it to the
  data with: PostgreSQL, host `fitness-db`, port `5432`, database `fitness`,
  user `fitness_ro`, password from Secret `fitness-viewer`.

In Metabase the data is the "Fitness" database, and the starter charts and
the "Fitness overview" dashboard live in the "Fitness" collection (created
through the API on 2026-12-18; they are stored in Metabase, not in git). The
admin API key used for that is in the out-of-band Secret `metabase-api`.

Both use the read-only login. To recreate it and Metabase's settings
database after a rebuild (then put the passwords in the Secrets
`fitness-viewer` and `metabase-db`):

```sql
CREATE ROLE fitness_ro LOGIN PASSWORD '...';
GRANT CONNECT ON DATABASE fitness TO fitness_ro;
GRANT USAGE ON SCHEMA public TO fitness_ro;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO fitness_ro;
ALTER DEFAULT PRIVILEGES FOR ROLE fitness IN SCHEMA public GRANT SELECT ON TABLES TO fitness_ro;
REVOKE SELECT ON sync_state FROM fitness_ro;
ALTER ROLE fitness_ro SET default_transaction_read_only = on;
CREATE ROLE metabase LOGIN PASSWORD '...';
CREATE DATABASE metabase OWNER metabase;
```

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
