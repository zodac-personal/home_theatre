# Code quality config overrides

What homelab changes about the shared gate and updater of [code-quality-config](../code-quality-config/scripts/README.md):

- `gate.conf`: the steps that its older scripts don't pass yet, and its own rules for Markdown and Dockerfiles.
- `update.conf`: **the deployed stack is never updated by a script**. Images in `compose/` are bumped by hand, as described in
  `.claude/reference/upgrades.md`. The updater leaves out the files in `PROTECTED`, and fails if one of them changes.
- `update.d/drawio.sh`: the draw.io image that exports the architecture diagram.
- `update.d/scanners.sh`: Grype, Syft and Gitleaks, which the workflows download with a checksum.
