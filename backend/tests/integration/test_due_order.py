"""Tasks are listed in the order of their due time: the earliest first, none last."""

from datetime import UTC, datetime

from httpx import AsyncClient

from tefteri.domain.entities import TaskDraft
from tests.conftest import V1, connect_all
from tests.fakes.world import FakeWorld


def _at(day: int, hour: int) -> datetime:
    return datetime(2026, 11, day, hour, tzinfo=UTC)


async def _seed(api: AsyncClient, world: FakeWorld) -> None:
    """Tasks that are made in an order that is not the order of their due times."""
    await connect_all(api)
    backend = world.tasks["default"]
    for title, due in [
        ("Evening", _at(2, 18)),
        ("Tomorrow", _at(3, 9)),
        ("Morning", _at(2, 8)),
        ("Noon b", _at(2, 12)),
        ("Noon a", _at(2, 12)),
        ("No date", None),
    ]:
        await backend.create_task(TaskDraft("p1", title, due_at=due))
    await api.post(f"{V1}/sync")


async def test_the_day_view_lists_the_tasks_by_due_time(api: AsyncClient, world: FakeWorld) -> None:
    await _seed(api, world)
    day = (await api.get(f"{V1}/views/day/2026-11-02")).json()
    # Same due time: by title. A task of another day or with no date is not in the day.
    assert [t["title"] for t in day["tasks"]] == ["Morning", "Noon a", "Noon b", "Evening"]


async def test_the_task_list_goes_by_due_time_and_puts_undated_tasks_last(
    api: AsyncClient, world: FakeWorld
) -> None:
    await _seed(api, world)
    titles = [t["title"] for t in (await api.get(f"{V1}/tasks")).json()]
    assert titles == ["Morning", "Noon a", "Noon b", "Evening", "Tomorrow", "No date"]


async def test_the_week_view_lists_the_tasks_by_due_time(
    api: AsyncClient, world: FakeWorld
) -> None:
    await _seed(api, world)
    week = (await api.get(f"{V1}/views/week/2026-11-02")).json()
    assert [t["title"] for t in week["tasks"]] == [
        "Morning",
        "Noon a",
        "Noon b",
        "Evening",
        "Tomorrow",
    ]
