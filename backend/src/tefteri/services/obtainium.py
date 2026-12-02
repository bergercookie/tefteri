"""The Obtainium link that installs the Android app matching this server.

Obtainium is an Android app that installs and updates apps from their GitHub
releases. A link of the form ``obtainium://app/<json>`` adds an app to it. The
link made here points Obtainium at a page of this server, not at GitHub. The page always
names the APK of the version that the server runs now. Obtainium keeps the link, so the link is
the same after a server update, and the app follows the server.

A nightly build has no such page. Its link is pinned to its release title, so after an update
a new link is needed.
"""

import json
import re
from dataclasses import dataclass
from urllib.parse import quote

import segno

APP_ID = "dev.bergercookie.tefteri"
"""The Android application id of the app."""

_STABLE = re.compile(r"^\d+\.\d+\.\d+$")
# A nightly package version: 1.4.0.post3+a1b2c3d (see scripts/version.sh).
_NIGHTLY = re.compile(r"^(\d+\.\d+\.\d+)\.post(\d+)\+([0-9a-f]+)$")


@dataclass(frozen=True)
class AppRelease:
    """The release of the Android app that matches a server version."""

    version: str
    """The server version, as the server reports it."""
    title: str
    """The title of the GitHub release, which tells releases apart."""
    prerelease: bool
    """True for a nightly build."""
    page_url: str
    """The page of the release on GitHub, or of the releases when it is not known."""


def release_for(version: str, repo: str) -> AppRelease | None:
    """Find the release that holds the app of server ``version``.

    Returns ``None`` when the server is not a published build (for example a
    development checkout), because no release matches it then.
    """
    base = f"https://github.com/{repo}"
    if _STABLE.match(version):
        return AppRelease(version, f"v{version}", False, f"{base}/releases/tag/v{version}")
    nightly = _NIGHTLY.match(version)
    if nightly:
        stable, post, short = nightly.groups()
        image = f"{stable}.{short}.post{post}"
        return AppRelease(version, f"Nightly {image}", True, f"{base}/releases/tag/nightly-{image}")
    return None


DOWNLOAD_PATH = "/api/v1/android-app/download"
"""The public page of this server that links to the APK of the running version."""


def apk_url(release: AppRelease, repo: str) -> str | None:
    """The address of the APK in the GitHub release of a stable version, else ``None``."""
    if release.prerelease:
        return None
    return f"https://github.com/{repo}/releases/download/v{release.version}/tefteri-{release.version}.apk"


def download_page(release: AppRelease, repo: str) -> str | None:
    """The HTML page that Obtainium reads: one link to the APK of ``release``."""
    url = apk_url(release, repo)
    if url is None:
        return None
    name = url.rsplit("/", 1)[1]
    return (
        '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Tefteri</title></head>'
        f'<body><h1>Tefteri {release.version}</h1><a href="{url}">{name}</a></body></html>'
    )


def server_link(base_url: str) -> str:
    """Build the ``obtainium://`` link that adds the app from this server's own page.

    The link does not name a version, so it keeps working after a server update.
    """
    settings = {
        "apkFilterRegEx": r"\.apk$",
        "versionExtractionRegEx": r"tefteri-(\d+\.\d+\.\d+)\.apk",
        "matchGroupToUse": "$1",
        "autoApkFilterByArch": True,
        "trackOnly": False,
    }
    app = {
        "id": APP_ID,
        "url": base_url.rstrip("/") + DOWNLOAD_PATH,
        "author": "tefteri",
        "name": "Tefteri",
        "preferredApkIndex": 0,
        "additionalSettings": json.dumps(settings, separators=(",", ":")),
    }
    return "obtainium://app/" + quote(json.dumps(app, separators=(",", ":")), safe="")


def obtainium_link(release: AppRelease, repo: str) -> str:
    """Build the ``obtainium://`` link of a nightly build, pinned to ``release``."""
    owner = repo.split("/")[0]
    settings = {
        "includePrereleases": release.prerelease,
        # Must be true. With false, Obtainium looks at the newest release only and gives up with
        # "Could not find a suitable release" when its title is not the pinned one. Every push to
        # the main branch is a release, so the newest release is almost never the one of this
        # server. With true, Obtainium goes through the latest 100 releases and takes the newest
        # one whose title matches.
        "fallbackToOlderReleases": True,
        "filterReleaseTitlesByRegEx": "^" + re.escape(release.title).replace("\\ ", " ") + "$",
        "apkFilterRegEx": r"\.apk$",
        "autoApkFilterByArch": True,
        "trackOnly": False,
    }
    app = {
        "id": APP_ID,
        "url": f"https://github.com/{repo}",
        "author": owner,
        "name": "Tefteri",
        "preferredApkIndex": 0,
        "additionalSettings": json.dumps(settings, separators=(",", ":")),
    }
    return "obtainium://app/" + quote(json.dumps(app, separators=(",", ":")), safe="")


def qr_rows(text: str) -> list[str]:
    """Draw ``text`` as a QR code: one string of ``0`` and ``1`` per row, no quiet zone."""
    code = segno.make(text, error="m", micro=False)
    return ["".join("1" if cell else "0" for cell in row) for row in code.matrix]
