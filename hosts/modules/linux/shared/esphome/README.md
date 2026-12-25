# ESPHome

Builds and updates ESPHome devices. Device configs live in `devices/`; the
module runs the ESPHome container, which serves ESPHome Device Builder (the
dashboard that replaced the built-in one in 2026.12), on the host that enables
it (`modules.esphome.enable`, falcon today). Secrets are not in the repo.

Device Builder has no login, so it listens on loopback only (port 6052). Open
it through a tunnel: `ssh -L 6052:127.0.0.1:6052 admin@<host>`, then
<http://127.0.0.1:6052>.

## E-paper panel (`devices/epaper-panel.yaml`)

Seeed XIAO 7.5" ePaper Panel (ESP32-C3, 800x480, black and white). It shows
the outside weather and the mode, temperature and target of five Gree air
conditioners from Home Assistant. It wakes every 15 minutes, redraws only when
something visible changed (and at least every 24 wakes), then deep-sleeps.

### Secrets

Secrets are split into passage entries; the module concatenates them into
`secrets.yaml` (a single flat namespace) on every container start:

| Entry | Holds |
| --- | --- |
| `hosts/<host>/esphome/common` | what every device shares: `wifi_ssid`, `wifi_password`, `lan_gateway`, `lan_subnet` |
| `hosts/<host>/esphome/devices/<name>` | the keys of `devices/<name>.yaml`, each prefixed with the device name |

For `epaper-panel` the device entry holds `epaper_panel_api_encryption_key`,
`epaper_panel_ip`, `epaper_panel_outside_entity` (a `weather.*` entity),
`epaper_panel_ac1_entity` to `epaper_panel_ac5_entity` (`climate.*` entities)
and `epaper_panel_ac1_label` to `epaper_panel_ac5_label` (short names, about
14 characters at most). Renaming any of those entities in Home Assistant
requires updating the passage entry, restarting `podman-esphome`, and
re-uploading the firmware OTA; otherwise `complete` stays false and the panel
skips redraws. The loopback health exporter (`127.0.0.1:9119`, scraped by
VictoriaMetrics) tracks mDNS last-seen times and checks `*_entity` references
against Home Assistant's entity registry so stale wakes or renamed entities
trigger Grafana alerts.

A new device is a new `devices/<name>.yaml` plus a new
`hosts/<host>/esphome/devices/<name>` entry, with keys prefixed by `<name>_`.
If an entry cannot be read, or two entries define the same key, the existing
`secrets.yaml` is kept and a warning is logged.

```sh
# change a secret
passage edit hosts/falcon/esphome/devices/epaper-panel
# local copy for building on your machine
{
  passage hosts/falcon/esphome/common
  passage hosts/falcon/esphome/devices/epaper-panel
} > devices/secrets.yaml
```

`devices/secrets.yaml` is gitignored.

### Change the layout or the data

Edit `devices/epaper-panel.yaml`. Drawing code is the `lambda` under
`display:`. Coordinates are pixels, origin top left. Roboto has no arrow
glyph, and every character a font draws must be in its `glyphs:` list or the
display shows a placeholder bar.

Icons come from the Material Symbols font (`f_icons`, `f_icons_small`). Add
the codepoint to that font's `glyphs:` and print it as a `"\uXXXX"` string.
The outside column reads the weather entity's `temperature`, `humidity`,
`wind_speed`, `wind_bearing`, `wind_speed_unit`, `dew_point` and
`cloud_coverage` attributes. The feels-like value is computed on the panel
(`feels_like.h`: wind chill when cold, humidex when warm) because met.no
publishes no apparent temperature. The cloud icon follows `cloud_coverage`
(`weather_icon.h`) and switches to its moon variant when `sun.sun` is below
the horizon.

Check that it builds (compiles only, does not touch the panel):

```sh
cd hosts/modules/linux/shared/esphome/devices
podman run --rm -v "$PWD:/config" -v esphome-cache:/cache \
  ghcr.io/esphome/esphome:2026.12.2 compile epaper-panel.yaml
```

### Update the panel without USB

The panel only listens for a few seconds after a timer wake, and for about 3
minutes after a reset or power-on. Either press **Reset** (the button behind
the stand, not Boot) and upload within 3 minutes:

```sh
podman run --rm --network=host -v "$PWD:/config" -v esphome-cache:/cache \
  ghcr.io/esphome/esphome:2026.12.2 upload epaper-panel.yaml --device <panel_ip>
```

or run that command in a loop that waits for the panel to answer `ping`, which
catches the next timer wake without any button press.

### Over USB, recovery and the battery

- The battery switch behind the stand must be **on** for battery operation. USB
  alone powers the panel but does not charge or replace the battery test.
- USB flashing needs the `dialout` group (set on `v`) or
  `sudo setfacl -m u:$USER:rw /dev/ttyACM0` after each reconnect. A sleeping
  panel has no USB port: reset it first.
- Back up the flash before writing to a new panel:
  `esptool --port /dev/ttyACM0 read-flash 0 0x400000 backup.bin`.
  Restore with `esptool --port /dev/ttyACM0 write-flash 0 backup.bin`.
  Keep backups outside the repo; they can contain Wi-Fi details.
- Boot-loader mode (Seeed): hold Boot, press Reset once, release Reset,
  release Boot.
- The static IP is set in `secrets.yaml`. A wrong gateway or subnet leaves the
  panel unreachable over Wi-Fi; recover over USB.
