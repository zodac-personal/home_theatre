# Database upgrades

A new major version of PostgreSQL can't read the files of an older one. So the database is dumped, the container is moved to the new
version with empty storage, and the dump is loaded into it. A minor version (e.g. 19.0 to 19.1) needs none of this: change the image's
version and recreate the container.

The steps are the same for every database, but [Tracearr's](#tracearr) needs a check first and its own step 6.

## Databases

| Database         | Host | User ID | Storage (`DB_DIR`)       | Stop first (`APPS`)                                |
|------------------|------|---------|--------------------------|----------------------------------------------------|
| `authelia-db`    | SER  | 2001    | `storage/authelia-db`    | `authelia authelia-cache`                          |
| `dispatcharr-db` | Main | 2217    | `storage/dispatcharr-db` | `dispatcharr dispatcharr-celery dispatcharr-cache` |
| `diurnal-db`     | Main | 2105    | `storage/diurnal-db`     | `diurnal`                                          |
| `homebox-db`     | Main | 2101    | `storage/homebox-db`     | `homebox`                                          |
| `lancensus-db`   | SER  | 2008    | `storage/lancensus-db`   | `lancensus`                                        |
| `linkwarden-db`  | Main | 2103    | `storage/linkwarden-db`  | `linkwarden`                                       |
| `lldap-db`       | SER  | 2002    | `storage/lldap-db`       | `lldap`                                            |
| `reitti-db`      | Main | 2104    | `storage/reitti-db/data` | `reitti reitti-cache reitti-tile-cache`            |
| `romm-db`        | Main | 2215    | `storage/romm-db`        | `romm romm-cache`                                  |
| `sonarqube-db`   | Main | 2108    | `storage/sonarqube-db`   | `sonarqube`                                        |
| `tandoor-db`     | Main | 2100    | `storage/tandoor-db`     | `tandoor`                                          |
| `tracearr-db`    | Main | 2216    | `storage/tracearr-db`    | `tracearr`                                         |

The user ID is the one in the database's `user:` line in its compose file. If that ever changes, change it here too.

## Steps

Read the [exceptions](#exceptions) first. Take a [full backup](backups.md#full-backups) of the container group from Main, then run the
rest on the database's own host, from the repo root and in one terminal.

1. Set the values for the database, from the table. This is Tandoor's:

    ```bash
    export COMPOSE_FILE=docker-compose.yml  # docker-compose-ser.yml on SER
    DB=tandoor-db
    DB_UID=2100
    DB_DIR=storage/tandoor-db
    APPS=(tandoor)
    ```

2. Stop the app, so that nothing changes after the dump, then dump the database:

    ```bash
    docker compose stop "${APPS[@]}"
    (umask 077; docker compose exec -T "$DB" sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "backup_$DB.dump")
    ```

3. Check that the dump can be read. This lists the last thing in it, and must not show an error:

    ```bash
    docker compose exec -T "$DB" pg_restore --list < "backup_$DB.dump" | tail -1
    ```

4. Remove the container, and set its storage aside. The new directory must belong to the container's user, or PostgreSQL can't
   write to it:

    ```bash
    docker compose rm -sf "$DB"
    sudo mv "$DB_DIR" "$DB_DIR.old"
    sudo install -d -o "$DB_UID" -g "$DB_UID" -m 700 "$DB_DIR"
    ```

5. Change the version of the database's image in its compose file, then start it:

    ```bash
    docker compose up -d "$DB" --wait
    ```

6. Load the dump into a new, empty database:

    ```bash
    docker compose exec -T "$DB" sh -c 'dropdb -U "$POSTGRES_USER" --maintenance-db=postgres "$POSTGRES_DB" &&
      createdb -U "$POSTGRES_USER" --maintenance-db=postgres "$POSTGRES_DB"'
    docker compose exec -T "$DB" sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --exit-on-error' < "backup_$DB.dump"
    ```

7. Start the app, and check that its data is there:

    ```bash
    docker compose up -d "${APPS[@]}" --wait
    ```

8. Once you're sure, delete the old storage and the dump, which holds the app's data unencrypted:

    ```bash
    sudo rm -rf "$DB_DIR.old"
    rm "backup_$DB.dump"
    ```

To upgrade several databases, repeat the steps for each one.

## Rolling back

This is for an upgrade that went wrong. To restore a backup from before an upgrade, see
[After a database upgrade](backups.md#after-a-database-upgrade).

Until step 8, the old database is untouched. Put the old image version back in the compose file, then:

```bash
docker compose rm -sf "${APPS[@]}" "$DB"
sudo rm -rf "$DB_DIR"
sudo mv "$DB_DIR.old" "$DB_DIR"
docker compose up -d "${APPS[@]}" --wait
```

## Exceptions

- **Authelia and LLDAP:** nobody can sign in to any app while either is down.
- **Dispatcharr** stays on the major version that is bundled in its image, as its own backups use that version's `pg_dump`. Only
  upgrade once a Dispatcharr release bundles the new one.
- **Reitti** uses PostGIS. If step 6 fails with `extension "..." is not available`, the new image has dropped an extension that the old
  database still lists. Roll back, remove the extension (`DROP EXTENSION`) if Reitti doesn't use it, and start again.
- **SonarQube** must support the new version. It doesn't support PostgreSQL 19 yet, so it stays on 18.
- **Tracearr** is TimescaleDB, whose dumps need extra steps: see [below](#tracearr).

## Tracearr

`tracearr-db` is PostgreSQL with the TimescaleDB extension, and its image's tag has both versions (`pg18.7-ts2.32.3`). Only change
PostgreSQL's here. The TimescaleDB version must be the same before and after, or the dump doesn't load properly.

Before step 1:

1. Check that there is an [image](https://hub.docker.com/r/timescale/timescaledb-ha/tags) with the new PostgreSQL version and the
   TimescaleDB version already in use. If there's only one with a newer TimescaleDB, move to that TimescaleDB version on the current
   PostgreSQL first. There was no image for PostgreSQL 19 on 2026-12-28.
2. Check that Tracearr's image has the new version's `pg_dump`, or its own backups (**Settings** > **Backup**) stop working. The first
   number must be at least the new PostgreSQL version:

    ```bash
    docker compose exec -T tracearr pg_dump --version
    ```

3. Update the extension inside the database, as a new image doesn't do that by itself. This can't be undone, but is harmless if it's
   already up to date. The version it prints must be the one in the image's tag:

    ```bash
    docker compose exec -T tracearr-db sh -c 'psql -X -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "ALTER EXTENSION timescaledb UPDATE"'
    docker compose exec -T tracearr-db sh -c 'psql -X -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "\dx timescaledb"'
    ```

Then follow the [steps](#steps). In step 2, `pg_dump` warns about circular foreign keys on `continuous_agg`, which is harmless. Replace
step 6 with this, which is [TimescaleDB's method](https://www.tigerdata.com/docs/self-hosted/latest/migration/entire-database). Run the
commands one at a time, and [roll back](#rolling-back) if one shows an error:

```bash
docker compose exec -T "$DB" sh -c 'dropdb -U "$POSTGRES_USER" --maintenance-db=postgres --force "$POSTGRES_DB" &&
  createdb -U "$POSTGRES_USER" --maintenance-db=postgres "$POSTGRES_DB"'
docker compose exec -T "$DB" sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
  -c "CREATE EXTENSION IF NOT EXISTS timescaledb" -c "SELECT timescaledb_pre_restore()"'
docker compose exec -T "$DB" sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --exit-on-error' < "backup_$DB.dump"
docker compose exec -T "$DB" sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
  -c "SELECT timescaledb_post_restore()" -c "ANALYZE"'
```

`catalog version mismatch` from the last command means that the TimescaleDB versions differ. Most of the history is then missing in
Tracearr, even though `pg_restore` showed no error.

Tracearr's history should look the same in step 7. Take a new full backup afterwards.
