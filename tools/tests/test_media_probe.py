import threading
import unittest
from http.client import HTTPConnection
from http.server import ThreadingHTTPServer

from tools.media_probe import FIXTURES, MediaHandler


class MediaProbeTests(unittest.TestCase):
    def setUp(self):
        server = ThreadingHTTPServer(("127.0.0.1", 0), MediaHandler)
        self.addCleanup(server.server_close)
        thread = threading.Thread(target=server.serve_forever, args=(0.01,))
        thread.start()
        self.addCleanup(thread.join)
        self.addCleanup(server.shutdown)
        self.connection = HTTPConnection(*server.server_address, timeout=2)
        self.addCleanup(self.connection.close)

    def request(self, path, status=200, **headers):
        self.connection.request("GET", path, headers=headers)
        response = self.connection.getresponse()
        self.assertEqual(response.status, status)
        return response.read(), response.headers

    def test_local_fixture_only(self):
        html, headers = self.request("/media-probe")
        self.assertIn(b"import('/media-probe.mjs')", html)
        self.assertIn("microphone=()", headers["Permissions-Policy"])
        self.assertIn("camera=()", headers["Permissions-Policy"])
        self.assertIn("encrypted-media=()", headers["Permissions-Policy"])
        self.assertIn("frame-ancestors 'none'", headers["Content-Security-Policy"])
        module, headers = self.request("/media-probe.mjs")
        self.assertIn(b"export function install()", module)
        self.assertEqual(headers.get_content_type(), "text/javascript")
        self.request("/media-probe", 404, Host="example.invalid")
        for path in ("/protected-media", "/protected-media.mp4", "/protected-audio.mp4", "/../media_probe.py", "/"):
            self.request(path, 404)

    def test_byte_ranges_match_local_fixtures(self):
        for path in ("native-media.mp4", "native-audio.aac"):
            data = (FIXTURES / path).read_bytes()
            self.assertEqual(self.request("/" + path)[0], data)
            part, headers = self.request("/" + path, 206, Range="bytes=30-99")
            self.assertEqual(part, data[30:100])
            self.assertEqual(headers["Content-Range"], f"bytes 30-99/{len(data)}")
            self.assertEqual(self.request("/" + path, 206, Range="bytes=30-")[0], data[30:])
            self.assertEqual(self.request("/" + path, 416, Range=f"bytes={len(data)}-")[0], b"")
