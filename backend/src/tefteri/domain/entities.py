"""Plain domain value objects exchanged with adapters."""

from dataclasses import dataclass, field
from datetime import date, datetime

from tefteri.domain.enums import ConnectionStatus


@dataclass(frozen=True)
class Container:
    """A project, calendar or note subtree from a connected app."""

    remote_id: str
    name: str
    parent_id: str | None = None
    """Remote id of the parent project when this project is nested."""
    color: str | None = None
    """The color that the user chose for it in the app, as ``#rrggbb`` (a Google calendar)."""
    read_only: bool = False
    """The user cannot change what it holds (a calendar that was shared for reading)."""
    enabled_by_default: bool = True
    """Whether tefteri syncs it before the user chose. A Google calendar that the user shows in
    Google Calendar is on, the other calendars (holidays, birthdays, others) are off."""


@dataclass(frozen=True)
class ConnectionHealth:
    """Result of checking a connection."""

    status: ConnectionStatus
    detail: str = ""
    message: str = ""
    """What went wrong, in words: which address answered what."""


@dataclass(frozen=True)
class RemoteTask:
    """A task as stored in the task application."""

    remote_id: str
    container_id: str
    title: str
    version: str
    description: str = ""
    done: bool = False
    due_at: datetime | None = None
    all_day: bool = False
    labels: tuple[str, ...] = ()
    done_at: datetime | None = None
    """When the task was completed, if the app says."""


@dataclass(frozen=True)
class TaskDraft:
    """Data needed to create a task."""

    container_id: str
    title: str
    description: str = ""
    due_at: datetime | None = None
    labels: tuple[str, ...] = ()
    """Names of labels to put on the task. A label that does not exist is created."""


@dataclass(frozen=True)
class TaskPatch:
    """Partial task update; ``None`` means unchanged."""

    title: str | None = None
    description: str | None = None
    due_at: datetime | None = None


@dataclass(frozen=True)
class TaskPage:
    """Result of listing tasks, with the cursor for the next incremental sync."""

    items: list[RemoteTask] = field(default_factory=list)
    next_version: str | None = None


@dataclass(frozen=True)
class RemoteEntry:
    """A calendar event."""

    remote_id: str
    container_id: str
    title: str
    start: datetime
    end: datetime
    version: str
    all_day: bool = False
    recurrence: str | None = None
    location: str = ""
    uid: str = ""
    """The id of the event that is the same in every calendar holding a copy of it (the iCalendar
    UID). An event to which another calendar was invited has one copy in each calendar."""
    description: str = ""
    """The text under the title of the event."""


@dataclass(frozen=True)
class EntryDraft:
    """Data needed to create a calendar event."""

    container_id: str
    title: str
    start: datetime
    end: datetime
    all_day: bool = False
    location: str = ""
    attendees: tuple[str, ...] = ()
    """E-mail addresses to invite. The calendar app sends them the invitation."""


@dataclass(frozen=True)
class EntryPatch:
    """Partial calendar event update."""

    title: str | None = None
    start: datetime | None = None
    end: datetime | None = None
    location: str | None = None
    description: str | None = None
    attendees: tuple[str, ...] | None = None
    """People to invite in addition to the ones who are invited already."""


@dataclass(frozen=True)
class EntryPage:
    """Result of listing events, with the sync token for the next call."""

    items: list[RemoteEntry] = field(default_factory=list)
    sync_token: str | None = None


@dataclass(frozen=True)
class RemoteNote:
    """A note as stored in the note application."""

    remote_id: str
    title: str
    body: str
    version: str
    note_date: date | None = None


@dataclass(frozen=True)
class NoteDraft:
    """Data needed to create a note."""

    title: str
    body: str = ""
    note_date: date | None = None


@dataclass(frozen=True)
class NotePatch:
    """Partial note update."""

    title: str | None = None
    body: str | None = None
