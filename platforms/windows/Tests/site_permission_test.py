"""Run the shared document policy and Windows permission callbacks with non-window peers."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main(source: Path | None = None) -> None:
    source = source or ROOT / "platforms/windows/chromium/site_permission.h"
    text = source.read_text()
    shared = (ROOT / "platforms/desktop/chromium/site_permission_documents.h").read_text()
    owner = (source.parent / "window.cc").read_text()
    patch = (ROOT / "platforms/desktop/chromium/site_permission_documents.patch").read_text()
    additions = "\n".join(line[1:] for line in patch.splitlines() if line.startswith("+"))
    with tempfile.TemporaryDirectory(prefix="aven-site-permission-") as directory:
        path = Path(directory)
        (path / "request.inc").write_text(
            "\n".join(
                body(additions, signature)
                for signature in [
                    "void BindAvenDocument(",
                    "content::RenderFrameHost* AvenDocument(",
                    "base::WeakPtr<PermissionRequest> GetAvenWeakPtr()",
                ]
            )
        )
        (path / "cancel.inc").write_text(body(additions, "void PermissionRequestManager::CancelStaleAvenPrompt("))
        (path / "attach.inc").write_text(body(additions, "if (aven_owner_)"))
        (path / "duplicate.inc").write_text(body(additions, "if (aven_owner_ &&"))
        group = additions[additions.index("if ((aven_owner_ &&") :]
        (path / "group.inc").write_text(group[: group.index("{")] + "return false;")
        start = owner.index("SitePermissionDocuments::SitePermissionDocuments(")
        end = owner.index("uint64_t NextSitePermissionToken()", start)
        (path / "documents.inc").write_text(body(shared, "class SitePermissionDocuments") + ";\n" + owner[start:end])
        (path / "prompt.inc").write_text(
            "\n".join(
                body(text, signature)
                for signature in [
                    "bool OwnsRequests() const",
                    "bool Current() const",
                    "GURL RequestingOrigin() const",
                    "bool AllowsOnce() const",
                    "bool CanDecide() const",
                    "void Shown()",
                    "void Respond(int decision)",
                ]
            )
            + "\n"
            + body(text[text.index("class SitePermissionPrompt :") :], "void Refresh()")
        )
        (path / "owner.inc").write_text(
            body(owner, "base::WeakPtr<SitePermissionPrompt> CurrentSitePermission(")
            + "\n"
            + body(owner, "void RunSitePermission(")
        )
        subprocess.run(
            [
                "clang++",
                "-std=c++20",
                "-fsanitize=address,undefined",
                "-I",
                directory,
                str(Path(__file__).with_suffix(".cc")),
                "-o",
                str(path / "test"),
            ],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Site permission document, expiry, visibility, single decision and window ownership guards passed")


if __name__ == "__main__":
    main()
