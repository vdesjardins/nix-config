# Window identity extension

Stores a UUID on each normal, non-private Firefox window and, on request from
`desktop-session-restore`, briefly prefixes window titles so the compositor
window can be matched to it. It talks only to its native messaging host.

## Signing

Release Firefox loads only add-ons signed by Mozilla. Signing as *unlisted*
uploads the source to addons.mozilla.org without publishing a listing. It is a
one-time step per extension version and needs AMO API credentials from
<https://addons.mozilla.org/developers/addon/api/key/>.

```sh
export WEB_EXT_API_KEY=... WEB_EXT_API_SECRET=...
nix shell nixpkgs#web-ext -c web-ext sign --channel unlisted \
  --source-dir packages/desktop-session-restore-firefox-extension/src \
  --artifacts-dir /tmp/signed-extension
```

Copy the resulting XPI to `signed/<manifest version>.xpi` next to this file and
track it; the package then installs it instead of building an unsigned one.
AMO never signs the same version twice, so bump `version` in
`src/manifest.json` for every change.

## Limits

- `titlePreface` is shared by all extensions. A window name set through another
  extension (Sidebery can do this) is removed by a probe.
- Private windows are not identified and are never moved.
