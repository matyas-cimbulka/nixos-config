# Grafana MCP and Matrix alerts

Last checked: 2026-12-22

Setup by hand is in the user's manual steps
[7](../guides/manual-steps.md#7-create-the-grafana-service-account) and
[8](../guides/manual-steps.md#8-send-grafana-alerts-to-matrix).

## Grafana MCP

- `mcp-grafana` listens only on the `monitoring` VM's loopback and uses one Grafana service account.
  Teleport authenticates each bot and enforces its tool list
  (`grafanaMcpTools` in `modules/hosts/jupiter/microvms.nix`), so the account's Editor role
  isn't the security boundary.
- `grafana-mcp-repo` and `grafana-mcp-debug` can read dashboards and query Prometheus and
  Loki, raw logs included. Only `grafana-mcp-repo` may call `update_dashboard`. The user's
  own Teleport account has the `grafana-mcp-repo` role too.
- Grafana sees only the service account. Use Teleport's audit log to tell the bots apart.
- The deploy creates the bots but not their join credentials. Give each bot instance its own
  [Machine ID join method](https://goteleport.com/docs/machine-workload-identity/deployment/)
  and use its short-lived identity with `tsh mcp connect`, never a person's session. Keep
  those credentials outside workspaces and sandboxes.
- The app role is part of the `monitoring-node` token. If Teleport on `monitoring` doesn't register the
  app, read its rejoin errors. Working SSH doesn't prove app access.

Checks: the `teleport` and `grafana-mcp` journals on `monitoring` are clean; port 8000 listens only on `127.0.0.1` there; `tsh ssh` to it works; both bots
can run both query types; the repo bot can update a dashboard, and the debug bot is refused.

To turn it off, set `deployment.enableGrafanaMcp = false` and deploy. Teleport keeps
resources that were applied earlier, so also revoke the bots' join credentials, delete the
bots and roles, and revoke the Grafana token.

## Alerts to Matrix

- The `grafana-hookshot-tunnel` service on `monitoring` runs `tbot` as the `grafana-hookshot` bot and
  opens `127.0.0.1:9900` to the `hookshot-webhook` app on `matrix`. The bot can reach only
  that app and has no Matrix token or SSH role. Its key must not be shared with a node or an
  MCP bot.
- The tunnel and its Teleport resources exist only while
  `deployment.grafanaHookshotPublicKey` is set.
- The agent on `matrix` serves that app, so alerts need that VM's Teleport key.
- Restart `access` before `monitoring` when the bot's key changes, because `access` registers it.
- Hookshot may post the whole payload if it has no `text` field, so never send Grafana's
  default JSON.

After a change, trigger a test alert. The firing and the resolved message must both reach
`#ops-alerts` and a locked phone. Keep any older alert route until they do.

Check on `monitoring` (untested): `sudo journalctl -b -u grafana-hookshot-tunnel`, then
`curl -i --max-time 5 http://127.0.0.1:9900/`. Hookshot's 404 is the good answer. A TLS
error, a timeout or a Teleport authorization error is not.
