#!/usr/bin/env python3
"""A tiny Hotline tracker for local testing (HTRK, port 5498).

Lists a fixed set of servers, sent in two batches so the client's batch handling is
exercised. Only for a local network; it registers nothing anywhere.

    python3 -I test-tracker.py [bind-address] [port]
"""
import socket, struct, sys, threading

def servers(here):
    """The listed servers; most point at the address the tracker listens on."""
    return [
        (here, 5500, 1, "Local Test Server", "mobius on this Mac"),
        ("127.0.0.1", 5600, 0, "Nobody Home", "nothing listens here"),
        (here, 5700, 12, "Caf\x8e Retro", "Mac Roman name: Café (0x8E)"),
        (here, 5800, 3, "Long Description Server",
         "A description long enough to need truncating in a narrow column of the server list"),
    ]

def record(ip, port, users, name, desc):
    n = name.encode("latin-1")             # already Mac Roman bytes where it matters
    d = desc.encode("mac_roman", "replace")
    return (socket.inet_aton(ip) + struct.pack(">HHH", port, users, 0)
            + bytes([len(n)]) + n + bytes([len(d)]) + d)

def batch(recs, total):
    body = b"".join(recs)
    # type 1, data size (counts the 4 bytes after it), total servers, servers in this batch
    return struct.pack(">HHHH", 1, len(body) + 4, total, len(recs)) + body

def serve(conn, here):
    with conn:
        hello = conn.recv(6)
        if hello[:4] != b"HTRK":
            return
        conn.sendall(b"HTRK\x00\x01")
        recs = [record(*s) for s in servers(here)]
        conn.sendall(batch(recs[:2], len(recs)))
        conn.sendall(batch(recs[2:], len(recs)))

def main():
    host = sys.argv[1] if len(sys.argv) > 1 else "127.0.0.1"
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 5498
    s = socket.socket()
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind((host, port))
    s.listen(5)
    print("tracker on %s:%d" % (host, port), flush=True)
    while True:
        c, a = s.accept()
        print("client", a, flush=True)
        threading.Thread(target=serve, args=(c, host), daemon=True).start()

main()
