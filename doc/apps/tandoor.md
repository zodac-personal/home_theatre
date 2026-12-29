# Tandoor

<img src="../../logos/tandoor.png" alt="Tandoor logo" width="64">

Recipe manager, meal planner and shopping list.

| Item             | Details                                                                 |
|------------------|-------------------------------------------------------------------------|
| **Host**         | Main                                                                    |
| **Address**      | `recipe.<domain>`, LAN port `4014`                                      |
| **Compose file** | [`compose/tandoor.yml`](../../compose/tandoor.yml)                      |
| **Sign-in**      | OIDC, 1FA (`tandoor_admins`, `tandoor_users`)                           |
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
docker compose exec -T tandoor sh -c 'cd /opt/recipes && . venv/bin/activate && python manage.py shell' <<'EOF' | grep RESULT
from django.contrib.auth.models import User
for u in User.objects.all(): print("RESULT", u.username, "superuser:", u.is_superuser, "OIDC:", u.socialaccount_set.exists())
EOF
```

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
