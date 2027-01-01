"""A persistent wlr virtual pointer for driving clicks in a headless compositor.

Usage: virtual_pointer.py <width> <height>, then "move X Y" or "click" per stdin line.
The pointer lives as long as the process, so the seat keeps its pointer capability.
"""

import os
import socket
import struct
import sys
import time

DISPLAY, REGISTRY, CALLBACK, SEAT, MANAGER, POINTER = 1, 2, 3, 4, 5, 6
BTN_LEFT = 0x110


def string(value):
    data = value.encode() + b"\0"
    return struct.pack("I", len(data)) + data + b"\0" * (-len(data) % 4)


class Client:
    def __init__(self):
        path = os.path.join(
            os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]
        )
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.connect(path)
        self.buffer = b""

    def send(self, obj, opcode, payload=b""):
        header = struct.pack("II", obj, (8 + len(payload)) << 16 | opcode)
        self.sock.sendall(header + payload)

    def events(self):
        while True:
            while len(self.buffer) >= 8:
                obj, word = struct.unpack_from("II", self.buffer)
                size = word >> 16
                if len(self.buffer) < size:
                    break
                body, self.buffer = self.buffer[8:size], self.buffer[size:]
                yield obj, word & 0xFFFF, body
            chunk = self.sock.recv(4096)
            if not chunk:
                sys.exit("compositor closed the connection")
            self.buffer += chunk

    def connect(self):
        self.send(DISPLAY, 1, struct.pack("I", REGISTRY))
        self.send(DISPLAY, 0, struct.pack("I", CALLBACK))
        globals_ = {}
        for obj, opcode, body in self.events():
            if obj == CALLBACK:
                break
            if obj == REGISTRY and opcode == 0:
                name, length = struct.unpack_from("II", body)
                globals_[body[8 : 7 + length].decode()] = name
        for interface, obj in (
            ("wl_seat", SEAT),
            ("zwlr_virtual_pointer_manager_v1", MANAGER),
        ):
            payload = struct.pack("I", globals_[interface]) + string(interface)
            self.send(REGISTRY, 0, payload + struct.pack("II", 1, obj))
        self.send(MANAGER, 0, struct.pack("II", SEAT, POINTER))


def main():
    width, height = int(sys.argv[1]), int(sys.argv[2])
    client = Client()
    client.connect()

    def now():
        return int(time.monotonic() * 1000) & 0xFFFFFFFF

    for line in sys.stdin:
        command, *args = line.split()
        if command == "move":
            x, y = map(int, args)
            client.send(POINTER, 1, struct.pack("IIIII", now(), x, y, width, height))
            client.send(POINTER, 4)
        elif command == "click":
            for state in (1, 0):
                client.send(POINTER, 2, struct.pack("III", now(), BTN_LEFT, state))
                client.send(POINTER, 4)
                time.sleep(0.05)


if __name__ == "__main__":
    main()
