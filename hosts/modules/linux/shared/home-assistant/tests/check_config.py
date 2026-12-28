"""Check that the declared configuration, package and dashboard agree."""

import json
import re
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


def render(template, states, **variables):
    class States(list):
        def __getattr__(self, domain):
            return States(s for s in self if s.domain == domain)

        def __call__(self, entity_id):
            return next(s.state for s in self if s.entity_id == entity_id)

    env = jinja2.Environment()
    env.tests["eq"] = lambda value, other: value == other
    env.tests["in"] = lambda value, other: value in other
    entities = States(
        SimpleNamespace(domain=d.split(".")[0], entity_id=d, state=s) for d, s in states
    )
    return (
        env.from_string(template)
        .render(
            states=entities,
            expand=lambda ids: [s for s in entities if s.entity_id in ids],
            **variables,
        )
        .strip()
    )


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

groups = load(root / "packages" / "ac_groups.yaml")
helpers = {f"input_select.{key}" for key in groups["input_select"]}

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

# Room-named entities can carry people's names, which must not reach this
# public repository: only these generic ids are allowed.
climate_units = set(json.loads(Path(sys.argv[2]).read_text(encoding="utf-8")))
assert all(
    re.fullmatch(r"climate\.(bedroom_\d|masters|office|family|living_room)_ac", unit)
    for unit in climate_units
), f"non-generic climate ids: {climate_units}"
assert {e for e in used if e.startswith("climate.")} == climate_units

views = {view["path"]: view for view in dashboard["views"]}
assert len(views) == len(dashboard["views"]), "duplicate view paths"
assert set(views) == {
    "home",
    "climate",
    "security",
    "vacuums",
    "energy",
    "media",
    "house",
}
linked = {
    node["navigation_path"].removeprefix("/dashboard-home/")
    for node in walk(dashboard)
    if isinstance(node, dict)
    and str(node.get("navigation_path", "")).startswith("/dashboard-home/")
}
assert linked == set(views) - {"home"}, f"broken or missing shortcuts: {linked}"
assert helpers <= used, f"AC group helpers not shown: {helpers - used}"
assert "climate" in views, "missing climate detail view"
climate_view = views["climate"]
assert climate_view["type"] == "sections"

climate_cards = [
    card for section in climate_view["sections"] for card in section.get("cards", [])
]
basement_sensors = {
    "sensor.basement_wave_radon_radon",
    "sensor.basement_wave_radon_temperature",
    "sensor.basement_wave_radon_humidity",
}
current_entities = {
    card["entity"]
    for card in climate_cards
    if card.get("type") in {"gauge", "tile"} and "entity" in card
}
assert basement_sensors <= current_entities, (
    f"missing current-value cards: {basement_sensors - current_entities}"
)

graph_cards = [
    card
    for card in climate_cards
    if card.get("type") in {"history-graph", "statistics-graph"}
]
graph_entities = {
    entry["entity"] if isinstance(entry, dict) else entry
    for card in graph_cards
    for entry in card.get("entities", [])
}
assert basement_sensors <= graph_entities, (
    f"missing history/statistics graphs: {basement_sensors - graph_entities}"
)
for card in graph_cards:
    entities = {
        entry["entity"] if isinstance(entry, dict) else entry
        for entry in card.get("entities", [])
    }
    # Native graph cards share one Y-axis; do not mix °C and % in one card.
    assert not (
        "sensor.basement_wave_radon_temperature" in entities
        and "sensor.basement_wave_radon_humidity" in entities
    ), f"mixed units in graph card: {card.get('title')}"

radon_gauges = [
    card
    for card in climate_cards
    if card.get("type") == "gauge"
    and card.get("entity") == "sensor.basement_wave_radon_radon"
]
assert len(radon_gauges) == 1, "expected one radon gauge card"
radon_gauge = radon_gauges[0]
assert radon_gauge["min"] < radon_gauge["max"]
segment_starts = [seg["from"] for seg in radon_gauge["segments"]]
assert segment_starts == sorted(segment_starts)
assert segment_starts == [0, 100, 150, 200]
assert all("label" not in seg for seg in radon_gauge["segments"])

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

enforce, apply = groups["automation"]
enforced = next(t for t in enforce["triggers"] if t["trigger"] == "state")
assert set(enforced["entity_id"]) == climate_units
variables = next(a["variables"] for a in enforce["actions"] if "variables" in a)
applied = next(a["variables"] for a in apply["actions"] if "variables" in a)
assert set(variables["group_1"] + variables["group_2"]) == climate_units
assert not set(variables["group_1"]) & set(variables["group_2"])
for key in ("group_1", "group_2", "conflicting"):
    assert variables[key] == applied[key], f"automations disagree on {key}"

# Units that are off or unavailable are left alone.
units = [
    ("climate.bedroom_2_ac", "heat"),
    ("climate.masters_ac", "cool"),
    ("climate.office_ac", "off"),
    ("climate.family_ac", "unavailable"),
]
members = [entity for entity, _ in units]
assert render(variables["conflicting"], units, members=members, mode="cool") == str(
    ["climate.bedroom_2_ac"]
)

# These rooms are named after people: the card must not override the name set in
# Home Assistant, which keeps it out of this repository.
private_rooms = {
    node["entity"]: node
    for node in walk(dashboard)
    if isinstance(node, dict) and ".bedroom_" in str(node.get("entity", ""))
}
assert private_rooms, "no bedroom cards found"
assert not [e for e, card in private_rooms.items() if "name" in card]

# The panel firmware stores these ids, so every one it asks for must be provided.
panel = load(root / "packages" / "epaper_panel.yaml")
aliases = {
    s["default_entity_id"]: s for block in panel["template"] for s in block["sensor"]
}
requested = set(
    re.findall(
        r"entity_id: (sensor\.\S+)", Path(sys.argv[3]).read_text(encoding="utf-8")
    )
)
assert requested == set(aliases), (
    f"panel and package disagree: {requested ^ set(aliases)}"
)

sources = set()
for alias in aliases.values():
    templates = [alias["state"], *alias["attributes"].values()]
    ids = {i for t in templates for i in re.findall(r"climate\.\w+", t)}
    assert len(ids) == 1, f"{alias['name']} mixes sources: {ids}"
    assert set(alias["attributes"]) == {"current_temperature", "temperature"}
    sources |= ids
assert sources == climate_units, f"alias sources: {sources ^ climate_units}"
