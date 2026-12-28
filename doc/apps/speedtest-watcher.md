# Speedtest Watcher

<img src="../../logos/speedtest-watcher.png" alt="Speedtest Watcher logo" width="64">

Runs an Ookla speed test every hour, keeps the history and graphs, and sends an alert when the connection is slow or down.

| Item             | Details                                                                                           |
|------------------|---------------------------------------------------------------------------------------------------|
| **Host**         | SER                                                                                               |
| **Address**      | `speedtest.<domain>`                                                                              |
| **Compose file** | [`compose/speedtest.yml`](../../compose/speedtest.yml)                                            |
| **Sign-in**      | OIDC, 1FA (`speedtest_admins`)                                                                    |
| **Data**         | `storage/speedtest-watcher/`                                                                      |
| **Backup**       | [Full backup](../backups.md#full-backups); **Settings** > **Storage** (without the OIDC settings) |
| **Upstream**     | [remotesojourner/speedtest-watcher](https://github.com/remotesojourner/speedtest-watcher)         |

The app has no roles, so anyone who can sign in can change everything. Its results **and all of its settings** are in one SQLite
database in `storage/speedtest-watcher/data/`, which must stay on a local disk.

## Setup

1. Create the `speedtest_admins` group in LLDAP, and add yourself to it.
2. Generate the OIDC client secret on SER. Put the **Digest** in the `Speedtest Watcher OIDC` client in
   `docker/authelia/config/configuration.yml`, restart `authelia`, and keep the **Random Password** for step 6:

    ```bash
    docker compose -f docker-compose-ser.yml exec authelia authelia crypto hash generate pbkdf2 \
      --variant sha512 --random --random.length 72 --random.charset rfc3986
    ```

3. In Apprise, save a configuration with the key `speedtest_<random>` ([how to make one](apprise.md#configurations)) that holds
   `discord://<webhook_id>/<webhook_token>?format=markdown&fields=no`. The two options turn the alerts into Discord cards.
4. Create the storage directories with the command above the `user:` line in `compose/speedtest.yml`.
5. Start the app, then open `https://speedtest.<domain>`. **It is open to the internet until sign-in is turned on**, so do step 6
   straight away:

    ```bash
    docker compose -f docker-compose-ser.yml up -d speedtest --wait
    ```

6. Complete the welcome steps (Ookla, and the speeds that results are judged against), then go straight to **Settings**>
   **Security**. Turn on **Require sign-in**, with provider URL `https://auth.<domain>`, the client ID from Authelia's
   configuration, the secret from step 2, the default scopes, and **No access** for people who aren't signed in. Saving sends you
   to Authelia to sign in. Check that a private window can't see anything.
7. Set the rest under **Settings**:
    - **Schedule**: every hour. Ookla limits tests per home IP, and refuses them with "Limit reached" if they run too often. If
      that happens, pause the tests for a few hours, as every retry counts towards the limit.
    - **Provider**: **Random**, only these servers: `5749`, `25477`, `4953`, `11327`.
    - **Storage**: data retention of `30` days.
    - **Integrations** > **Apprise**: server URL `https://apprise.<domain>` (the public URL, so that Apprise can move to another host),
      the key from step 3, no URLs and no title. Turn off the messages for finished and skipped tests, paste in the messages from
      [Alert Cards](#alert-cards), then use **Send test** (it sends the finished message, so it looks plainer than the others).

Upgrades and restarts keep these settings. If the data directory is ever lost, or **Factory reset** is used, the app has no login
again until step 6 is repeated (accepted risk). When moving it to another host, copy the directory before starting it there.

## Alert cards

The messages for the Apprise integration. Apprise colours the card by alert type: red for a failed test, yellow for missed
targets, green for meeting them again, and blue for the connection alerts. The `diff` block shows what went wrong in red. The
app can't change a message depending on the result, so it names the missed targets instead of highlighting their rows.

Test failed:

````text
### ❌ Speed test failed ❌
```diff
- %error%
```
**Time**
%year%-%month%-%day% %hour%:%minute%

[Open Speedtest Watcher](https://speedtest.<domain>)
````

Targets missed:

````text
### ⚠️ Speed test missed its targets ⚠️
```diff
- Missed: %missed%
```
**Download**
%download% Mbps (target: at least %threshold_download%)

**Upload**
%upload% Mbps (target: at least %threshold_upload%)

**Ping**
%ping% ms (target: at most %threshold_ping%)

**Packet Loss (%)**
%packet_loss%

**Server**
%server%

**Time**
%year%-%month%-%day% %hour%:%minute%

[Open Speedtest Watcher](https://speedtest.<domain>)
````

Targets met again:

````text
### ✅ Speed tests are meeting their targets again ✅
**Download**
%download% Mbps (target: at least %threshold_download%)

**Upload**
%upload% Mbps (target: at least %threshold_upload%)

**Ping**
%ping% ms (target: at most %threshold_ping%)

**Server**
%server%

**Time**
%year%-%month%-%day% %hour%:%minute%

[Open Speedtest Watcher](https://speedtest.<domain>)
````

Connection lost:

````text
### ❌ The internet connection is down ❌
```diff
- Down since %since%
```
````

Connection restored:

````text
### ✅ The internet connection is back ✅
**Went Offline**
%since%

**Downtime Duration**
%downtime%
````

## Backups

A [full backup](../backups.md#full-backups) covers everything. **Settings** > **Storage** can also export the results (**Data**) and
the settings (**Settings Backup**), but leaves out the OIDC settings. Each full backup takes both, with `BACKUP_SPEEDTEST_API_TOKEN`
([Export keys](../backups.md#export-keys)). The settings file holds the integrations' secrets, such as the Apprise key.

For a copy of only this app that includes the OIDC settings, run from the repo root on SER:

```bash
docker compose -f docker-compose-ser.yml stop speedtest  # SQLite isn't safe to copy while it's being written to
sudo tar -czpf "backup_speedtest_$(date +%Y%m%d_%H%M).tar.gz" storage/speedtest-watcher/data
docker compose -f docker-compose-ser.yml start speedtest
```

The copy holds the OIDC client secret and the sign-in keys, so keep it off shared storage.

## Locked out

If OIDC breaks, uncomment `DISABLE_AUTH` in `compose/speedtest.yml`, run step 5 again, and fix the settings under **Security**.
Then comment it out and run step 5 once more. The app is open to the internet while it is set.
