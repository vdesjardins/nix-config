"""List live layer-shell surfaces from a client's WAYLAND_DEBUG trace.

Prints "<output> <layer> <width> <height> <exclusive-zone>" per surface.
"""

import re
import sys

LAYERS = ["background", "bottom", "top", "overlay"]
OUTPUT_NAME = re.compile(r'wl_output[#@](\d+)\.name\("([^"]+)"\)')
CREATE = re.compile(
    r"get_layer_surface\(new id zwlr_layer_surface_v1[#@](\d+), [^,]+, "
    r'(?:wl_output[#@](\d+)|nil), (\d+), "([^"]*)"\)'
)
# Requests, plus the compositor's `closed` event.
MESSAGE = re.compile(
    r"zwlr_layer_surface_v1[#@](\d+)\."
    r"(set_size|set_exclusive_zone|set_layer|destroy|closed)\(([^)]*)\)"
)


def surfaces(lines, namespace):
    outputs = {}
    live = {}
    for line in lines:
        if match := OUTPUT_NAME.search(line):
            outputs[match[1]] = match[2]
        elif match := CREATE.search(line):
            live[match[1]] = {
                "output": outputs.get(match[2], "-"),
                "layer": LAYERS[int(match[3])],
                "namespace": match[4],
                "size": ("0", "0"),
                "zone": "0",
            }
        elif match := MESSAGE.search(line):
            surface = live.get(match[1])
            if surface is None:
                continue
            if match[2] in ("destroy", "closed"):
                del live[match[1]]
            elif match[2] == "set_layer":
                surface["layer"] = LAYERS[int(match[3])]
            elif match[2] == "set_size":
                surface["size"] = tuple(part.strip() for part in match[3].split(","))
            else:
                surface["zone"] = match[3].strip()
    return [s for s in live.values() if s["namespace"] == namespace]


if __name__ == "__main__":
    with open(sys.argv[1], errors="replace") as trace:
        for found in surfaces(trace, sys.argv[2]):
            print(found["output"], found["layer"], *found["size"], found["zone"])
