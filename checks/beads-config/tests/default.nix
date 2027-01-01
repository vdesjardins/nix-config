{pkgs, ...}: let
  hook = import ../../beads-config.nix {inherit pkgs;};
in {
  checks.config = pkgs.runCommand "beads-config-test" {} ''
    mkdir .beads
    cp ${../../../.beads/config.yaml} .beads/config.yaml
    chmod u+w .beads/config.yaml
    ${hook.entry}
    cp .beads/config.yaml good.yaml

    reject() {
      cp good.yaml .beads/config.yaml
      printf '\n%b\n' "$1" >> .beads/config.yaml
      if ${hook.entry}; then
        echo 'Guard unexpectedly accepted an invalid configuration' >&2
        exit 1
      fi
    }

    reject 'sync:\n  remote: file:///tmp/remote'
    reject '"sync.remote": null'
    reject 'sync: {git-remote: origin}'
    reject '# git@GitHub.com:example/repo.git'
    reject 'url: "https://github\\u002ecom/example/repo"'
    reject 'dolt: {local-only: true, auto-push: true}'
    reject 'dolt.local-only: false'
    reject 'backup: {enabled: true, git-push: true}'
    reject '['
    touch "$out"
  '';
}
