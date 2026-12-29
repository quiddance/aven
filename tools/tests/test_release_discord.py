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
    def test_channel_tags(self):
        for channel, version in (("stable", "1.2.3"), ("nightly", "2026.12.30")):
            tag = f"{channel}/v{version}"
            asset = {"name": f"Aven-{version}-macos-arm64.dmg", "state": "uploaded"}
            event = published(tag_name=tag, prerelease=channel == "nightly", assets=[asset])
            embed = discord.announcement(event)["embeds"][0]
            self.assertTrue(embed["url"].endswith("/tag/" + tag))
            self.assertIn(f"/download/{tag}/", embed["description"])
            event["release"]["prerelease"] = channel != "nightly"
            self.assertIsNone(discord.announcement(event))

    def test_public_links_only(self):
        installer = {"name": "Aven-1.2.3-macos-arm64.dmg", "state": "uploaded"}
        event = published(name="@everyone", body="@here", html_url="https://example.org", assets=[installer])
        payload = discord.announcement(event)
        self.assertEqual(payload["allowed_mentions"], {"parse": []})
        self.assertNotIn("@", json.dumps(payload))
        embed = payload["embeds"][0]
        self.assertEqual(embed["title"], "Aven Stable 1.2.3")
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
        self.assertEqual(embed["title"], "Aven Nightly 2027.1.2")
        self.assertEqual(embed["url"], "https://github.com/quiddance/aven/releases/tag/macos-nightly/v2027.1.2")
        self.assertIn(
            "https://github.com/quiddance/aven/releases/download/macos-nightly/v2027.1.2/Aven-2027.1.2-macos-arm64.dmg",
            embed["description"],
        )

    def test_discover_downloads_on_both_channels(self):
        for version, tag, nightly in (("2026.12.29", "macos-nightly/v", True), ("1.2.3", "macos/v", False)):
            with self.subTest(version=version):
                tag += version
                base = f"https://github.com/quiddance/aven/releases/download/{tag}/Aven-{version}-"
                mac = dict(name=f"Aven-{version}-macos-arm64.dmg", state="uploaded")
                win = dict(name=f"Aven-{version}-windows-x64-unsigned.zip", state="uploaded")
                event = published(tag_name=tag, prerelease=nightly, assets=[win, mac, win])
                notes = f"[Release notes](https://github.com/quiddance/aven/releases/tag/{tag})"
                mac_link = f"[Download for Mac (Apple silicon)]({base}macos-arm64.dmg)"
                win_link = f"[Download for Windows x64 (unsigned ZIP)]({base}windows-x64-unsigned.zip)"
                self.assertEqual(
                    discord.announcement(event)["embeds"][0]["description"], "\n".join([mac_link, win_link, notes])
                )
                mac["state"] = "started"
                self.assertEqual(discord.announcement(event)["embeds"][0]["description"], win_link + "\n" + notes)

    def test_windows_installer_and_sources(self):
        assets = [
            dict(name="Aven-2026.12.30-windows-x64-" + name, state="uploaded")
            for name in ("unsigned.exe", "sources.zip")
        ]
        event = published(tag_name="nightly/v2026.12.30", prerelease=True, assets=assets)
        embed = discord.announcement(event)["embeds"][0]
        self.assertIn("Windows x64 (unsigned EXE installer)", embed["description"])
        self.assertIn("/nightly/v2026.12.30/Aven-2026.12.30-windows-x64-unsigned.exe", embed["description"])
        self.assertNotIn(".zip", embed["description"])

    def test_new_architectures_and_formats_come_from_assets(self):
        assets = [
            dict(name="Aven-1.2.3-" + suffix, state="uploaded")
            for suffix in ("windows-arm64.msi", "macos-x64.dmg", "linux-x64.AppImage")
        ]
        description = discord.announcement(published(assets=assets))["embeds"][0]["description"]
        for label in ("Windows arm64 (MSI)", "Mac (Intel)", "Linux x64 (AppImage)"):
            self.assertIn(label, description)
        self.assertNotIn("Apple silicon", description)
        self.assertNotIn("unsigned", description)

    def test_ignore_auxiliary_files_wrong_versions_and_untrusted_text(self):
        names = [
            "Aven-1.2.3-macos-arm64.zip",
            "Aven-1.2.3-windows-x64.dmg",
            "SHA256SUMS",
            "Aven-1.2.3-macos-arm64.tar.gz",
            "Aven-1.2.3-macos-arm64-sources.zip",
            "Aven-1.2.3-windows-x64-sources.zip",
            "Aven-1.2.3-windows-x64-symbols.zip",
            "Aven-1.2.30-windows-x64.exe",
            "Aven-1.2.3-windows-x64.exe.sha256",
            "Aven-1.2.3-windows-x64.zip) [@everyone](https://example.org)",
            "Aven-1.2.3-tools-x64.zip",
            "windows-x64-unsigned.zip",
            None,
        ]
        assets = [dict(name=name, state="uploaded") for name in names]
        event = published(assets=assets)
        description = discord.announcement(event)["embeds"][0]["description"]
        self.assertEqual(description, "[Release notes](https://github.com/quiddance/aven/releases/tag/macos/v1.2.3)")
        assets.append(
            dict(
                name="Aven-1.2.3-windows-x64.exe",
                label="@here",
                state="uploaded",
                browser_download_url="https://example.org",
            )
        )
        payload = json.dumps(discord.announcement(event))
        self.assertIn("github.com/quiddance/aven/releases/download/macos/v1.2.3/Aven-1.2.3-windows-x64.exe", payload)
        self.assertNotIn("example.org", payload)
        self.assertNotIn("@here", payload)

    def test_many_packages_link_to_release_without_truncating_markdown(self):
        assets = [
            dict(name=f"Aven-1.2.3-windows-{arch}{suffix}.{extension}", state="uploaded")
            for arch in ("arm64", "x64", "x86", "amd64", "aarch64")
            for suffix in ("", "-unsigned")
            for extension in ("zip", "exe", "msi", "msix")
        ]
        embed = discord.announcement(published(assets=assets))["embeds"][0]
        self.assertEqual(embed["description"], f"[Downloads and release notes]({embed['url']})")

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
