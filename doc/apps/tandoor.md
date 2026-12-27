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

## Backups

To export only the recipes, click the toolbox icon in the toolbar, then **Export** > **All recipes** > **Export**.
