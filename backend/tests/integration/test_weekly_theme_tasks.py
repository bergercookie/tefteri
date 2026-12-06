"""A milestone takes open tasks from its theme project, not only new ones (weekly step 3)."""

from tefteri.domain.entities import Container
from tefteri.domain.enums import Capability
from tests.conftest import V1
from tests.integration.conftest import ProjectsEnv
from tests.integration.weekly_helpers import WEEK, Weekly

THEME_TASKS = ("p2 task 0", "p2 task 1", "p2 task 2")


async def _setup(env: ProjectsEnv) -> tuple[Weekly, dict[str, object]]:
    weekly = Weekly(env)
    await env.connect(
        Container("p2", "Open source"),
        Container("p3", "Login flow", "p2"),
        tasks={"p2": 3, "p3": 2},
    )
    await weekly.label(**{"Open source": "theme", "Login flow": "milestone"})
    entry = (await weekly.add(WEEK, "Login flow"))["plan"]["projects"][0]
    return weekly, entry


def _url(entry: dict[str, object], tail: str) -> str:
    return f"{V1}/weekly/{WEEK}/projects/{entry['id']}/{tail}"


async def test_the_theme_tasks_can_be_searched(env: ProjectsEnv) -> None:
    weekly, entry = await _setup(env)
    everything = (await weekly.api.get(_url(entry, "theme-tasks"))).json()
    assert everything["theme_name"] == "Open source"
    assert [t["title"] for t in everything["tasks"]] == list(THEME_TASKS)
    # Any case, any part of the title.
    found = (await weekly.api.get(_url(entry, "theme-tasks"), params={"q": "TASK 1"})).json()
    assert [t["title"] for t in found["tasks"]] == ["p2 task 1"]
    none = (await weekly.api.get(_url(entry, "theme-tasks"), params={"q": "zzz"})).json()
    assert none["tasks"] == []


async def test_a_theme_task_moves_into_the_milestone_in_the_task_app(env: ProjectsEnv) -> None:
    weekly, entry = await _setup(env)
    task = await weekly.task("p2 task 1")
    r = await weekly.api.post(_url(entry, "existing-tasks"), json={"task_id": task["id"]})
    assert r.status_code == 201, r.text
    shown = r.json()["plan"]["projects"][0]
    assert "p2 task 1" in {t["title"] for t in shown["tasks"]}
    moved = [t for t in env.world.tasks["default"].tasks.values() if t.title == "p2 task 1"]
    assert [t.container_id for t in moved] == ["p3"]  # moved, not copied
    # It is gone from the theme list now, and the others stay.
    left = (await weekly.api.get(_url(entry, "theme-tasks"))).json()["tasks"]
    assert [t["title"] for t in left] == ["p2 task 0", "p2 task 2"]


async def test_only_an_open_task_of_the_theme_is_accepted(env: ProjectsEnv) -> None:
    weekly, entry = await _setup(env)
    # A task of the milestone itself is not a theme task.
    own = await weekly.task("p3 task 0")
    refused = await weekly.api.post(_url(entry, "existing-tasks"), json={"task_id": own["id"]})
    assert refused.status_code == 404
    unknown = await weekly.api.post(
        _url(entry, "existing-tasks"), json={"task_id": "00000000-0000-0000-0000-000000000000"}
    )
    assert unknown.status_code == 404
    # A done task of the theme is not offered and not accepted.
    done = await weekly.task("p2 task 2")
    await weekly.complete("p2 task 2")
    titles = [
        t["title"] for t in (await weekly.api.get(_url(entry, "theme-tasks"))).json()["tasks"]
    ]
    assert "p2 task 2" not in titles
    again = await weekly.api.post(_url(entry, "existing-tasks"), json={"task_id": done["id"]})
    assert again.status_code == 404


async def test_a_committed_plan_and_a_task_app_without_move_refuse_it(env: ProjectsEnv) -> None:
    weekly, entry = await _setup(env)
    task = await weekly.task("p2 task 0")
    env.world.tasks["default"].supported.discard(Capability.MOVE_TASKS)
    unsupported = await weekly.api.post(_url(entry, "existing-tasks"), json={"task_id": task["id"]})
    assert unsupported.status_code == 409 and unsupported.json()["code"] == "not_supported"
    env.world.tasks["default"].supported.add(Capability.MOVE_TASKS)
    await weekly.api.post(f"{V1}/weekly/{WEEK}/commit")
    committed = await weekly.api.post(_url(entry, "existing-tasks"), json={"task_id": task["id"]})
    assert committed.status_code == 422
    still = [t for t in env.world.tasks["default"].tasks.values() if t.title == "p2 task 0"]
    assert [t.container_id for t in still] == ["p2"]  # nothing moved


async def test_a_milestone_without_a_theme_has_nothing_to_take(env: ProjectsEnv) -> None:
    weekly = Weekly(env)
    await env.connect(Container("p3", "Login flow"), tasks={"p3": 1})
    await weekly.label(**{"Login flow": "milestone"})
    entry = (await weekly.add(WEEK, "Login flow"))["plan"]["projects"][0]
    body = (await weekly.api.get(_url(entry, "theme-tasks"))).json()
    assert body["tasks"] == []
