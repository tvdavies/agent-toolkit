## Setup on a new machine

1. Get the service account key from Tom (it is not in this repository).
2. Install it and point Claude Code sessions at it. The account is read from
   the key; the config dir defaults to `~/.config/gcloud-agent`:

   ```bash
   scripts/setup.sh --key /path/to/key.json --claude-settings
   ```

3. Start a new session; existing ones keep their old environment.

## Granting a new permission

Add the role to `ROLES` in `scripts/grant-roles.sh` with a comment saying which
task needs it (or to `SA_ROLES` for a role on one service account), then have
Tom run the script with `LLEVERAGE_GCP_SERVICE_ACCOUNT` set. It uses Tom's own
login, adds only the missing bindings and prints the roles the account holds
afterwards. `--dry-run` lists the missing bindings and changes nothing.
