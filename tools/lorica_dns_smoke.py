"""Run only with the isolated, test-only lorica-dns.patch network service."""

import os
import sys
from collections import Counter
from unittest.mock import patch

import smoke


class AliasFixture(smoke.Fixture):
    hits = Counter()

    def do_GET(self):
        if not self.path.startswith("/phase7-"):
            return super().do_GET()
        self.hits[self.path] += 1
        if self.path == "/phase7-redirect":
            self.send_response(302)
            self.send_header("Location", "/phase7-final")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            return
        self.repair_page(b"ok")

    def repair_page(self, body):
        # Run alongside the normal storage checks in each disposable profile.
        if self.path == "/navigation-read" and self.headers.get("Host", "").startswith("cosmetic.aven.test:"):
            reduced = b"true" if self.server.lorica_mode == "aliases" else b"false"
            probe = b"""<script>
              (async () => {
                for (const item of ["shared", "hit", "redirect", "missing", "shared"]) {
                  let delivered;
                  try {
                    const response = await fetch("/phase7-" + item, {cache: "no-store"});
                    delivered = await response.text() === "ok";
                  } catch {
                    delivered = false;
                  }
                  if (delivered !== (!REDUCED || !["hit", "redirect"].includes(item))) {
                    document.title = "Unexpected delivery " + item;
                    return;
                  }
                }
            """.replace(b"REDUCED", reduced)
            body = body.replace(b"<script>", probe, 1).replace(b"</script>", b"})()</script>", 1)
        super().repair_page(body)


def main(app, version):
    mode = os.environ.get("AVEN_SMOKE_LORICA_ADVANCED")
    if mode not in {"control", "aliases"} or os.environ.get("AVEN_SMOKE_VM"):
        raise ValueError("Use local control or aliases mode with the isolated DNS fixture")
    AliasFixture.hits.clear()
    with patch.object(smoke, "Fixture", AliasFixture):
        result = smoke.run_cli([app, version, "--cosmetic-only", "--headless"])
    if result:
        return result
    hits = AliasFixture.hits
    count = hits["/phase7-hit"]
    if not count or hits["/phase7-missing"] != count or hits["/phase7-shared"] != 2 * count:
        raise RuntimeError("Missing synthetic alias responses")
    if hits["/phase7-redirect"] != count or hits["/phase7-final"] != (0 if mode == "aliases" else count):
        raise RuntimeError("Unexpected synthetic alias redirect count")
    print(mode, dict(hits))
    return 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
