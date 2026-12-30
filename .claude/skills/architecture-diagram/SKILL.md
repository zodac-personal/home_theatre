---
name: architecture-diagram
description: Update the architecture diagram (doc/home_theatre.drawio) and regenerate the README's PNG (doc/home_theatre.png) from it. Use whenever a service is added, moved between hosts, removed, renamed, or changes how it connects (proxy, SSO, logs, DB), or when the owner says the diagram or its PNG is out of date. The .drawio and the .png always change together.
---

# Architecture diagram

`README.md` shows `doc/home_theatre.png`; its source is `doc/home_theatre.drawio` (one page, ~80 KB of escaped
HTML). **Every change to the .drawio must re-export the PNG** in the same piece of work - a .drawio-only change
leaves the README stale.

## Don't read the raw .drawio

Get a compact map instead (absolute positions, kinds, SSO dots, edges by label - ~16 KB for the whole diagram):

```bash
python3 .claude/skills/architecture-diagram/list_cells.py                          # everything
python3 .claude/skills/architecture-diagram/list_cells.py --area 200 200 960 560   # one region (e.g. the SER box)
```

Then `grep -n '<id>' doc/home_theatre.drawio` for the exact XML of only the cells you will change.

## Editing

The personal-info hook blocks Write/Edit on repo files (see the project memory), so edit from Bash with a short
`python3` script and repo-relative paths: string replacements with an `assert s.count(old) == 1` each, new cells
inserted just before the closing `</root>` (indented 6 spaces). Parse the result afterwards (`xml.etree.ElementTree.parse`).

The hook also refuses any command whose text contains a real value from `.env` - if an old cell holds one (the
diagram once linked to a LAN IP), match it with a regex (`[0-9.]+`) instead of typing it, and tell the owner the
value is still in git history.

Conventions (read the legend at the top of the PNG if unsure):

| Thing | How it is drawn |
| --- | --- |
| Hosts / areas | `rounded=0` boxes with `opacity`; SER `200,200 760x360`, Main PC `80,600`, Oracle `1440,160`, NAS, Mobile Apps |
| Service (exposed) | `rounded=1;whiteSpace=wrap;html=1;`, 120x40, label `<a href="upstream repo">Name</a><br><i><sub>Role</sub></i>` |
| Internal service | as above + `fillColor=#cdcdcd;strokeColor=#666666;fontColor=#333333;` |
| New / planned / deprecated | dashed blue `#dae8fc` / dashed yellow `#fff2cc` / red `#f8cecc` |
| SSO status | a 10x10 `ellipse;...aspect=fixed` at `x=110` inside a `group` with the box: green `#00ff00` = the app signs in with OIDC, yellow `#fff2cc` = it doesn't, forward-auth included. LLDAP never gets a dot: Authelia depends on it, so it could never use OIDC (owner, 2026-12-30) |
| Mobile Apps | Only third-party apps, and none that just send data (OwnTracks). An app's official client goes only on its page, under "Phone apps" (owner, 2026-12-30) |
| Database / cache | 30x20 `PSQL` / `Valkey` boxes in the service's top-left corner, same group |
| Proxied by Traefik | edge Traefik -> service (`edgeStyle=orthogonalEdgeStyle;...`) |
| Log / agent links | dashed edges (`dashed=1`) |

Keep the 40px grid: boxes at multiples of 20/40, with room for edges between them. Use readable new ids
(`grafanaAlloy`, `dozzleAgent-ser`) rather than random ones.

## Export the PNG

```bash
.claude/skills/architecture-diagram/export_png.sh                          # doc/home_theatre.drawio -> doc/home_theatre.png
.claude/skills/architecture-diagram/export_png.sh <in.drawio> [<out.png>]  # anything else (repo-relative paths)
```

It runs draw.io desktop from a pinned headless image (`DRAWIO_IMAGE` in the script, bumped by
`.github/scripts/update_dependency_versions.sh`) through Docker - the sandbox's nested Docker, or the host's - and
embeds the diagram in the PNG, so the PNG still opens in draw.io. The first run pulls the image (~2 GB); later runs
take a few seconds. It prints only a one-line result unless the export fails.

Then look at the PNG **once** (Read the file) to check the new boxes and edges don't overlap anything - that one
look is the only time the full picture is worth its tokens. Fix and re-export if they do; don't re-read it after a
change you are sure of.

Commit message convention: `[<Service>] ...architecture diagram...`, with the .drawio and .png in the same commit.
