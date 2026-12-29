# FileBrowser

<img src="../../logos/filebrowser.png" alt="FileBrowser logo" width="64">

Browses, shares and uploads files on the NAS from a browser (FileBrowser Quantum).

| Item             | Details                                                                                          |
|------------------|--------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                             |
| **Address**      | `file.<domain>` (`files.<domain>` redirects), LAN port `4007`                                    |
| **Compose file** | [`compose/filebrowser.yml`](../../compose/filebrowser.yml)                                       |
| **Sign-in**      | OIDC, admins 2FA (`filebrowser_admins`), users 1FA (`filebrowser_users`); public shares are open |
| **Data**         | `storage/filebrowser/`; files on the NAS                                                         |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                        |
| **Upstream**     | [gtsteffaniak/filebrowser](https://github.com/gtsteffaniak/filebrowser)                          |

## Access

The configuration is `docker/filebrowser/config/config.yaml`. It has two sources, each its own mount:

| Source      | Who                                | Access                                                      |
|-------------|------------------------------------|-------------------------------------------------------------|
| `documents` | Admins, once enabled for each user | Read-only                                                   |
| `shared`    | Everyone                           | View, download and upload; no changing or deleting of files |

New users only get `shared`. An admin turns on `documents` for another admin, and can grant more permissions to a user, under
**User Management**.

The sidebar's **Tools** link is hidden for new users (`showTools` in the configuration). For existing users, an admin enforces
**Show tools in sidebar** under **User Management** > **User defaults**; admins are exempt, and change it in their own profile. This
only hides the link: `/tools` still opens. To block a tool, use **Tool access defaults** on the same page, but keep advanced search
enabled, as the normal search needs it.
