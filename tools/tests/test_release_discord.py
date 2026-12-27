import json
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import release_discord as discord

WEBHOOK = "https://discord.com/api/webhooks/123456789012345678/test-token"


def published(**changes):
    release = dict(tag_name="macos/v1.2.3", draft=False, prerelease=False)
    release.update(changes)
    return {"action": "published", "repository": {"full_name": "quiddance/aven", "private": False}, "release": release}


class ReleaseDiscordTests(unittest.TestCase):
    def test_public_links_only(self):
        installer = {"name": "Aven-1.2.3-macos-arm64.dmg", "state": "uploaded"}
        event = published(name="@everyone", body="@here", html_url="https://example.org", assets=[installer])
        payload = discord.announcement(event)
        self.assertEqual(payload["allowed_mentions"], {"parse": []})
        self.assertNotIn("@", json.dumps(payload))
        embed = payload["embeds"][0]
        self.assertEqual(embed["title"], "Aven Stable 1.2.3 for macOS")
        self.assertEqual(embed["url"], "https://github.com/quiddance/aven/releases/tag/macos/v1.2.3")
        self.assertIn(
            "https://github.com/quiddance/aven/releases/download/macos/v1.2.3/Aven-1.2.3-macos-arm64.dmg",
            embed["description"],
        )
        installer["state"] = "started"
        self.assertNotIn("Download", discord.announcement(event)["embeds"][0]["description"])

    def test_nightly_uses_its_own_release_and_installer(self):
        event = published(
            tag_name="macos-nightly/v2027.1.2",
            prerelease=True,
            assets=[{"name": "Aven-2027.1.2-macos-arm64.dmg", "state": "uploaded"}],
        )
        payload = discord.announcement(event)
        self.assertEqual(payload["allowed_mentions"], {"parse": []})
        embed = payload["embeds"][0]
        self.assertEqual(embed["title"], "Aven Nightly 2027.1.2 for macOS")
        self.assertEqual(embed["url"], "https://github.com/quiddance/aven/releases/tag/macos-nightly/v2027.1.2")
        self.assertIn(
            "https://github.com/quiddance/aven/releases/download/macos-nightly/v2027.1.2/Aven-2027.1.2-macos-arm64.dmg",
            embed["description"],
        )

    def test_skip_unrelated_or_unpublished_releases(self):
        for event in (
            published() | {"action": "edited"},
            published() | {"repository": dict(full_name="quiddance/aven", private=True)},
            published() | {"repository": dict(full_name="other/aven", private=False)},
            published(draft=True),
            published(prerelease=True),
            published(tag_name="macos-nightly/v2026.12.26", prerelease=True, draft=True),
            published(tag_name="macos-nightly/v2026.2.29", prerelease=True),
            published(tag_name="macos-nightly/v1.2.3", prerelease=True),
            published(tag_name="macos-nightly/v2026.12.26-rc1", prerelease=True),
            published(tag_name="macos-nightly/v2026.12.26"),
            published(tag_name="macos/v1.2.3-rc1"),
            published(tag_name="macos/v1.2.3/@everyone"),
        ):
            with self.subTest(event=event):
                self.assertIsNone(discord.announcement(event))

    @patch("release_discord.HTTPSConnection")
    def test_wait_for_confirmation(self, connect):
        connection = connect.return_value
        connection.getresponse.return_value.status = 200
        payload = discord.announcement(published())
        discord.send(WEBHOOK, payload)
        connect.assert_called_once_with("discord.com", timeout=15)
        method, path, data, headers = connection.request.call_args.args
        self.assertEqual(method, "POST")
        self.assertEqual(path, "/api/webhooks/123456789012345678/test-token?wait=true")
        self.assertEqual(json.loads(data), payload)
        self.assertEqual(headers["Content-Type"], "application/json")
        connection.close.assert_called_once()

    @patch("release_discord.HTTPSConnection")
    def test_fail_closed_without_echoing_webhook_or_retrying(self, connect):
        for invalid in ("", WEBHOOK.replace("discord.com", "example.org"), WEBHOOK + "?wait=false"):
            with self.assertRaisesRegex(SystemExit, "^Missing or invalid DISCORD_WEBHOOK_URL$"):
                discord.send(invalid, {})
        connect.assert_not_called()
        connection = connect.return_value
        connection.getresponse.return_value.status = 429
        with self.assertRaisesRegex(SystemExit, "HTTP 429"):
            discord.send(WEBHOOK, {})
        connection.request.assert_called_once()
        connection.request.side_effect = TimeoutError(WEBHOOK)
        with self.assertRaises(SystemExit) as error:
            discord.send(WEBHOOK, {})
        self.assertNotIn(WEBHOOK, str(error.exception))
