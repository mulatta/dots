import json
import socket
import struct
import sys

HANGUP = 0x00
ID = 0x01
DTMF = 0x03
AUDIO = 0x10


def exactly(conn: socket.socket, size: int) -> bytes:
    data = b""
    while len(data) < size:
        part = conn.recv(size - len(data))
        if not part:
            raise EOFError
        data += part
    return data


def serve(conn: socket.socket, base: str) -> None:
    kind, size = struct.unpack(">BH", exactly(conn, 3))
    assert (kind, size) == (ID, 16), (kind, size)
    exactly(conn, size)
    kinds: set[int] = set()
    digits = ""
    with open(f"{base}.raw", "wb") as audio:
        try:
            while True:
                header = exactly(conn, 3)
                kind, size = struct.unpack(">BH", header)
                body = exactly(conn, size)
                if kind == HANGUP:
                    break
                if kind == DTMF:
                    digits += body.decode()
                elif kind >= AUDIO:
                    kinds.add(kind)
                    audio.write(body)
                    conn.sendall(header + body)
        except (EOFError, ConnectionError):
            pass
    with open(f"{base}.json", "w") as summary:
        json.dump({"kinds": sorted(kinds), "digits": digits}, summary)


def main() -> None:
    host, port, directory = sys.argv[1:]
    with socket.create_server((host, int(port))) as server:
        call = 0
        while True:
            conn, _ = server.accept()
            with conn:
                conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                try:
                    serve(conn, f"{directory}/{call + 1}")
                    call += 1
                except EOFError:
                    pass


main()
