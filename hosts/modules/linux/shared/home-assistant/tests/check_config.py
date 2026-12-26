"""Check that the declared configuration, package and dashboard agree."""

import sys
from pathlib import Path
from types import SimpleNamespace

import jinja2
import yaml


class Loader(yaml.SafeLoader):
    pass


Loader.add_multi_constructor("!", lambda loader, tag, node: f"!{tag} {node.value}")


def load(path):
    return yaml.load(path.read_text(encoding="utf-8"), Loader=Loader)


def walk(node):
    yield node
    if isinstance(node, dict):
        node = node.values()
    elif not isinstance(node, list):
        return
    for child in node:
        yield from walk(child)


def render(template, states):
    class States(list):
        def __getattr__(self, domain):
            return States(s for s in self if s.domain == domain)

    env = jinja2.Environment()
    env.tests["eq"] = lambda value, other: value == other
    entities = States(SimpleNamespace(domain=d, state=s) for d, s in states)
    return env.from_string(template).render(states=entities).strip()


root = Path(sys.argv[1])
config = load(root / "configuration.yaml")

assert config["homeassistant"]["packages"] == "!include_dir_named packages"
for url, dashboard in config["lovelace"]["dashboards"].items():
    assert "-" in url, f"dashboard path needs a hyphen: {url}"
    assert dashboard["mode"] == "yaml"
    assert (root / dashboard["filename"]).is_file(), dashboard["filename"]

package = load(root / "packages" / "home_overview.yaml")
scripts = {f"script.{key}" for key in package["script"]}
sensors = {
    sensor["name"]: sensor
    for block in package["template"]
    for sensor in block["sensor"]
}
provided = scripts | {
    f"{domain}.{name.lower().replace(' ', '_')}"
    for domain, names in (
        ("sensor", sensors),
        ("light", [group["name"] for group in package["light"]]),
    )
    for name in names
}

dashboard = load(root / "dashboards" / "home.yaml")
used = {
    node["entity"]
    for node in walk(dashboard)
    if isinstance(node, dict) and "entity" in node
}
called = {
    node["action"]
    for node in walk(package["script"])
    if isinstance(node, dict) and str(node.get("action", "")).startswith("script.")
}
assert called <= scripts, f"undefined scripts: {called - scripts}"
assert provided <= used | called, f"unused definitions: {provided - used - called}"
missing = {e for e in used if e.startswith("script.")} - scripts
assert not missing, f"undefined scripts: {missing}"

# Room-named climate entities must not reach this public repository.
assert not [e for e in used if e.startswith("climate.")]

summary = sensors["AC Summary"]["state"]
assert render(summary, []) == "All off"
assert render(summary, [("climate", "off"), ("climate", "unavailable")]) == "All off"
mixed = [("climate", "heat"), ("climate", "cool"), ("climate", "off")]
assert render(summary, mixed) == "2 of 3 on · mixed"
assert render(summary, [("climate", "heat"), ("climate", "heat")]) == "2 of 2 on · heat"
assert render(summary, [("climate", "fan_only")]) == "1 of 1 on · fan only"

playing = sensors["Media Playing"]["state"]
assert render(playing, [("media_player", "off")]) == "0"
assert render(playing, [("media_player", "playing"), ("light", "playing")]) == "1"
