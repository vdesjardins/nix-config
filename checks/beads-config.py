"""Keep public repository Beads configuration local-only."""

import sys
from pathlib import Path

import yaml


def validate(text):
    config = yaml.safe_load(text)
    if not isinstance(config, dict):
        return "expected a YAML mapping"

    if "github.com" in text.lower() or "github.com" in yaml.safe_dump(config).lower():
        return "GitHub URLs are not allowed"

    def section(mapping):
        return {
            key.lower(): value for key, value in mapping.items() if isinstance(key, str)
        }

    config = section(config)
    for name, keys in {
        "sync": {"remote": None, "git-remote": None},
        "dolt": {"local-only": True, "auto-push": False},
        "backup": {"enabled": False, "git-push": False},
    }.items():
        settings = config.get(name, {})
        if not isinstance(settings, dict):
            return f"{name} must be a mapping"
        settings = section(settings)
        for key, required in keys.items():
            dotted = f"{name}.{key}"
            if dotted in config or (
                key in settings
                if required is None
                else settings.get(key) is not required
            ):
                return f"invalid setting: {dotted}"
    return None


def main():
    path = Path(sys.argv[1])
    try:
        error = validate(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, yaml.YAMLError):
        error = "could not read valid YAML"
    if error:
        print(f"{path}: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
