# Unit health alerts

Proves that stopping a unit on `v` reaches Discord. Needs `v` switched to this
build (`host/apply`), Falcon deployed with it (`falcon/apply`), and a request:
the recipe stops a user service and posts to the live Discord channel.

The sandboxed `unit-health` `alert-probe` check covers the same path without
deploying, with systemd, Passage and Discord stubbed.

## Doctor

```sh
systemctl list-timers unit-health.timer
cat /run/unit-health/unit-health.prom
curl -fsSG https://metrics.kube-stack.org/api/v1/query \
  --data-urlencode 'query=unit_health_active{host="v"}' | jq '.data.result | length'
```

Ready: the file is under two minutes old, every `unit_health_active` and
`unit_health_check_ok` is `1`, and Falcon returns one series per critical unit.

## Drive

```sh
date; systemctl --user stop spotifyd.service
```

Within 6 minutes the Discord channel shows
`unit-health: critical unit not active` naming `spotifyd.service`. Then:

```sh
systemctl --user start spotifyd.service
```

The resolved message follows within 5 minutes.

## Evidence

The two commands with their times, and the firing and resolved messages.
`journalctl -u unit-health` shows which check failed.

## Cleanup

`systemctl --user is-active spotifyd.service` prints `active`.
