# fitness

My own copy of my exercise and health data, in a database I control. Started
fresh on 2026-12-18; nothing here depends on Strava (its API is one more
feed, and stops working whenever the subscription lapses).

- `fitness-db` — Postgres 17 + PostGIS on a 20 Gi Longhorn volume
- `garmin-sync` — hourly CronJob, Garmin Personal API -> database
  (see the header of `garmin-sync.yaml`)
- `strava-sync` — hourly CronJob, Strava API -> database
  (see "Strava API" below and the header of `strava-sync.yaml`)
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

- `strava-api` — `STRAVA_CLIENT_ID`, `STRAVA_CLIENT_SECRET`,
  `STRAVA_REFRESH_TOKEN`; values in `cluster/strava-credentials.txt` (the API
  app at strava.com/settings/api). The job keeps the live token in
  `sync_state` (`strava_token`).

## Strava API

`strava-sync` (hourly at :37, since 2026-12-25) keeps `strava_activities`: one
row per Strava activity with its title, description, sport, gear, kudos and
Strava's own JSON (`summary` from the list, `detail` the full activity
including laps and splits). `gone_at` marks one deleted on Strava. It lists
the last 30 days every run and everything once a day, and re-reads the detail
when the summary changes.

A workout that no Garmin recording covers (Apple Watch, Strava phone app) is
also stored in `activities` as `source = 'strava'`, with its per-second
streams in `activity_points` and laps in `activity_laps`. The API gives no
original file, so the archive holds Strava's JSON instead:
`raw/strava/<year>/<id>.strava.json.gz`. A Garmin recording of the same effort
gets `strava_id` set (same start time, within two minutes) and is never
duplicated; an activity recorded on a Garmin is given 24 hours to arrive from
Garmin before Strava's copy is stored, and that copy is dropped if the Garmin
one turns up later.

`source = 'strava'` rows with `endurain_id` set came from the account export
through Endurain (below) and are left to `garmin-sync`. Activities added from
the API are not sent to Endurain.

Strava allows 300 read requests per 15 minutes and 3000 a day; the job stops
at 80 % and continues the next hour.

```sql
-- every Strava activity with the row that holds its data here
SELECT s.strava_id, s.start_time_local, s.name, s.gear_name, a.source, a.source_id
FROM strava_activities s
LEFT JOIN activities a ON a.strava_id = s.strava_id
                       OR (a.source = 'strava' AND a.source_id = s.strava_id::text)
ORDER BY s.start_time DESC;
```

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
on the NAS. Titles now come from `strava_activities` (the API); this table is
only the fallback where that one does not exist.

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
| `strava_activities` | Strava activity | title, description, gear, kudos, `summary` / `detail` (Strava's JSON); see "Strava API" |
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
kubectl -n fitness create job --from=cronjob/strava-sync strava-sync-now   # same for Strava
```

Re-load one activity from Garmin: `UPDATE activities SET file_status = NULL,
file_attempts = 0 WHERE source_id = '...';` — the next run fetches it again.
