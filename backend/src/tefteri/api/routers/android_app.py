"""The link and QR code that install the Android app of this server's version in Obtainium."""

from importlib.metadata import PackageNotFoundError, version

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import HTMLResponse
from pydantic import BaseModel

from tefteri.api.deps import SessionUser
from tefteri.services.obtainium import (
    download_page,
    obtainium_link,
    qr_rows,
    release_for,
    server_link,
)

router = APIRouter(tags=["android-app"])


class AndroidAppOut(BaseModel):
    """How to install the Android app that matches this server."""

    version: str
    """The version of the server."""
    available: bool
    """False when the server is not a published build, so there is no release to point at."""
    release_url: str | None
    """The GitHub page of the release that holds the app."""
    obtainium_link: str | None
    """Opening it on the phone adds the app to Obtainium."""
    qr: list[str]
    """The QR code of ``obtainium_link``: one string of ``0``/``1`` per row; empty when n/a."""


@router.get("/me/android-app")
async def android_app(request: Request, user: SessionUser) -> AndroidAppOut:
    """Return the Obtainium link for the release that matches the server version."""
    del user  # any signed-in user may read it; the releases are public
    try:
        current = version("tefteri")
    except PackageNotFoundError:
        current = "unknown"
    repo = request.app.state.settings.release_repo
    release = release_for(current, repo)
    if release is None:
        return AndroidAppOut(
            version=current, available=False, release_url=None, obtainium_link=None, qr=[]
        )
    if release.prerelease:
        link = obtainium_link(release, repo)
    else:
        settings = request.app.state.settings
        link = server_link(settings.public_url or str(request.base_url))
    return AndroidAppOut(
        version=current,
        available=True,
        release_url=release.page_url,
        obtainium_link=link,
        qr=qr_rows(link),
    )


@router.get("/android-app/download", response_class=HTMLResponse)
async def android_app_download(request: Request) -> HTMLResponse:
    """A page with one link to the APK of the version that this server runs now.

    It is public, because Obtainium sends no login. Obtainium keeps the address of this page, so
    the address stays the same after a server update while the link on the page changes.
    """
    try:
        current = version("tefteri")
    except PackageNotFoundError:
        current = "unknown"
    release = release_for(current, request.app.state.settings.release_repo)
    page = download_page(release, request.app.state.settings.release_repo) if release else None
    if page is None:
        raise HTTPException(status_code=404, detail="This server is not a published release.")
    return HTMLResponse(page)
