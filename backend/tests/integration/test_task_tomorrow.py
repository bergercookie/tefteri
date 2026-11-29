"""Move a task to tomorrow, with the same time of day (the notification button)."""

from dataclasses import replace
from datetime import UTC, datetime

from httpx import AsyncClient

from tefteri.domain.entities import TaskDraft
from tests.conftest import V1, connect_all
from tests.fakes.world import FakeWorld


def _utc(year: int, month: int, day: int, hour: int = 0, minute: int = 0) -> datetime:
    return datetime(year, month, day, hour, minute, tzinfo=UTC)


async def _setup(
    api: AsyncClient, world: FakeWorld, now: datetime, zone: str = "Europe/Athens"
) -> None:
    await connect_all(api)
    admin = (await api.get(f"{V1}/auth/me")).json()
    await api.patch(f"{V1}/users/{admin['id']}", json={"timezone": zone})
    api._transport.app.state.clock = lambda: now  # type: ignore[attr-defined]  # noqa: SLF001


async def _task(api: AsyncClient, world: FakeWorld, draft: TaskDraft) -> tuple[str, str]:
    """Create a task in the task app, sync, and return its id in tefteri and in the app."""
    remote = await world.tasks["default"].create_task(draft)
    await api.post(f"{V1}/sync")
    found = [t for t in (await api.get(f"{V1}/tasks")).json() if t["title"] == draft.title]
    return found[0]["id"], remote.remote_id


async def test_a_timed_task_keeps_its_time_of_day_on_the_new_day(
    api: AsyncClient, world: FakeWorld
) -> None:
    await _setup(api, world, _utc(2026, 11, 2, 12))  # 14:00 in Athens
    # Due 16:30 in Athens (UTC+2 in November).
    task_id, remote_id = await _task(
        api, world, TaskDraft("p1", "Call", due_at=_utc(2026, 11, 2, 14, 30))
    )
    response = await api.post(f"{V1}/tasks/{task_id}/tomorrow")
    assert response.status_code == 200
    assert world.tasks["default"].tasks[remote_id].due_at == _utc(2026, 11, 3, 14, 30)
    assert response.json()["due_at"].startswith("2026-11-03T14:30")


async def test_an_overdue_task_goes_to_tomorrow_and_not_one_day_on(
    api: AsyncClient, world: FakeWorld
) -> None:
    await _setup(api, world, _utc(2026, 11, 2, 12))
    task_id, remote_id = await _task(
        api, world, TaskDraft("p1", "Late", due_at=_utc(2026, 10, 30, 9, 0))
    )
    await api.post(f"{V1}/tasks/{task_id}/tomorrow")
    assert world.tasks["default"].tasks[remote_id].due_at == _utc(2026, 11, 3, 9, 0)


async def test_a_task_for_a_date_stays_a_task_for_a_date(
    api: AsyncClient, world: FakeWorld
) -> None:
    await _setup(api, world, _utc(2026, 11, 2, 12))
    # A task for 2 November: due at 00:00 in Athens, which is 22:00 UTC the day before. The task
    # app marks it as a date only.
    backend = world.tasks["default"]
    remote = await backend.create_task(TaskDraft("p1", "Pay", due_at=_utc(2026, 11, 1, 22, 0)))
    backend.tasks[remote.remote_id] = replace(remote, all_day=True, version="v2")
    await api.post(f"{V1}/sync")
    task_id = next(t["id"] for t in (await api.get(f"{V1}/tasks")).json() if t["title"] == "Pay")
    remote_id = remote.remote_id
    await api.post(f"{V1}/tasks/{task_id}/tomorrow")
    moved = world.tasks["default"].tasks[remote_id]
    assert moved.due_at == _utc(2026, 11, 2, 22, 0) and moved.all_day is True


async def test_tomorrow_is_the_tomorrow_of_the_user_and_not_of_utc(
    api: AsyncClient, world: FakeWorld
) -> None:
    # 23:30 UTC on 2 November is already 3 November in Athens, so tomorrow is 4 November.
    await _setup(api, world, _utc(2026, 11, 2, 23, 30))
    task_id, remote_id = await _task(
        api, world, TaskDraft("p1", "Late", due_at=_utc(2026, 11, 2, 14, 30))
    )
    await api.post(f"{V1}/tasks/{task_id}/tomorrow")
    assert world.tasks["default"].tasks[remote_id].due_at == _utc(2026, 11, 4, 14, 30)


async def test_the_hour_on_the_clock_stays_across_a_change_of_summer_time(
    api: AsyncClient, world: FakeWorld
) -> None:
    # New York ends summer time on 1 November 2026. 10:00 on the clock is 14:00 UTC before the
    # change (EDT) and 15:00 UTC after it (EST).
    await _setup(api, world, _utc(2026, 10, 31, 12), zone="America/New_York")
    task_id, remote_id = await _task(
        api, world, TaskDraft("p1", "Dst", due_at=_utc(2026, 10, 31, 14, 0))
    )
    await api.post(f"{V1}/tasks/{task_id}/tomorrow")
    assert world.tasks["default"].tasks[remote_id].due_at == _utc(2026, 11, 1, 15, 0)


async def test_a_task_with_no_due_date_has_nothing_to_move(
    api: AsyncClient, world: FakeWorld
) -> None:
    await _setup(api, world, _utc(2026, 11, 2, 12))
    task_id, _ = await _task(api, world, TaskDraft("p1", "Someday"))
    response = await api.post(f"{V1}/tasks/{task_id}/tomorrow")
    assert response.status_code == 422 and response.json()["code"] == "no_due_date"


async def test_a_task_reminder_names_the_task(api: AsyncClient, world: FakeWorld) -> None:
    await _setup(api, world, _utc(2026, 11, 2, 12))
    task_id, _ = await _task(
        api, world, TaskDraft("p1", "Call Sam", due_at=_utc(2026, 11, 2, 14, 30))
    )
    found = (
        await api.get(f"{V1}/reminders", params={"from": "2026-11-02T00:00:00Z", "hours": 24})
    ).json()["reminders"]
    (reminder,) = [r for r in found if r["kind"] == "task"]
    assert reminder["task_id"] == task_id
