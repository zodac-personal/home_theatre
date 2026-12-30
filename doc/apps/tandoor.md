# Tandoor

<img src="../../logos/tandoor.png" alt="Tandoor logo" width="64">

Recipe manager, meal planner and shopping list.

| Item             | Details                                                                 |
|------------------|-------------------------------------------------------------------------|
| **Host**         | Main                                                                    |
| **Address**      | `recipe.<domain>` (`tandoor.<domain>` redirects), LAN port `4014`       |
| **Compose file** | [`compose/tandoor.yml`](../../compose/tandoor.yml)                      |
| **Sign-in**      | OIDC (`tandoor_admins` 2FA, `tandoor_users` 1FA)                        |
| **Data**         | `storage/tandoor/`, `storage/tandoor-db/`                               |
| **Backup**       | [Full backup](../backups.md#full-backups); **Export** > **All recipes** |
| **Upstream**     | [TandoorRecipes/recipes](https://github.com/TandoorRecipes/recipes)     |

## Setup

After the first start, open the Django admin console (**User** > **Admin**), then **Sites**. Set the *Domain Name* and *Display Name*
to your own domain. There is no environment variable for this.

### Signing in

Tandoor's own login is off (`SOCIALACCOUNT_ONLY` in the compose file), for superusers too. Somebody who signs in with OIDC must therefore be
a superuser, or nobody can open the admin console. To list every user, whether they're a superuser, and whether they've signed in with OIDC,
run on Main:

```bash
docker compose exec tandoor-db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "
  SELECT username, is_superuser, EXISTS (SELECT 1 FROM socialaccount_socialaccount s WHERE s.user_id = u.id) AS oidc
  FROM auth_user u ORDER BY username"'
```

Put every superuser in the LLDAP group `tandoor_admins` too, which needs a second factor to sign in. Tandoor doesn't read the groups, so a
superuser who is only in `tandoor_users` can sign in with just a password.

If OIDC is down and you need to get in, comment out `SOCIALACCOUNT_ONLY`, recreate `tandoor`, and sign in with a password. Put it back afterwards.

## Backups

To export only the recipes, click the toolbox icon in the toolbar, then **Export** > **All recipes** > **Export**.

### Recipe book

Each [full backup](../backups.md#export-keys) makes one PDF of every recipe, to read while Tandoor is down. It has a title page, the
contents (each line is a link) and the recipes with their photos. It goes in the snapshot, and a copy that opens without restic goes
beside the restic repository on the NAS as `tandoor-recipes.pdf`, which each run replaces. It is only as new as the last backup.

If the backup share [only lets root in](../backups.md#browsing-the-backup-share), copy it out from Main and send it to whoever needs it:

```bash
sudo install -m 644 <folder holding the restic repository>/tandoor-recipes.pdf ~/
```

- **Setup:** make a read-only token, as `env/backup.env.template` describes, and put it in `BACKUP_TANDOOR_API_TOKEN` in
  `env/backup.env` on Main.
- **Not in it:** recipes that are themselves a file, files attached to a step (pictures are in it), pictures inside a step's text, and
  other people's private recipes. The backup's log lists the first two by name.
- **Not for restoring:** Tandoor can't import it. Restore the `tandoor` container group instead.

To make one without a backup, run from the repo root on Main:

```bash
mkdir -p backup_export && sudo scripts/backup/exports/tandoor.sh main backup_export
```

The layout is in `docker/tandoor-recipe-book/`. Its image is built on Main the first time, which needs the internet.
