"""Aven-authored IPC peer. It opens no IP sockets and uses only dummy data."""

import array
import json
import os
import signal
import socket
import struct
import sys


def exact(stream, count):
    result = b""
    while len(result) < count:
        part = stream.recv(count - len(result))
        if not part:
            raise EOFError
        result += part
    return result


def read_frame(stream):
    count = struct.unpack("!I", exact(stream, 4))[0]
    assert 0 < count <= 65536
    return json.loads(exact(stream, count))


def frame(value):
    data = json.dumps(value).encode()
    return struct.pack("!I", len(data)) + data


def run():
    control = socket.socket(fileno=3)
    flows = socket.socket(fileno=4)
    setup = read_frame(control)
    assert set(setup) == {"version", "space", "generation", "vpn"}
    generation = setup["generation"]
    assert setup["version"] == 2 and generation > 0
    assert generation == 21 or sys.argv[1].startswith("coordinator")
    assert setup["vpn"] == {
        "gateway": "https://vpn.invalid",
        "protocol": "anyconnect",
        "disableUDP": False,
        "keepAlive": sys.argv[1] == "keep-alive",
    }
    assert "AVEN_VPN_SECRET_SENTINEL" not in os.environ
    if len(sys.argv) > 2:
        try:
            os.fstat(int(sys.argv[2]))
        except OSError:
            pass
        else:
            raise AssertionError("Unrelated browser descriptor was inherited")
    mode = sys.argv[1]
    if mode.startswith("coordinator-login"):
        login = {
            "kind": "authenticate",
            "id": 1,
            "generation": generation,
            "form": {
                "gateway": "https://vpn.invalid",
                "fields": [
                    {"name": "username", "label": "Username", "secret": False},
                    {"name": "password", "label": "Password", "secret": True},
                ],
            },
        }
        expected = {"username": "fixture-user", "password": "dummy-password"}
        if mode == "coordinator-login-mixed":
            login["form"]["fields"].append({"name": "otp", "label": "Verification code", "secret": True})
            expected["otp"] = "123456"
        control.sendall(frame(login))
        assert read_frame(control) == {"id": 1, "accepted": True, "values": expected}
        if mode == "coordinator-login-rejected":
            login["id"] = 2
            login["form"]["error"] = "Login rejected"
            control.sendall(frame(login))
            exact(control, 1)
            return
        if mode == "coordinator-login-otp":
            control.sendall(
                frame(
                    {
                        "kind": "authenticate",
                        "id": 2,
                        "generation": generation,
                        "form": {
                            "gateway": "https://vpn.invalid",
                            "fields": [
                                {"name": "otp", "label": "Verification code", "secret": True},
                            ],
                        },
                    }
                )
            )
            assert read_frame(control) == {"id": 2, "accepted": True, "values": {"otp": "123456"}}
    if mode == "ignore-termination":
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
    event = {"kind": "transport-ready", "generation": generation, "addresses": ["10.11.12.13", "fd00::1"]}
    if mode == "stale":
        event["generation"] += 1
    elif mode == "oversize":
        control.sendall(struct.pack("!I", 65537))
        exact(control, 1)
        return
    elif mode == "utf8":
        control.sendall(struct.pack("!I", 1) + b"\xff")
        exact(control, 1)
        return
    elif mode == "invalid-address":
        event["addresses"] = ["vpn.invalid"]
    elif mode == "authentication":
        control.sendall(
            frame(
                {
                    "kind": "authenticate",
                    "id": 1,
                    "generation": generation,
                    "form": {
                        "gateway": "https://vpn.invalid",
                        "fields": [{"name": "password", "label": "Password", "secret": True}],
                    },
                }
            )
        )
        assert read_frame(control) == {"id": 1, "accepted": True, "values": {"password": "dummy"}}
    data = frame(event)
    for part in (data[:1], data[1:3], data[3:8], data[8:]):
        control.sendall(part)
    if mode == "coordinator-ended":
        control.sendall(frame({"kind": "stopped", "generation": generation, "error": "fixture tunnel ended"}))
        exact(control, 1)
        return
    if mode == "ignore-termination":
        while True:
            signal.pause()
    if mode in {"stale", "invalid-address"}:
        exact(control, 1)
        return
    peers = []
    try:
        while True:
            marker, messages, flags, _ = flows.recvmsg(1, socket.CMSG_SPACE(4))
            if not marker:
                break
            assert marker == b"\x02" and flags == 0 and len(messages) == 1
            level, kind, raw = messages[0]
            assert (level, kind) == (socket.SOL_SOCKET, socket.SCM_RIGHTS)
            descriptors = array.array("i", raw)
            assert len(descriptors) == 1
            peer = socket.socket(fileno=descriptors[0])
            peers.append(peer)
            request = read_frame(flows)
            if request["operation"] == "resolve":
                aliases = request.pop("aliases", False)
                assert isinstance(aliases, bool)
                assert request == {
                    "version": 2,
                    "generation": generation,
                    "operation": "resolve",
                    "endpoint": "",
                    "host": "internal.invalid",
                }
                result = {"addresses": ["10.11.12.14", "fd00::14"]}
                if aliases:
                    result["aliases"] = ["internal.invalid", "alias.example"]
                peer.sendall(frame(result))
                peer.close()
                peers.remove(peer)
                continue
            assert request == {
                "version": 2,
                "generation": generation,
                "operation": "tcp",
                "endpoint": "192.0.2.1:443",
                "host": "",
            }
            peer.sendall(frame({"local": "10.11.12.13:12345"}) + b"fixture-data")
    finally:
        for peer in peers:
            peer.close()


if __name__ == "__main__":
    try:
        run()
    except (EOFError, BrokenPipeError):
        pass
