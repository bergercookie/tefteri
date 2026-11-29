"""The legacy goal history and the weekly, monthly and annual views."""

import uuid
from datetime import date
from typing import Annotated

from fastapi import APIRouter, Query, Request
from pydantic import BaseModel
from sqlalchemy import select

from tefteri.api.deps import CurrentUser, Db
from tefteri.api.lookups import container_colors, read_only_containers
from tefteri.api.schemas import EntryOut, TaskOut, aware
from tefteri.db.models.calendar_entry import CalendarEntry
from tefteri.db.models.connection import SourceContainer
from tefteri.db.models.project_label import ProjectLabel
from tefteri.db.models.task import Task
from tefteri.domain.periods import PeriodType, period_end, period_start
from tefteri.domain.timeutil import day_bounds, due_order, overlaps
from tefteri.services.goals import GoalService
from tefteri.services.work_scope import WorkScope

router = APIRouter(tags=["planning"])


def _goals(request: Request) -> GoalService:
    service: GoalService = request.app.state.goal_service
    return service


class GoalTitle(BaseModel):
    """The title of a goal that a task of a view points to (FR-025)."""

    title: str
    annual: bool
    """True for a goal of an annual plan; false for a legacy month or week goal."""


class LegacyGoalOut(BaseModel):
    """A legacy goal of the read-only history (FR-022, FR-023)."""

    id: uuid.UUID
    parent_id: uuid.UUID | None
    period_type: str
    period_start: date
    title: str
    description: str
    criteria: str
    status: str
    linked_tasks: int


class PeriodView(BaseModel):
    """Aggregated data for a weekly, monthly or annual view."""

    period_type: str
    start: date
    end: date
    tasks: list[TaskOut]
    entries: list[EntryOut]
    goal_titles: dict[uuid.UUID, GoalTitle]
    """The goals that tasks of the view point to, by id (FR-025)."""


@router.get("/goals/history")
async def legacy_goals(
    request: Request,
    db: Db,
    user: CurrentUser,
    period_type: PeriodType | None = None,
    period_start_: Annotated[date | None, Query(alias="period_start")] = None,
) -> list[LegacyGoalOut]:
    """List the legacy goals, read only (FR-022, FR-023).

    These are all month and week goals and the year goals that are retired or were marked
    complete before annual planning, with their parent and the number of linked tasks. No route
    writes them.
    """
    rows = await _goals(request).history(
        db,
        user.id,
        period_type=period_type.value if period_type else None,
        period_start=period_start_,
    )
    return [
        LegacyGoalOut(
            id=r.goal.id,
            parent_id=r.goal.parent_id,
            period_type=r.goal.period_type,
            period_start=r.goal.period_start,
            title=r.goal.title,
            description=r.goal.description,
            criteria=r.goal.criteria,
            status=r.goal.status,
            linked_tasks=r.linked_tasks,
        )
        for r in rows
    ]


async def _container_themes(
    db: Db, user_id: uuid.UUID, containers: list[SourceContainer]
) -> dict[uuid.UUID, str]:
    """Map each project to the name of the theme project that it is, or sits under.

    The nearest project with the label ``theme``, walking up the parents, wins. A project
    outside every theme has no entry.
    """
    labels = {
        (r.connection_id, r.remote_id): r
        for r in (
            await db.execute(select(ProjectLabel).where(ProjectLabel.user_id == user_id))
        ).scalars()
    }
    by_remote = {(c.connection_id, c.remote_id): c for c in containers}
    result: dict[uuid.UUID, str] = {}
    for c in containers:
        seen: set[str] = set()
        node: SourceContainer | None = c
        while node is not None and node.remote_id not in seen:
            seen.add(node.remote_id)
            row = labels.get((node.connection_id, node.remote_id))
            if row is not None and row.label == "theme":
                result[c.id] = node.name
                break
            node = (
                by_remote.get((node.connection_id, node.parent_remote_id))
                if node.parent_remote_id
                else None
            )
    return result


async def _period_view(
    request: Request,
    db: Db,
    user_id: uuid.UUID,
    tz: str,
    kind: PeriodType,
    start: date,
) -> PeriodView:
    end = period_end(kind, start)
    low = day_bounds(start, tz)[0]
    high = day_bounds(end, tz)[0]
    containers = list(
        (
            await db.execute(select(SourceContainer).where(SourceContainer.user_id == user_id))
        ).scalars()
    )
    projects = {c.id: c.name for c in containers}
    themes = await _container_themes(db, user_id, containers)
    scope = await WorkScope.load(db, user_id)
    colors = await container_colors(db, user_id)
    locked = await read_only_containers(db, user_id)
    tasks: list[TaskOut] = []
    task_rows: list[Task] = []
    goal_ids: list[uuid.UUID] = []
    for t in (await db.execute(select(Task).where(Task.user_id == user_id))).scalars():
        when = t.due_at
        if t.sync_state == "deleted_remotely" or when is None or not low <= aware(when) < high:
            continue
        project = projects.get(t.container_id) if t.container_id else None
        task_rows.append(t)
        if t.goal_id is not None:
            goal_ids.append(t.goal_id)
        tasks.append(
            TaskOut.of(
                t,
                project=project,
                project_color=colors.get(t.container_id) if t.container_id else None,
                theme=themes.get(t.container_id) if t.container_id else None,
                work=scope.of_container(t.container_id),
            )
        )
    # The tasks go in the order of their due time, the earliest first.
    tasks.sort(key=lambda t: due_order(t.due_at, t.title))
    if kind is PeriodType.WEEK:
        categories = await request.app.state.statistics_service.week_categories(
            db, user_id, start, task_rows
        )
        tasks = [
            t.model_copy(update={"category": categories[t.id].value}) if t.id in categories else t
            for t in tasks
        ]
    entries: list[EntryOut] = []
    if kind is not PeriodType.YEAR:
        for e in (
            await db.execute(select(CalendarEntry).where(CalendarEntry.user_id == user_id))
        ).scalars():
            if e.sync_state != "deleted_remotely" and overlaps(
                aware(e.start), aware(e.end), low, high
            ):
                entries.append(EntryOut.of(e, colors, locked))
    titles = await request.app.state.annual_service.goal_titles_for(db, user_id, goal_ids)
    return PeriodView(
        period_type=kind.value,
        start=start,
        end=end,
        tasks=tasks,
        entries=sorted(entries, key=lambda e: e.start),
        goal_titles={
            goal_id: GoalTitle(title=title, annual=annual)
            for goal_id, (title, annual) in titles.items()
        },
    )


@router.get("/views/week/{day}")
async def week_view(
    day: date,
    request: Request,
    db: Db,
    user: CurrentUser,
) -> PeriodView:
    """Return the tasks and entries of the Monday-to-Sunday week that contains ``day``."""
    return await _period_view(
        request,
        db,
        user.id,
        user.timezone,
        PeriodType.WEEK,
        period_start(PeriodType.WEEK, day),
    )


@router.get("/views/month/{day}")
async def month_view(
    day: date,
    request: Request,
    db: Db,
    user: CurrentUser,
) -> PeriodView:
    """Return the tasks and entries of the month that contains ``day``."""
    return await _period_view(
        request,
        db,
        user.id,
        user.timezone,
        PeriodType.MONTH,
        period_start(PeriodType.MONTH, day),
    )


@router.get("/views/year/{year}")
async def year_view(
    year: int,
    request: Request,
    db: Db,
    user: CurrentUser,
) -> PeriodView:
    """Return the tasks of a year (no entries). The annual plan is ``GET /annual/{year}``."""
    return await _period_view(
        request, db, user.id, user.timezone, PeriodType.YEAR, date(year, 1, 1)
    )
