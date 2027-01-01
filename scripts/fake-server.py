#!/usr/bin/env python3
"""A VNC server with a test picture and no password, to try Wieldesk without a second computer.

    scripts/fake-server.py [PORT [WIDTHxHEIGHT]]     then: wieldesk --connect 127.0.0.1:PORT

With a size, the picture is a checkerboard of single pixels: any scaling turns it grey.

Serves one client at a time on the loopback interface, and prints every key it receives: do not type a real password into it.
"""
import socket
import struct
import sys

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 5999
WIDTH, HEIGHT = map(int, sys.argv[2].split("x")) if len(sys.argv) > 2 else (1280, 800)


def checkerboard():
    row = b"\xff\xff\xff\0\0\0\0\0" * (WIDTH // 2 + 1)
    return b"".join(row[4 * (y % 2):][:4 * WIDTH] for y in range(HEIGHT))


def picture():
    """Gradients, and a white frame at the very edge that shows whether anything is cut off."""
    rows = []
    for y in range(HEIGHT):
        row = bytearray()
        for x in range(WIDTH):
            edge = x < 4 or y < 4 or x >= WIDTH - 4 or y >= HEIGHT - 4
            row += b"\xff\xff\xff\0" if edge else bytes((x * 255 // WIDTH, y * 255 // HEIGHT, 64 * (x // 80 % 2), 0))
        rows.append(bytes(row))
    return b"".join(rows)


def serve(client, pixels):
    stream = client.makefile("rb")

    def read(layout):
        size = struct.calcsize(layout)
        data = stream.read(size)
        if len(data) < size:
            raise EOFError
        return struct.unpack(layout, data)

    client.sendall(b"RFB 003.008\n")
    read("12s")
    client.sendall(b"\x01\x01")
    read("B")
    client.sendall(struct.pack(">I", 0))
    read("B")
    name = b"fake server"
    client.sendall(struct.pack(">HHBBBBHHHBBB3xI", WIDTH, HEIGHT, 32, 24, 0, 1, 255, 255, 255, 16, 8, 0, len(name)) + name)
    sent = False
    while True:
        kind, = read("B")
        if kind == 0:
            read("19s")
        elif kind == 2:
            _, count = read(">BH")
            read(f"{4 * count}s")
        elif kind == 3:
            read("9s")
            if not sent:
                sent = True
                client.sendall(struct.pack(">BxHHHHHi", 0, 1, 0, 0, WIDTH, HEIGHT, 0) + pixels)
                print("screen sent", flush=True)
        elif kind == 4:
            down, symbol = read(">BxxI")
            print(f"key {symbol:#06x} {'down' if down else 'up'}", flush=True)
        elif kind == 5:
            buttons, x, y = read(">BHH")
            print(f"pointer {buttons:#04x} {x} {y}", flush=True)
        elif kind == 6:
            size, = read(">3xI")
            read(f"{size}s")
            print(f"clipboard, {size} bytes", flush=True)
        else:
            raise ValueError(f"message type {kind}")


def main():
    pixels = checkerboard() if len(sys.argv) > 2 else picture()
    with socket.create_server(("127.0.0.1", PORT)) as server:
        print(f"listening on {server.getsockname()[1]}", flush=True)
        while True:
            client, _ = server.accept()
            with client:
                try:
                    serve(client, pixels)
                except (EOFError, ConnectionError):
                    print("client left", flush=True)


main()
