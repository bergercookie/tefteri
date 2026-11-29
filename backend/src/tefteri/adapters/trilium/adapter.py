"""Trilium Next note adapter (ETAPI, token auth)."""

from datetime import date
from typing import Any, cast

import httpx

from tefteri.adapters.http import request
from tefteri.adapters.trilium.markdown import markdown_to_html
from tefteri.domain.entities import (
    ConnectionHealth,
    Container,
    NoteDraft,
    NotePatch,
    RemoteNote,
)
from tefteri.domain.enums import Capability, ConnectionStatus
from tefteri.domain.errors import AuthExpired, BackendError, BackendUnavailable, RemoteConflict


def clean_base_url(address: str) -> str:
    """Return the address of the Trilium server from what a person pasted.

    People paste the address of the page they have open (with ``#root/abc`` at the end), the
    address of the API (with ``/etapi``) or an address with a trailing slash. All of these give
    the server address, which is what the adapter needs: ``https://host`` or ``http://host:8080/sub``.
    """
    base = address.strip().split("#", 1)[0].split("?", 1)[0].rstrip("/")
    if base.endswith("/etapi"):
        base = base[: -len("/etapi")].rstrip("/")
    return base


def _is_markdown_note(meta: dict[str, Any]) -> bool:
    """True for a Markdown note of Trilium: a code note with the Markdown type."""
    return str(meta.get("mime", "")).lower() in ("text/x-markdown", "text/markdown")


def is_system_note(note_id: str) -> bool:
    """Trilium's own notes (hidden subtree, launchers, options) have ids that start with ``_``."""
    return note_id.startswith("_")


class TriliumNoteBackend:
    """``NoteBackend`` for Trilium Next. A subtree below a note is a container."""

    def __init__(
        self, client: httpx.AsyncClient, base_url: str, token: str, root_note_id: str = "root"
    ) -> None:
        """Use ``client`` against ``base_url`` with an ETAPI ``token``."""
        self._client = client
        self._site = clean_base_url(base_url)
        self._base = self._site + "/etapi"
        self._headers = {"Authorization": token}
        self._root = root_note_id

    def capabilities(self) -> set[Capability]:
        """Trilium supports appending to a note's content."""
        return {Capability.NOTE_APPEND}

    async def _call(self, method: str, path: str, **kwargs: Any) -> Any:
        headers = {**self._headers, **kwargs.pop("headers", {})}
        response = await request(self._client, method, self._base + path, headers=headers, **kwargs)
        if response.headers.get("content-type", "").startswith("application/json"):
            return response.json()
        return response.text

    async def _note(self, meta: dict[str, Any], day: date | None = None) -> RemoteNote:
        body = await self._call("GET", f"/notes/{meta['noteId']}/content")
        return RemoteNote(
            remote_id=meta["noteId"],
            title=meta["title"],
            body=body,
            version=meta.get("utcDateModified", ""),
            note_date=day,
        )

    async def list_containers(self) -> list[Container]:
        """List the children of the configured root note."""
        root = await self._call("GET", f"/notes/{self._root}")
        containers = [Container(self._root, root["title"])]
        for child_id in root.get("childNoteIds", []):
            # Not the hidden subtree and the other system notes: they hold thousands of notes
            # that are not the user's.
            if is_system_note(child_id):
                continue
            child = await self._call("GET", f"/notes/{child_id}")
            containers.append(Container(child["noteId"], child["title"]))
        return containers

    async def check_connection(self) -> ConnectionHealth:
        """Check the address and the token by reading the app info and the root note."""
        try:
            await self._call("GET", "/app-info")
            await self._call("GET", f"/notes/{self._root}")
        except AuthExpired as exc:
            return ConnectionHealth(
                ConnectionStatus.NEEDS_ATTENTION,
                "auth_expired",
                f"{exc}. Check the ETAPI token: create a new one in Trilium under Options, ETAPI.",
            )
        except BackendUnavailable as exc:
            return ConnectionHealth(ConnectionStatus.ERROR, "unreachable", str(exc))
        except BackendError as exc:
            # For example 404: the address is that of another server, or the root note is
            # not there.
            return ConnectionHealth(
                ConnectionStatus.ERROR,
                "error",
                f"{exc}. Check the address and the root note.",
            )
        return ConnectionHealth(ConnectionStatus.OK)

    async def get_note(self, remote_id: str) -> RemoteNote:
        """Fetch one note with its content."""
        return await self._note(await self._call("GET", f"/notes/{remote_id}"))

    async def _child_by_title(self, parent_id: str, title: str) -> dict[str, Any] | None:
        """Return the child of ``parent_id`` whose title is ``title``, ignoring case."""
        parent = await self._call("GET", f"/notes/{parent_id}")
        for child_id in parent.get("childNoteIds", []):
            if is_system_note(child_id):
                continue
            child = await self._call("GET", f"/notes/{child_id}")
            if str(child.get("title", "")).casefold() == title.casefold():
                return cast(dict[str, Any], child)
        return None

    def note_url(self, remote_id: str) -> str | None:
        """Return the address that opens the note in the Trilium web app."""
        return f"{self._site}/#root/{remote_id}"

    async def get_note_by_path(self, path: str) -> RemoteNote:
        """Fetch the note at a path of titles below the root note.

        A plain note id and the ``#root/<note id>`` part of a Trilium address also work.
        """
        raw = path.strip()
        if not raw:
            raise BackendError("no note path given")
        if "#" in raw:
            fragment = raw.rsplit("#", 1)[1].strip("/")
            parts = [part for part in fragment.split("/") if part]
            if parts and (parts[0] in ("root", self._root)):
                parts = parts[1:]
            if parts:
                return await self.get_note(parts[-1])
        parts = [part.strip() for part in raw.split("/") if part.strip()]
        if not parts:
            return await self.get_note(self._root)
        if len(parts) == 1:
            # A note id is a path of one part; a child title may look like one too.
            try:
                return await self.get_note(parts[0])
            except (AuthExpired, BackendUnavailable, RemoteConflict):
                raise
            except BackendError:
                pass
        root = await self._call("GET", f"/notes/{self._root}")
        if (
            parts[0] == root.get("noteId")
            or parts[0].casefold() == str(root.get("title", "")).casefold()
        ):
            parts = parts[1:]
        if not parts:
            return await self._note(root)
        parent = root
        for part in parts:
            child = await self._child_by_title(parent["noteId"], part)
            if child is None:
                raise BackendError(f"no note at path {path!r}")
            parent = child
        return await self._note(parent)

    async def create_note(self, draft: NoteDraft) -> RemoteNote:
        """Create a text note below the root note."""
        created = await self._call(
            "POST",
            "/create-note",
            json={
                "parentNoteId": self._root,
                "title": draft.title,
                "type": "text",
                "content": draft.body,
            },
        )
        return await self._note(created["note"], draft.note_date)

    async def _check(self, remote_id: str, expected_version: str) -> None:
        meta = await self._call("GET", f"/notes/{remote_id}")
        if meta.get("utcDateModified", "") != expected_version:
            raise RemoteConflict(f"note {remote_id} changed remotely")

    async def update_note(
        self, remote_id: str, patch: NotePatch, expected_version: str
    ) -> RemoteNote:
        """Update title and/or content; raise ``RemoteConflict`` on a stale version."""
        await self._check(remote_id, expected_version)
        if patch.title is not None:
            await self._call("PATCH", f"/notes/{remote_id}", json={"title": patch.title})
        if patch.body is not None:
            await self._call(
                "PUT",
                f"/notes/{remote_id}/content",
                content=patch.body,
                headers={**self._headers, "Content-Type": "text/plain"},
            )
        return await self.get_note(remote_id)

    async def delete_note(self, remote_id: str) -> None:
        """Delete a note."""
        await self._call("DELETE", f"/notes/{remote_id}")

    async def get_or_create_daily(self, day: date) -> RemoteNote:
        """Return the daily (calendar) note for ``day``; Trilium creates it when missing."""
        meta = await self._call("GET", f"/calendar/days/{day.isoformat()}")
        return await self._note(meta, day)

    async def append(self, remote_id: str, text: str) -> RemoteNote:
        """Append ``text`` at the end of the note, with its formatting.

        ``text`` is Markdown. A text note of Trilium holds HTML, so the text is converted (see
        ``markdown_to_html``). A Markdown note of Trilium holds Markdown, so the text goes in as it
        was typed. What is in the note stays as it is. Text of spaces only adds nothing.
        """
        meta = await self._call("GET", f"/notes/{remote_id}")
        current = await self._note(meta)
        if not text.strip():
            return current
        if _is_markdown_note(meta):
            separator = "\n\n" if current.body.strip() else ""
            typed = text.strip("\r\n").rstrip()
            body = f"{current.body.rstrip()}{separator}{typed}\n"
        else:
            body = f"{current.body}{markdown_to_html(text)}"
        await self._call(
            "PUT",
            f"/notes/{remote_id}/content",
            content=body,
            headers={**self._headers, "Content-Type": "text/plain"},
        )
        return await self.get_note(remote_id)
