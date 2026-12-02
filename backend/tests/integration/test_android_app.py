"""The Obtainium link for the Android app of this server's version."""

import json
from unittest.mock import patch
from urllib.parse import unquote

from httpx import AsyncClient

from tefteri.services.obtainium import (
    DOWNLOAD_PATH,
    download_page,
    obtainium_link,
    qr_rows,
    release_for,
    server_link,
)
from tests.conftest import V1

REPO = "bergercookie/tefteri"


def _payload(link: str) -> dict[str, object]:
    assert link.startswith("obtainium://app/")
    body: dict[str, object] = json.loads(unquote(link.removeprefix("obtainium://app/")))
    return body


def test_a_stable_server_points_at_its_tagged_release() -> None:
    release = release_for("1.5.0", REPO)
    assert release is not None and not release.prerelease
    assert release.page_url == f"https://github.com/{REPO}/releases/tag/v1.5.0"
    app = _payload(obtainium_link(release, REPO))
    assert app["id"] == "dev.bergercookie.tefteri"
    assert app["url"] == f"https://github.com/{REPO}" and app["author"] == "bergercookie"
    settings = json.loads(str(app["additionalSettings"]))
    assert settings["filterReleaseTitlesByRegEx"] == r"^v1\.5\.0$"
    assert settings["includePrereleases"] is False
    # Obtainium looks at the newest release only unless this is true, and the newest release is
    # rarely the release of this server (see services/obtainium.py).
    assert settings["fallbackToOlderReleases"] is True


def _obtainium_picks(link: str, releases: list[dict[str, object]]) -> str | None:
    """The release that Obtainium installs from ``releases`` (newest first), for ``link``.

    This follows ``_selectGitHubTargetRelease`` of Obtainium's GitHub source: it skips
    prereleases (unless they are included), applies the title filter, and with
    ``fallbackToOlderReleases`` off it stops at the newest release that it did not skip.
    """
    import re

    settings = json.loads(str(_payload(link)["additionalSettings"]))
    skipped = 0
    for i, release in enumerate(releases):
        if not settings["fallbackToOlderReleases"] and i > skipped:
            break
        if release["prerelease"] and not settings["includePrereleases"]:
            skipped += 1
            continue
        if not re.search(settings["filterReleaseTitlesByRegEx"], str(release["name"]).strip()):
            continue
        return str(release["name"])
    return None


def test_obtainium_finds_the_release_of_a_server_that_is_not_the_newest() -> None:
    # Every push to the main branch is a release, so the server is often behind the newest one.
    releases = [{"name": f"v1.5.{n}", "prerelease": False} for n in (9, 8, 7, 6, 5, 4, 3, 2, 1, 0)]
    for behind in ("1.5.9", "1.5.6", "1.5.0"):
        release = release_for(behind, REPO)
        assert release is not None
        assert _obtainium_picks(obtainium_link(release, REPO), releases) == f"v{behind}"


def test_a_nightly_server_is_found_among_the_stable_releases() -> None:
    releases = [
        {"name": "v1.5.1", "prerelease": False},
        {"name": "Nightly 1.4.0.a1b2c3d.post3", "prerelease": True},
        {"name": "v1.4.0", "prerelease": False},
    ]
    release = release_for("1.4.0.post3+a1b2c3d", REPO)
    assert release is not None
    assert _obtainium_picks(obtainium_link(release, REPO), releases) == (
        "Nightly 1.4.0.a1b2c3d.post3"
    )


def test_a_nightly_server_points_at_its_nightly_release() -> None:
    release = release_for("1.4.0.post3+a1b2c3d", REPO)
    assert release is not None and release.prerelease
    assert release.title == "Nightly 1.4.0.a1b2c3d.post3"
    assert release.page_url.endswith("/releases/tag/nightly-1.4.0.a1b2c3d.post3")
    settings = json.loads(str(_payload(obtainium_link(release, REPO))["additionalSettings"]))
    assert settings["includePrereleases"] is True
    assert settings["filterReleaseTitlesByRegEx"] == r"^Nightly 1\.4\.0\.a1b2c3d\.post3$"


def test_a_development_build_has_no_release() -> None:
    assert release_for("unknown", REPO) is None
    assert release_for("0.1.0.dev0", REPO) is None


def test_the_qr_code_is_a_square_of_zeros_and_ones() -> None:
    rows = qr_rows("obtainium://app/x")
    assert len(rows) > 20 and all(len(r) == len(rows) for r in rows)
    assert set("".join(rows)) == {"0", "1"}


async def test_the_endpoint_gives_the_link_for_the_running_version(api: AsyncClient) -> None:
    with patch("tefteri.api.routers.android_app.version", return_value="1.5.0"):
        body = (await api.get(f"{V1}/me/android-app")).json()
    assert body["available"] is True and body["version"] == "1.5.0"
    assert body["obtainium_link"].startswith("obtainium://app/")
    assert body["release_url"].endswith("/releases/tag/v1.5.0")
    assert len(body["qr"]) > 20


async def test_the_endpoint_says_so_when_the_server_is_not_a_release(api: AsyncClient) -> None:
    with patch("tefteri.api.routers.android_app.version", return_value="0.1.0.dev1"):
        body = (await api.get(f"{V1}/me/android-app")).json()
    assert body["available"] is False and body["obtainium_link"] is None and body["qr"] == []


async def test_the_endpoint_needs_a_login(api: AsyncClient) -> None:
    anon = AsyncClient(transport=api._transport, base_url="http://test")  # noqa: SLF001
    assert (await anon.get(f"{V1}/me/android-app")).status_code == 401


def test_the_server_link_names_no_version() -> None:
    old = _payload(server_link("https://tefteri.example"))
    assert old["url"] == "https://tefteri.example" + DOWNLOAD_PATH
    # The same address is built for every server version: a server update changes nothing in it.
    assert server_link("https://tefteri.example/") == server_link("https://tefteri.example")
    settings = json.loads(str(old["additionalSettings"]))
    assert "filterReleaseTitlesByRegEx" not in settings


def test_the_page_names_the_apk_of_the_running_version() -> None:
    import re

    for running in ("1.5.0", "1.5.1"):
        release = release_for(running, REPO)
        assert release is not None
        page = download_page(release, REPO)
        assert page is not None
        assert (
            f'href="https://github.com/{REPO}/releases/download/v{running}/tefteri-{running}.apk"'
            in page
        )
        # What Obtainium reads from the link: the version that it compares with the installed one.
        regex = json.loads(str(_payload(server_link("https://x"))["additionalSettings"]))
        match = re.search(regex["versionExtractionRegEx"], page)
        assert match is not None and match.group(1) == running


def test_a_nightly_build_has_no_page() -> None:
    release = release_for("1.4.0.post3+a1b2c3d", REPO)
    assert release is not None and download_page(release, REPO) is None


async def test_the_page_is_public_and_follows_the_server_version(api: AsyncClient) -> None:
    anon = AsyncClient(transport=api._transport, base_url="http://test")  # noqa: SLF001
    bodies = []
    for running in ("1.5.0", "1.5.1"):
        with patch("tefteri.api.routers.android_app.version", return_value=running):
            response = await anon.get(f"{V1}/android-app/download")
        assert response.status_code == 200
        bodies.append(response.text)
    assert "tefteri-1.5.0.apk" in bodies[0] and "tefteri-1.5.1.apk" in bodies[1]


async def test_the_link_stays_the_same_when_the_server_updates(api: AsyncClient) -> None:
    links = []
    for running in ("1.5.0", "1.5.1"):
        with patch("tefteri.api.routers.android_app.version", return_value=running):
            links.append((await api.get(f"{V1}/me/android-app")).json()["obtainium_link"])
    assert links[0] == links[1]
    assert str(_payload(links[0])["url"]).endswith(DOWNLOAD_PATH)


async def test_the_page_says_so_when_the_server_is_not_a_release(api: AsyncClient) -> None:
    with patch("tefteri.api.routers.android_app.version", return_value="0.1.0.dev1"):
        assert (await api.get(f"{V1}/android-app/download")).status_code == 404
