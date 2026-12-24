"""Migration tests: pytest-alembic's built-in checks plus per-revision data checks."""

import uuid
from datetime import date, datetime
from pathlib import Path

import pytest
from pytest_alembic import MigrationContext
from pytest_alembic.tests import (
    test_model_definitions_match_ddl,
    test_single_head_revision,
    test_up_down_consistency,
    test_upgrade,
)
from sqlalchemy import Engine, inspect, text
from sqlalchemy.exc import IntegrityError

__all__ = [
    "test_model_definitions_match_ddl",
    "test_single_head_revision",
    "test_up_down_consistency",
    "test_upgrade",
]


def test_0001_creates_core_tables(alembic_runner: MigrationContext, alembic_engine: Engine) -> None:
    alembic_runner.migrate_up_to("0001")
    tables = set(inspect(alembic_engine).get_table_names())
    assert {
        "users",
        "auth_sessions",
        "connections",
        "source_containers",
        "sync_runs",
        "conflicts",
    } <= tables


def test_0001_downgrade_removes_tables(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0001")
    alembic_runner.migrate_down_to("base")
    assert set(inspect(alembic_engine).get_table_names()) <= {"alembic_version"}


def test_0002_creates_mirror_tables_and_unique_keys(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0002")
    insp = inspect(alembic_engine)
    assert {"tasks", "calendar_entries", "notes"} <= set(insp.get_table_names())
    for table in ("tasks", "calendar_entries", "notes"):
        uniques = [set(u["column_names"]) for u in insp.get_unique_constraints(table)]
        assert {"connection_id", "remote_id"} in uniques


def test_0002_downgrade_keeps_0001_tables(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0002")
    alembic_runner.migrate_down_one()
    tables = set(inspect(alembic_engine).get_table_names())
    assert "users" in tables and "tasks" not in tables


def test_0003_creates_task_note_links(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0003")
    insp = inspect(alembic_engine)
    assert "task_note_links" in insp.get_table_names()
    uniques = [set(u["column_names"]) for u in insp.get_unique_constraints("task_note_links")]
    assert {"task_id", "note_id"} in uniques
    alembic_runner.migrate_down_one()
    assert "task_note_links" not in inspect(alembic_engine).get_table_names()


def test_0004_creates_goals_plans_and_links_tasks(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0004")
    insp = inspect(alembic_engine)
    assert {"goals", "plans"} <= set(insp.get_table_names())
    assert "goal_id" in {c["name"] for c in insp.get_columns("tasks")}
    alembic_runner.migrate_down_one()
    insp = inspect(alembic_engine)
    assert "goals" not in insp.get_table_names()
    assert "goal_id" in {c["name"] for c in insp.get_columns("tasks")}  # column came from 0002


def test_0005_creates_period_reviews(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0005")
    insp = inspect(alembic_engine)
    assert "period_reviews" in insp.get_table_names()
    uniques = [set(u["column_names"]) for u in insp.get_unique_constraints("period_reviews")]
    assert {"plan_id"} in uniques
    alembic_runner.migrate_down_one()
    insp = inspect(alembic_engine)
    assert "period_reviews" not in insp.get_table_names()
    assert "plans" in insp.get_table_names()


def test_0006_adds_random_time_setting_and_keeps_users(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0005")
    alembic_runner.insert_into("users", {"id": "11111111-1111-1111-1111-111111111111"} | _USER)
    alembic_runner.migrate_up_to("0006")
    columns = {c["name"]: c for c in inspect(alembic_engine).get_columns("users")}
    assert "random_time_on_date_drop" in columns
    with alembic_engine.connect() as conn:
        value = conn.exec_driver_sql("select random_time_on_date_drop from users").scalar()
    assert not value  # existing users get the default: off
    alembic_runner.migrate_down_one()
    assert "random_time_on_date_drop" not in {
        c["name"] for c in inspect(alembic_engine).get_columns("users")
    }
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select count(*) from users").scalar() == 1


def test_0016_adds_checklists_and_keeps_users(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0015")
    alembic_runner.insert_into("users", {"id": "11111111-1111-1111-1111-111111111111"} | _USER)
    alembic_runner.migrate_up_to("0016")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("users")}
    assert "checklists" in columns
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select checklists from users").scalar() in ("{}", {})
    assert "checklist_progress" in inspect(alembic_engine).get_table_names()
    alembic_runner.migrate_down_one()
    assert "checklist_progress" not in inspect(alembic_engine).get_table_names()
    assert "checklists" not in {c["name"] for c in inspect(alembic_engine).get_columns("users")}
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select count(*) from users").scalar() == 1


def test_0017_drops_the_note_copies_that_sync_made(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0016")
    user = "11111111-1111-1111-1111-111111111111"
    alembic_runner.insert_into("users", {"id": user} | _USER)
    conn = {
        "user_id": user,
        "provider": "x",
        "settings": {},
        "status": "ok",
        "created_at": datetime(2026, 11, 1),
    }
    tasks_conn, notes_conn = (
        "aaaaaaaa-0000-0000-0000-000000000001",
        "aaaaaaaa-0000-0000-0000-000000000002",
    )
    alembic_runner.insert_into(
        "connections", conn | {"id": tasks_conn, "kind": "tasks", "display_name": "T"}
    )
    alembic_runner.insert_into(
        "connections", conn | {"id": notes_conn, "kind": "notes", "display_name": "N"}
    )
    for n, owner_conn in ((1, tasks_conn), (2, notes_conn)):
        alembic_runner.insert_into(
            "source_containers",
            {
                "id": f"bbbbbbbb-0000-0000-0000-00000000000{n}",
                "user_id": user,
                "connection_id": owner_conn,
                "remote_id": f"c{n}",
                "name": f"C{n}",
            },
        )
    note = {"user_id": user, "connection_id": notes_conn, "body": "", "remote_version": "v1"}
    note |= {"sync_state": "synced"}
    for n, kind in ((1, "custom"), (2, "custom"), (3, "daily")):
        alembic_runner.insert_into(
            "notes",
            note
            | {
                "id": f"cccccccc-0000-0000-0000-00000000000{n}",
                "remote_id": f"n{n}",
                "kind": kind,
                "title": f"Note {n}",
            },
        )
    # Note 2 is the retrospective of a review, so something points at it.
    alembic_runner.insert_into(
        "plans",
        {
            "id": "dddddddd-0000-0000-0000-000000000001",
            "user_id": user,
            "period_type": "year",
            "period_start": date(2026, 1, 1),
            "title": "2026",
            "summary": "",
        },
    )
    alembic_runner.insert_into(
        "period_reviews",
        {
            "id": "eeeeeeee-0000-0000-0000-000000000001",
            "user_id": user,
            "plan_id": "dddddddd-0000-0000-0000-000000000001",
            "generated_at": datetime(2026, 11, 1),
            "planned_count": 0,
            "completed_count": 0,
            "carried_over": [],
            "items": [],
            "retrospective_note_id": "cccccccc-0000-0000-0000-000000000002",
        },
    )

    alembic_runner.migrate_up_to("0017")
    with alembic_engine.connect() as c:
        notes = {r[0] for r in c.exec_driver_sql("select remote_id from notes")}
        containers = {r[0] for r in c.exec_driver_sql("select remote_id from source_containers")}
        users = c.exec_driver_sql("select count(*) from users").scalar()
    assert notes == {"n2", "n3"}  # the unreferenced copy is gone; what tefteri points at stays
    assert containers == {"c1"}  # the containers of the note app are gone, those of tasks stay
    assert users == 1
    alembic_runner.migrate_down_one()  # nothing to undo: the copies were a cache
    with alembic_engine.connect() as c:
        assert c.exec_driver_sql("select count(*) from notes").scalar() == 2


def test_0018_creates_the_project_label_tables(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0017")
    user = "11111111-1111-1111-1111-111111111111"
    connection = "aaaaaaaa-0000-0000-0000-000000000001"
    alembic_runner.insert_into("users", {"id": user} | _USER)
    alembic_runner.insert_into(
        "connections",
        {
            "id": connection,
            "user_id": user,
            "kind": "tasks",
            "provider": "x",
            "display_name": "T",
            "settings": {},
            "status": "ok",
            "created_at": datetime(2026, 11, 1),
        },
    )
    alembic_runner.migrate_up_to("0018")
    insp = inspect(alembic_engine)
    assert {"project_labels", "project_label_history"} <= set(insp.get_table_names())
    uniques = [set(u["column_names"]) for u in insp.get_unique_constraints("project_labels")]
    assert {"connection_id", "remote_id"} in uniques
    for table, column, target in (
        ("project_labels", "connection_id", "connections"),
        ("project_labels", "user_id", "users"),
        ("project_label_history", "project_id", "project_labels"),
    ):
        keys = [k for k in insp.get_foreign_keys(table) if k["constrained_columns"] == [column]]
        assert [k["referred_table"] for k in keys] == [target]
        assert keys[0]["options"].get("ondelete") == "CASCADE"
    columns = {c["name"]: c for c in insp.get_columns("project_labels")}
    assert columns["label"]["nullable"] and columns["orphaned_reason"]["nullable"]
    assert columns["parent_remote_id"]["nullable"]

    row = {
        "user_id": user,
        "connection_id": connection,
        "remote_id": "p1",
        "name": "Open source",
        "created_at": datetime(2026, 11, 1),
    }
    alembic_runner.insert_into(
        "project_labels", row | {"id": "dddddddd-0000-0000-0000-000000000001"}
    )
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "project_labels", row | {"id": "dddddddd-0000-0000-0000-000000000002"}
        )

    alembic_runner.migrate_down_one()
    tables = set(inspect(alembic_engine).get_table_names())
    assert not {"project_labels", "project_label_history"} & tables
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select count(*) from connections").scalar() == 1


def test_0019_adds_the_milestone_tables_and_keeps_the_old_weekly_rows(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0018")
    user = "11111111-1111-1111-1111-111111111111"
    alembic_runner.insert_into("users", {"id": user} | _USER)
    plan = "22222222-0000-0000-0000-000000000001"
    alembic_runner.insert_into(
        "weekly_plans",
        {
            "id": plan,
            "user_id": user,
            "week_start": date(2026, 11, 2),
            "status": "committed",
            "retro_skipped": False,
            "reflection": "Kept it small.",
            "reviewed_at": datetime(2026, 11, 9),
        },
    )
    old = {
        "plan_id": plan,
        "committed_task_ids": ["t1"],
        "parked_task_ids": [],
        "position": 0,
        "created_here": False,
        "reviewed_committed": 2,
        "reviewed_done": 1,
    }
    rows = [
        old
        | {
            "id": "33333333-0000-0000-0000-000000000001",
            "name": "A",
            "outcome": "not_done",
            "leftover_action": "carry",
        },
        old
        | {
            "id": "33333333-0000-0000-0000-000000000002",
            "name": "B",
            "outcome": "done",
            "leftover_action": "backlog",
        },
        old
        | {
            "id": "33333333-0000-0000-0000-000000000003",
            "name": "C",
            "outcome": "done",
            "leftover_action": None,
        },
    ]
    for row in rows:
        alembic_runner.insert_into("weekly_plan_projects", row)
    columns = (
        "id, plan_id, container_id, name, position, created_here, committed_task_ids, "
        "parked_task_ids, outcome, leftover_action, reviewed_committed, reviewed_done"
    )
    with alembic_engine.connect() as conn:
        before = conn.exec_driver_sql(
            f"select {columns} from weekly_plan_projects order by name"
        ).fetchall()

    alembic_runner.migrate_up_to("0019")
    insp = inspect(alembic_engine)
    assert {"milestones", "milestone_rollovers", "milestone_closures"} <= set(
        insp.get_table_names()
    )
    new_columns = {c["name"]: c for c in insp.get_columns("weekly_plan_projects")}
    for name in (
        "milestone_id",
        "theme_project_id",
        "theme_name",
        "decision",
        "expected_rollover",
        "decided_at",
    ):
        assert new_columns[name]["nullable"], name
        assert new_columns[name]["default"] is None, name
    uniques = [set(u["column_names"]) for u in insp.get_unique_constraints("milestones")]
    assert {"project_id"} in uniques
    plan_uniques = [
        set(u["column_names"]) for u in insp.get_unique_constraints("weekly_plan_projects")
    ]
    assert {"plan_id", "milestone_id"} in plan_uniques
    assert {"plan_id", "container_id"} in plan_uniques
    milestone_columns = {c["name"]: c for c in insp.get_columns("milestones")}
    assert milestone_columns["done_state"]["nullable"] and milestone_columns["done_on"]["nullable"]
    assert not milestone_columns["state"]["nullable"]
    assert not {c["name"]: c for c in insp.get_columns("milestone_rollovers")}["expected"][
        "nullable"
    ]

    with alembic_engine.connect() as conn:
        after = conn.exec_driver_sql(
            f"select {columns} from weekly_plan_projects order by name"
        ).fetchall()
        fresh = conn.exec_driver_sql(
            "select milestone_id, theme_project_id, theme_name, decision, expected_rollover, "
            "decided_at from weekly_plan_projects"
        ).fetchall()
    assert after == before  # no old column of an old row changed
    assert fresh == [(None,) * 6] * 3  # and the new ones are empty: no backfill

    alembic_runner.migrate_down_one()
    insp = inspect(alembic_engine)
    assert not {"milestones", "milestone_rollovers", "milestone_closures"} & set(
        insp.get_table_names()
    )
    assert "decision" not in {c["name"] for c in insp.get_columns("weekly_plan_projects")}
    with alembic_engine.connect() as conn:
        assert (
            conn.exec_driver_sql(
                f"select {columns} from weekly_plan_projects order by name"
            ).fetchall()
            == before
        )


_USER = {
    "username": "sam",
    "password_hash": None,
    "is_admin": False,
    "timezone": "UTC",
    "disabled": False,
    "created_at": datetime(2026, 11, 1),
}


_U1 = "11111111-1111-1111-1111-111111111111"
_CONN = "aaaaaaaa-0000-0000-0000-000000000001"
_TASK = "bbbbbbbb-0000-0000-0000-000000000001"
_LABEL = "cccccccc-0000-0000-0000-000000000001"


def _seed_0019(alembic_runner: MigrationContext) -> None:
    """A user, a task connection, a project and one done task, as 0019 leaves them."""
    alembic_runner.insert_into("users", {"id": _U1} | _USER)
    alembic_runner.insert_into(
        "connections",
        {
            "id": _CONN,
            "user_id": _U1,
            "kind": "tasks",
            "provider": "x",
            "display_name": "T",
            "settings": {},
            "status": "ok",
            "created_at": datetime(2026, 11, 1),
        },
    )
    alembic_runner.insert_into(
        "project_labels",
        {
            "id": _LABEL,
            "user_id": _U1,
            "connection_id": _CONN,
            "remote_id": "p1",
            "name": "Home",
            "created_at": datetime(2026, 11, 1),
        },
    )
    alembic_runner.insert_into(
        "tasks",
        {
            "id": _TASK,
            "user_id": _U1,
            "connection_id": _CONN,
            "remote_id": "t1",
            "title": "Done long ago",
            "description": "",
            "status": "done",
            "completed_at": datetime(2026, 10, 1, 9),
            "all_day": False,
            "labels": [],
            "remote_version": "v1",
            "sync_state": "synced",
        },
    )


def _category(**over: object) -> dict[str, object]:
    return {
        "id": "dddddddd-0000-0000-0000-000000000001",
        "user_id": _U1,
        "task_id": _TASK,
        "completed_at": datetime(2026, 10, 1, 9),
        "completed_on": date(2026, 10, 1),
        "category": "off_plan",
        "reason": "theme",
        "unsorted": False,
        "project_id": _LABEL,
        "project_name": "Home",
        "project_label": "theme",
        "plan_id": None,
        "decided_via": "sync",
        "decided_at": datetime(2026, 11, 1),
    } | over


def test_0021_creates_task_categories_and_adds_no_row_for_old_done_tasks(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0019")
    _seed_0019(alembic_runner)
    alembic_runner.migrate_up_to("0021")
    insp = inspect(alembic_engine)
    assert "task_categories" in insp.get_table_names()
    uniques = [set(u["column_names"]) for u in insp.get_unique_constraints("task_categories")]
    assert {"task_id"} in uniques
    indexes = {i["name"]: i["column_names"] for i in insp.get_indexes("task_categories")}
    assert indexes["ix_task_categories_user_day_category"] == [
        "user_id",
        "completed_on",
        "category",
    ]
    assert indexes["ix_task_categories_user_category_completed"] == [
        "user_id",
        "category",
        "completed_at",
    ]
    assert indexes["ix_task_categories_project_id"] == ["project_id"]
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select count(*) from task_categories").scalar() == 0
        assert conn.exec_driver_sql("select count(*) from tasks").scalar() == 1  # untouched
    ondelete = {
        k["constrained_columns"][0]: k["options"].get("ondelete")
        for k in insp.get_foreign_keys("task_categories")
    }
    assert ondelete == {
        "user_id": "CASCADE",
        "task_id": "CASCADE",
        "project_id": "SET NULL",
        "plan_id": "SET NULL",
    }
    alembic_runner.migrate_down_one()
    assert "task_categories" not in inspect(alembic_engine).get_table_names()
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select count(*) from tasks").scalar() == 1


def test_0021_refuses_a_duplicate_task_and_a_category_that_is_not_known(
    alembic_runner: MigrationContext,
) -> None:
    alembic_runner.migrate_up_to("0019")
    _seed_0019(alembic_runner)
    alembic_runner.migrate_up_to("0021")
    alembic_runner.insert_into("task_categories", _category())
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "task_categories", _category(id="dddddddd-0000-0000-0000-000000000002")
        )
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "task_categories",
            _category(
                id="dddddddd-0000-0000-0000-000000000003",
                task_id="bbbbbbbb-0000-0000-0000-000000000002",
                category="other",
            ),
        )


def test_0021_deletes_cascade_and_a_deleted_project_label_sets_project_null(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0019")
    _seed_0019(alembic_runner)
    alembic_runner.migrate_up_to("0021")
    alembic_runner.insert_into("task_categories", _category())
    with alembic_engine.connect() as conn:
        conn.exec_driver_sql("PRAGMA foreign_keys=ON")
        conn.exec_driver_sql("delete from project_labels")
        conn.commit()
        assert conn.exec_driver_sql("select project_id from task_categories").scalar() is None
        conn.exec_driver_sql("delete from tasks")
        conn.commit()
        assert conn.exec_driver_sql("select count(*) from task_categories").scalar() == 0
    alembic_runner.insert_into(
        "tasks",
        {
            "id": _TASK,
            "user_id": _U1,
            "connection_id": _CONN,
            "remote_id": "t1",
            "title": "Again",
            "description": "",
            "status": "done",
            "all_day": False,
            "labels": [],
            "remote_version": "v1",
            "sync_state": "synced",
        },
    )
    alembic_runner.insert_into("task_categories", _category(project_id=None))
    with alembic_engine.connect() as conn:
        conn.exec_driver_sql("PRAGMA foreign_keys=ON")
        conn.exec_driver_sql("delete from users")
        conn.commit()
        assert conn.exec_driver_sql("select count(*) from task_categories").scalar() == 0


def test_0020_adds_the_annual_planning_tables(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0020")
    insp = inspect(alembic_engine)
    assert {
        "key_results",
        "key_result_values",
        "key_result_themes",
        "plan_changes",
        "value_push_tokens",
    } <= set(insp.get_table_names())
    goals_columns = {c["name"]: c for c in insp.get_columns("goals")}
    for name in ("updated_at", "retired_at", "retired_reason", "position"):
        assert name in goals_columns, name
    assert not goals_columns["updated_at"]["nullable"]
    assert goals_columns["retired_at"]["nullable"] and goals_columns["retired_reason"]["nullable"]
    indexes = {i["name"]: i["column_names"] for i in insp.get_indexes("goals")}
    assert indexes["ix_goals_user_period"] == ["user_id", "period_type", "period_start"]

    uniques = [set(u["column_names"]) for u in insp.get_unique_constraints("key_results")]
    assert {"goal_id", "slot"} in uniques
    checks = {c["name"] for c in insp.get_check_constraints("key_results")}
    # The behaviour of the checks is proven in
    # test_0020_refuses_two_active_key_results_in_one_slot.
    assert {"ck_key_results_target", "ck_key_results_slot_state", "ck_key_results_slot"} <= checks
    seq_uniques = [set(u["column_names"]) for u in insp.get_unique_constraints("key_result_values")]
    assert {"key_result_id", "seq"} in seq_uniques
    active_links = {i["name"]: i for i in insp.get_indexes("key_result_themes")}
    assert active_links["uq_key_result_themes_active"]["unique"]
    assert active_links["uq_key_result_themes_active"]["column_names"] == [
        "key_result_id",
        "project_id",
    ]
    token_uniques = [
        set(u["column_names"]) for u in insp.get_unique_constraints("value_push_tokens")
    ]
    assert {"user_id"} in token_uniques and {"token_hash"} in token_uniques

    cascades = {
        (table, k["constrained_columns"][0]): k["options"].get("ondelete")
        for table in (
            "key_results",
            "key_result_values",
            "key_result_themes",
            "plan_changes",
            "value_push_tokens",
        )
        for k in insp.get_foreign_keys(table)
    }
    for table in (
        "key_results",
        "key_result_values",
        "key_result_themes",
        "plan_changes",
        "value_push_tokens",
    ):
        assert cascades[(table, "user_id")] == "CASCADE", table
    assert cascades[("key_results", "goal_id")] == "CASCADE"
    assert cascades[("key_result_values", "key_result_id")] == "CASCADE"
    assert cascades[("key_result_themes", "key_result_id")] == "CASCADE"
    assert cascades[("key_result_themes", "project_id")] == "CASCADE"
    assert cascades[("plan_changes", "goal_id")] == "CASCADE"
    assert cascades[("plan_changes", "key_result_id")] == "CASCADE"
    assert cascades[("plan_changes", "link_id")] == "SET NULL"


def test_0020_refuses_two_active_key_results_in_one_slot(
    alembic_runner: MigrationContext,
) -> None:
    alembic_runner.migrate_up_to("0020")
    user = "11111111-1111-1111-1111-111111111111"
    alembic_runner.insert_into("users", {"id": user} | _USER)
    goal = "eeeeeeee-0000-0000-0000-000000000001"
    alembic_runner.insert_into(
        "goals",
        {
            "id": goal,
            "user_id": user,
            "period_type": "year",
            "period_start": date(2027, 1, 1),
            "title": "Get better at open source",
            "description": "",
            "criteria": "",
            "status": "active",
        },
    )
    key_result = {
        "id": "ffffffff-0000-0000-0000-000000000001",
        "user_id": user,
        "goal_id": goal,
        "year": 2027,
        "metric": "Stars on one repository",
        "start_value": 120,
        "target": 500,
        "deadline": date(2027, 12, 31),
        "update_source": "manual",
        "status": "active",
        "slot": 1,
        "position": 0,
        "created_at": datetime(2026, 11, 1),
        "updated_at": datetime(2026, 11, 1),
    }
    alembic_runner.insert_into("key_results", key_result)
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "key_results", key_result | {"id": "ffffffff-0000-0000-0000-000000000002"}
        )
    # A retired key result has no slot and frees its place.
    alembic_runner.insert_into(
        "key_results",
        key_result
        | {"id": "ffffffff-0000-0000-0000-000000000004", "status": "retired", "slot": None},
    )
    # The target must differ from the start value.
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "key_results",
            key_result | {"id": "ffffffff-0000-0000-0000-000000000003", "target": 120},
        )
    # An active key result without a slot breaks the pair rule.
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "key_results",
            key_result | {"id": "ffffffff-0000-0000-0000-000000000005", "slot": None},
        )


_MONTHLY_TABLES = {
    "monthly_focuses",
    "monthly_focus_entries",
    "focus_changes",
    "monthly_reviews",
    "monthly_review_snapshots",
}


def _monthly_focus_rows(alembic_runner: MigrationContext) -> None:
    """Insert a valid saved focus and entries to exercise constraints and cascades."""
    focus = "eeeeeeee-0000-0000-0000-000000000011"
    alembic_runner.insert_into(
        "monthly_focuses",
        {
            "id": focus,
            "user_id": _U1,
            "month": date(2030, 3, 1),
            "created_at": datetime(2030, 2, 1),
            "updated_at": datetime(2030, 2, 1),
        },
    )
    alembic_runner.insert_into(
        "monthly_focus_entries",
        {
            "id": "eeeeeeee-0000-0000-0000-000000000012",
            "focus_id": focus,
            "project_id": _LABEL,
            "name": "Home",
            "target": 0,
            "counts_from": date(2030, 3, 1),
            "position": 0,
            "created_at": datetime(2030, 2, 1),
        },
    )
    alembic_runner.insert_into(
        "monthly_reviews",
        {
            "id": "eeeeeeee-0000-0000-0000-000000000013",
            "user_id": _U1,
            "month": date(2030, 3, 1),
            "current_version": 1,
            "current_changed_at": datetime(2030, 4, 1),
            "created_at": datetime(2030, 4, 1),
        },
    )
    alembic_runner.insert_into(
        "monthly_review_snapshots",
        {
            "id": "eeeeeeee-0000-0000-0000-000000000014",
            "review_id": "eeeeeeee-0000-0000-0000-000000000013",
            "version": 1,
            "schema_version": 1,
            "payload": {},
            "values_written": [],
            "created_at": datetime(2030, 4, 1),
        },
    )
    alembic_runner.insert_into(
        "focus_changes",
        {
            "id": "eeeeeeee-0000-0000-0000-000000000020",
            "focus_id": focus,
            "kind": "add",
            "changed_on": date(2030, 3, 10),
            "batch_id": "eeeeeeee-0000-0000-0000-000000000021",
            "source": "user",
            "created_at": datetime(2030, 3, 10),
        },
    )


def test_0022_creates_only_monthly_tables_with_constraints_and_user_cascade(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0019")
    _seed_0019(alembic_runner)
    alembic_runner.migrate_up_to("0021")
    for n in (2, 3):
        alembic_runner.insert_into(
            "project_labels",
            {
                "id": f"cccccccc-0000-0000-0000-00000000000{n}",
                "user_id": _U1,
                "connection_id": _CONN,
                "remote_id": f"p{n}",
                "name": f"Theme {n}",
                "created_at": datetime(2030, 2, 1),
            },
        )
    before = set(inspect(alembic_engine).get_table_names())
    alembic_runner.migrate_up_to("0022")
    insp = inspect(alembic_engine)
    assert set(insp.get_table_names()) >= _MONTHLY_TABLES
    assert set(insp.get_table_names()) - before == _MONTHLY_TABLES

    for table in ("monthly_focuses", "monthly_reviews"):
        uniques = [set(u["column_names"]) for u in insp.get_unique_constraints(table)]
        assert {"user_id", "month"} in uniques
    entry_uniques = [
        set(u["column_names"]) for u in insp.get_unique_constraints("monthly_focus_entries")
    ]
    assert {"focus_id", "project_id"} in entry_uniques
    snapshot_uniques = [
        set(u["column_names"]) for u in insp.get_unique_constraints("monthly_review_snapshots")
    ]
    assert {"review_id", "version"} in snapshot_uniques
    user_cascades = [
        key
        for table in ("monthly_focuses", "monthly_reviews")
        for key in insp.get_foreign_keys(table)
        if key["constrained_columns"] == ["user_id"]
    ]
    assert len(user_cascades) == 2
    assert all(key["options"].get("ondelete") == "CASCADE" for key in user_cascades)

    _monthly_focus_rows(alembic_runner)
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "monthly_focuses",
            {
                "id": "eeeeeeee-0000-0000-0000-000000000022",
                "user_id": _U1,
                "month": date(2030, 3, 1),
                "created_at": datetime(2030, 2, 1),
                "updated_at": datetime(2030, 2, 1),
            },
        )
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "monthly_reviews",
            {
                "id": "eeeeeeee-0000-0000-0000-000000000023",
                "user_id": _U1,
                "month": date(2030, 3, 1),
                "current_version": 1,
                "current_changed_at": datetime(2030, 4, 1),
                "created_at": datetime(2030, 4, 1),
            },
        )
    invalid_entry = {
        "id": "eeeeeeee-0000-0000-0000-000000000015",
        "focus_id": "eeeeeeee-0000-0000-0000-000000000011",
        "project_id": _LABEL,
        "name": "Duplicate",
        "counts_from": date(2030, 3, 1),
        "position": 1,
        "created_at": datetime(2030, 2, 1),
    }
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into("monthly_focus_entries", invalid_entry | {"target": -1})
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into("monthly_focus_entries", invalid_entry | {"target": None})
    for n, target, project_number in ((16, None, 2), (17, 0, 3)):
        alembic_runner.insert_into(
            "monthly_focus_entries",
            invalid_entry
            | {
                "id": f"eeeeeeee-0000-0000-0000-0000000000{n}",
                "project_id": f"cccccccc-0000-0000-0000-00000000000{project_number}",
                "target": target,
            },
        )
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "monthly_focus_entries",
            invalid_entry
            | {
                "id": "eeeeeeee-0000-0000-0000-000000000018",
                "project_id": "cccccccc-0000-0000-0000-000000000003",
                "left_on": date(2030, 3, 20),
                "left_reason": None,
            },
        )
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "monthly_review_snapshots",
            {
                "id": "eeeeeeee-0000-0000-0000-000000000019",
                "review_id": "eeeeeeee-0000-0000-0000-000000000013",
                "version": 1,
                "schema_version": 1,
                "payload": {},
                "values_written": [],
                "created_at": datetime(2030, 4, 1),
            },
        )

    with alembic_engine.connect() as conn:
        conn.exec_driver_sql("PRAGMA foreign_keys=ON")
        conn.exec_driver_sql(f"delete from users where id = '{_U1}'")
        conn.commit()
        for table in _MONTHLY_TABLES:
            assert conn.exec_driver_sql(f"select count(*) from {table}").scalar() == 0


def test_0022_preserves_existing_month_data_and_downgrade_drops_only_new_tables(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0019")
    _seed_0019(alembic_runner)
    alembic_runner.migrate_up_to("0021")
    month_goal = "eeeeeeee-0000-0000-0000-000000000024"
    plan_id = "eeeeeeee-0000-0000-0000-000000000025"
    review_id = "eeeeeeee-0000-0000-0000-000000000026"
    alembic_runner.insert_into(
        "goals",
        _goal(
            month_goal,
            period_type="month",
            period_start=date(2030, 3, 1),
            title="Old monthly goal",
        ),
    )
    alembic_runner.insert_into(
        "plans",
        {
            "id": plan_id,
            "user_id": _U1,
            "period_type": "month",
            "period_start": date(2030, 3, 1),
            "title": "March",
            "summary": "",
        },
    )
    alembic_runner.insert_into(
        "period_reviews",
        {
            "id": review_id,
            "user_id": _U1,
            "plan_id": plan_id,
            "generated_at": datetime(2030, 4, 1),
            "planned_count": 1,
            "completed_count": 1,
            "carried_over": [{"name": "A"}],
            "items": [{"name": "B"}],
        },
    )
    with alembic_engine.connect() as conn:
        conn.exec_driver_sql(
            "update users set checklists = ? where id = ?",
            ('{"month":"kept"}', _U1),
        )
        conn.commit()
    before_tables = set(inspect(alembic_engine).get_table_names())
    with alembic_engine.connect() as conn:
        before = {
            "goal": conn.exec_driver_sql(
                "select id, period_start, title from goals where id = ?", (month_goal,)
            ).fetchone(),
            "review": conn.exec_driver_sql(
                "select id, plan_id, items from period_reviews where id = ?", (review_id,)
            ).fetchone(),
            "checklists": conn.exec_driver_sql(
                "select checklists from users where id = ?", (_U1,)
            ).scalar(),
        }

    alembic_runner.migrate_up_to("0022")
    with alembic_engine.connect() as conn:
        assert (
            conn.exec_driver_sql(
                "select id, period_start, title from goals where id = ?", (month_goal,)
            ).fetchone()
            == before["goal"]
        )
        assert (
            conn.exec_driver_sql(
                "select id, plan_id, items from period_reviews where id = ?", (review_id,)
            ).fetchone()
            == before["review"]
        )
        assert (
            conn.exec_driver_sql("select checklists from users where id = ?", (_U1,)).scalar()
            == before["checklists"]
        )
    alembic_runner.migrate_down_one()
    assert set(inspect(alembic_engine).get_table_names()) == before_tables
    with alembic_engine.connect() as conn:
        assert (
            conn.exec_driver_sql(
                "select id, period_start, title from goals where id = ?", (month_goal,)
            ).fetchone()
            == before["goal"]
        )
        assert (
            conn.exec_driver_sql(
                "select id, plan_id, items from period_reviews where id = ?", (review_id,)
            ).fetchone()
            == before["review"]
        )


_OLD_GOAL_COLUMNS = (
    "id, user_id, parent_id, period_type, period_start, title, description, criteria, status"
)


def _goal(goal_id: str, **over: object) -> dict[str, object]:
    return {
        "id": goal_id,
        "user_id": _U1,
        "parent_id": None,
        "period_type": "year",
        "period_start": date(2026, 1, 1),
        "title": f"Goal {goal_id[-1]}",
        "description": "",
        "criteria": "",
        "status": "active",
    } | over


def _seed_0020(alembic_runner: MigrationContext) -> None:
    """Year, month and week goals, linked tasks, a plan and a stored review, as 0019 leaves them."""
    alembic_runner.insert_into("users", {"id": _U1} | _USER)
    year_active = "eeeeeeee-0000-0000-0000-000000000001"
    year_dropped = "eeeeeeee-0000-0000-0000-000000000002"
    year_done = "eeeeeeee-0000-0000-0000-000000000003"
    month_goal = "eeeeeeee-0000-0000-0000-000000000004"
    week_goal = "eeeeeeee-0000-0000-0000-000000000005"
    alembic_runner.insert_into(
        "goals", _goal(year_active, title="Open source", criteria="Two talks and 100 stars")
    )
    alembic_runner.insert_into(
        "goals", _goal(year_dropped, title="Give up running", status="dropped")
    )
    alembic_runner.insert_into("goals", _goal(year_done, title="Read books", status="done"))
    alembic_runner.insert_into(
        "goals",
        _goal(
            month_goal,
            period_type="month",
            period_start=date(2026, 3, 1),
            title="Run 25 km",
            parent_id=year_active,
        ),
    )
    alembic_runner.insert_into(
        "goals",
        _goal(
            week_goal,
            period_type="week",
            period_start=date(2026, 3, 2),
            title="Run twice",
            parent_id=month_goal,
        ),
    )
    for n, goal in ((1, year_active), (2, month_goal)):
        alembic_runner.insert_into(
            "tasks",
            {
                "id": f"{_TASK[:-1]}{n}",
                "user_id": _U1,
                "connection_id": _CONN,
                "remote_id": f"t{n}",
                "title": f"Task {n}",
                "description": "",
                "status": "open",
                "all_day": False,
                "labels": [],
                "remote_version": "v1",
                "sync_state": "synced",
                "goal_id": goal,
            },
        )
    plan = "22222222-0000-0000-0000-000000000009"
    alembic_runner.insert_into(
        "plans",
        {
            "id": plan,
            "user_id": _U1,
            "period_type": "month",
            "period_start": date(2026, 3, 1),
            "title": "March",
            "summary": "",
        },
    )
    alembic_runner.insert_into(
        "period_reviews",
        {
            "id": "eeeeeeee-0000-0000-0000-000000000009",
            "user_id": _U1,
            "plan_id": plan,
            "generated_at": datetime(2026, 4, 1),
            "planned_count": 1,
            "completed_count": 0,
            "carried_over": [],
            "items": [],
        },
    )


def test_0020_keeps_every_existing_goal_and_review(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0019")
    _seed_0020(alembic_runner)
    with alembic_engine.connect() as conn:
        conn.exec_driver_sql("PRAGMA foreign_keys=ON")
        goals_before = conn.exec_driver_sql(
            f"select {_OLD_GOAL_COLUMNS} from goals order by id"
        ).fetchall()
        month_week_before = conn.exec_driver_sql(
            f"select {_OLD_GOAL_COLUMNS} from goals where period_type in ('month', 'week') "
            "order by id"
        ).fetchall()
        links_before = conn.exec_driver_sql(
            "select id, goal_id from tasks where goal_id is not null order by id"
        ).fetchall()
        reviews_before = conn.exec_driver_sql(
            "select id, plan_id, planned_count, completed_count, carried_over, items "
            "from period_reviews order by id"
        ).fetchall()

    alembic_runner.migrate_up_to("0020")

    with alembic_engine.connect() as conn:
        conn.exec_driver_sql("PRAGMA foreign_keys=ON")
        assert conn.exec_driver_sql("select count(*) from goals").scalar() == 5
        assert conn.exec_driver_sql("select count(*) from key_results").scalar() == 0
        goals_after = conn.exec_driver_sql(
            f"select {_OLD_GOAL_COLUMNS} from goals order by id"
        ).fetchall()
        month_week_after = conn.exec_driver_sql(
            f"select {_OLD_GOAL_COLUMNS} from goals where period_type in ('month', 'week') "
            "order by id"
        ).fetchall()
        links_after = conn.exec_driver_sql(
            "select id, goal_id from tasks where goal_id is not null order by id"
        ).fetchall()
        reviews_after = conn.exec_driver_sql(
            "select id, plan_id, planned_count, completed_count, carried_over, items "
            "from period_reviews order by id"
        ).fetchall()
    # The ids, titles, criteria, parents and task links are all kept ...
    assert links_after == links_before
    assert reviews_after == reviews_before
    # ... the month and week rows are byte-equal ...
    assert month_week_after == month_week_before
    # ... the year rows keep everything but the dropped status.
    assert goals_after == [
        row if row[8] != "dropped" else row[:8] + ("retired",) for row in goals_before
    ]
    with alembic_engine.connect() as conn:
        retired = conn.exec_driver_sql(
            "select status, retired_at, retired_reason from goals where period_type = 'year' "
            "order by id"
        ).fetchall()
    assert retired == [
        ("active", None, None),
        ("retired", retired[1][1], "Dropped before annual planning"),
        ("done", None, None),
    ]
    assert retired[1][1] is not None  # retired_at is set
    # One migrated history row per changed or criteria-bearing year goal.
    with alembic_engine.connect() as conn:
        changes = conn.exec_driver_sql(
            "select goal_id, kind, source, old_value, new_value from plan_changes order by goal_id"
        ).fetchall()
    year_active = "eeeeeeee-0000-0000-0000-000000000001"
    year_dropped = "eeeeeeee-0000-0000-0000-000000000002"
    assert changes == [
        (year_active, "migrated", "migration", "active", "active"),
        (year_dropped, "migrated", "migration", "dropped", "retired"),
    ]


def test_0020_downgrade_restores_the_old_schema(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0019")
    _seed_0020(alembic_runner)
    alembic_runner.migrate_up_to("0020")
    alembic_runner.migrate_down_one()
    insp = inspect(alembic_engine)
    assert not {
        "key_results",
        "key_result_values",
        "key_result_themes",
        "plan_changes",
        "value_push_tokens",
    } & set(insp.get_table_names())
    columns = {c["name"] for c in insp.get_columns("goals")}
    assert not {"updated_at", "retired_at", "retired_reason", "position"} & columns
    with alembic_engine.connect() as conn:
        conn.exec_driver_sql("PRAGMA foreign_keys=ON")
        statuses = conn.exec_driver_sql(
            "select id, status from goals where period_type = 'year' order by id"
        ).fetchall()
        links = conn.exec_driver_sql(
            "select count(*) from tasks where goal_id is not null"
        ).scalar()
    assert statuses == [
        ("eeeeeeee-0000-0000-0000-000000000001", "active"),
        ("eeeeeeee-0000-0000-0000-000000000002", "dropped"),
        ("eeeeeeee-0000-0000-0000-000000000003", "done"),
    ]
    assert links == 2  # the goals and the task links are kept


def test_0024_drops_the_legacy_plan_and_review_tables(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0023")
    alembic_runner.insert_into("users", {"id": _U1} | _USER)
    alembic_runner.insert_into(
        "goals",
        {
            "id": "eeeeeeee-0000-0000-0000-000000000030",
            "user_id": _U1,
            "parent_id": None,
            "period_type": "year",
            "period_start": date(2026, 1, 1),
            "title": "Kept goal",
            "description": "",
            "criteria": "",
            "status": "active",
            "updated_at": datetime(2026, 1, 1),
            "retired_at": None,
            "retired_reason": None,
            "position": 0,
        },
    )
    plan = "eeeeeeee-0000-0000-0000-000000000031"
    alembic_runner.insert_into(
        "plans",
        {
            "id": plan,
            "user_id": _U1,
            "period_type": "month",
            "period_start": date(2026, 3, 1),
            "title": "Old plan",
            "summary": "",
        },
    )
    alembic_runner.insert_into(
        "period_reviews",
        {
            "id": "eeeeeeee-0000-0000-0000-000000000032",
            "user_id": _U1,
            "plan_id": plan,
            "generated_at": datetime(2026, 4, 1),
            "planned_count": 1,
            "completed_count": 0,
            "carried_over": [],
            "items": [],
        },
    )

    alembic_runner.migrate_up_to("0024")
    insp = inspect(alembic_engine)
    assert "plans" not in insp.get_table_names()
    assert "period_reviews" not in insp.get_table_names()
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select count(*) from goals").scalar() == 1

    alembic_runner.migrate_down_one()
    insp = inspect(alembic_engine)
    assert {"plans", "period_reviews"} <= set(insp.get_table_names())
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select count(*) from plans").scalar() == 0
        assert conn.exec_driver_sql("select count(*) from period_reviews").scalar() == 0


def test_0025_adds_the_key_result_kind_and_keeps_rows(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0024")
    alembic_runner.insert_into("users", {"id": _U1} | _USER)
    goal = "eeeeeeee-0000-0000-0000-000000000040"
    alembic_runner.insert_into(
        "goals",
        {
            "id": goal,
            "user_id": _U1,
            "parent_id": None,
            "period_type": "year",
            "period_start": date(2026, 1, 1),
            "title": "Goal",
            "description": "",
            "criteria": "",
            "status": "active",
            "updated_at": datetime(2026, 1, 1),
            "retired_at": None,
            "retired_reason": None,
            "position": 0,
        },
    )
    result = "ffffffff-0000-0000-0000-000000000040"
    alembic_runner.insert_into(
        "key_results",
        {
            "id": result,
            "user_id": _U1,
            "goal_id": goal,
            "year": 2026,
            "metric": "Existing",
            "start_value": 0,
            "target": 10,
            "deadline": date(2026, 12, 31),
            "update_source": "manual",
            "status": "active",
            "slot": 1,
            "position": 0,
            "created_at": datetime(2026, 1, 1),
            "updated_at": datetime(2026, 1, 1),
        },
    )

    alembic_runner.migrate_up_to("0025")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("key_results")}
    assert "kind" in columns
    checks = {c["name"] for c in inspect(alembic_engine).get_check_constraints("key_results")}
    assert "ck_key_results_kind" in checks
    with alembic_engine.connect() as conn:
        assert (
            conn.exec_driver_sql(f"select kind from key_results where id = '{result}'").scalar()
            == "number"
        )
        conn.exec_driver_sql(f"update key_results set kind = 'yes_no' where id = '{result}'")
        conn.commit()
        assert (
            conn.exec_driver_sql(f"select kind from key_results where id = '{result}'").scalar()
            == "yes_no"
        )
    with pytest.raises(IntegrityError), alembic_engine.connect() as conn:
        conn.exec_driver_sql(f"update key_results set kind = 'other' where id = '{result}'")
        conn.commit()

    alembic_runner.migrate_down_one()
    assert "kind" not in {c["name"] for c in inspect(alembic_engine).get_columns("key_results")}


def test_0026_drops_the_value_push_tokens(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0025")
    alembic_runner.insert_into("users", {"id": _U1} | _USER)
    alembic_runner.insert_into(
        "value_push_tokens",
        {
            "id": "eeeeeeee-0000-0000-0000-000000000050",
            "user_id": _U1,
            "token_hash": "a" * 64,
            "hint": "abcd",
            "created_at": datetime(2026, 1, 1),
            "last_used_at": None,
        },
    )

    alembic_runner.migrate_up_to("0026")
    assert "value_push_tokens" not in inspect(alembic_engine).get_table_names()
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select count(*) from users").scalar() == 1

    alembic_runner.migrate_down_one()
    assert "value_push_tokens" in inspect(alembic_engine).get_table_names()
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select count(*) from value_push_tokens").scalar() == 0


def test_0028_adds_an_empty_uid_to_cached_events(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0028")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("calendar_entries")}
    assert "uid" in columns
    alembic_runner.migrate_down_one()
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("calendar_entries")}
    assert "uid" not in columns


def test_0029_drops_the_update_source_and_keeps_every_key_result(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0028")
    alembic_runner.insert_into("users", {"id": _U1} | _USER)
    goal = "eeeeeeee-0000-0000-0000-000000000060"
    alembic_runner.insert_into(
        "goals",
        {
            "id": goal,
            "user_id": _U1,
            "parent_id": None,
            "period_type": "year",
            "period_start": date(2026, 1, 1),
            "title": "Goal",
            "description": "",
            "criteria": "",
            "status": "active",
            "updated_at": datetime(2026, 1, 1),
            "retired_at": None,
            "retired_reason": None,
            "position": 0,
        },
    )
    results = {
        "ffffffff-0000-0000-0000-000000000061": ("manual", 1),
        "ffffffff-0000-0000-0000-000000000062": ("automatic", 2),
    }
    for result, (source, slot) in results.items():
        alembic_runner.insert_into(
            "key_results",
            {
                "id": result,
                "user_id": _U1,
                "goal_id": goal,
                "year": 2026,
                "metric": f"Metric {slot}",
                "kind": "number",
                "start_value": 0,
                "target": 10,
                "deadline": date(2026, 12, 31),
                "update_source": source,
                "status": "active",
                "slot": slot,
                "position": slot - 1,
                "created_at": datetime(2026, 1, 1),
                "updated_at": datetime(2026, 1, 1),
            },
        )

    alembic_runner.migrate_up_to("0029")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("key_results")}
    assert "update_source" not in columns
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select count(*) from key_results").scalar() == 2
        assert (
            conn.exec_driver_sql("select count(*) from key_results where slot is not null").scalar()
            == 2
        )

    alembic_runner.migrate_down_one()
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("key_results")}
    assert "update_source" in columns
    with alembic_engine.connect() as conn:
        sources = conn.exec_driver_sql("select distinct update_source from key_results").all()
    assert [row[0] for row in sources] == ["manual"]


def test_the_head_revision_follows_0026() -> None:
    from alembic.config import Config
    from alembic.script import ScriptDirectory

    config = Config()
    config.set_main_option("script_location", str(Path(__file__).parents[2] / "migrations"))
    script = ScriptDirectory.from_config(config)
    assert script.get_current_head() == "0040"
    assert script.get_revision("0040").down_revision == "0039"
    assert script.get_revision("0039").down_revision == "0038"
    assert script.get_revision("0038").down_revision == "0037"
    assert script.get_revision("0037").down_revision == "0036"
    assert script.get_revision("0036").down_revision == "0035"
    assert script.get_revision("0035").down_revision == "0034"
    assert script.get_revision("0034").down_revision == "0033"
    assert script.get_revision("0033").down_revision == "0032"
    assert script.get_revision("0032").down_revision == "0031"
    assert script.get_revision("0031").down_revision == "0030"
    assert script.get_revision("0030").down_revision == "0029"
    revision = script.get_revision("0029")
    assert revision is not None
    assert revision.down_revision == "0028"
    assert script.get_revision("0028").down_revision == "0027"
    assert script.get_revision("0027").down_revision == "0026"
    assert script.get_revision("0026").down_revision == "0025"
    assert script.get_revision("0025").down_revision == "0024"
    assert script.get_revision("0024").down_revision == "0023"
    assert script.get_revision("0023").down_revision == "0022"
    assert script.get_revision("0022").down_revision == "0021"
    assert script.get_revision("0021").down_revision == "0020"
    # Feature 006 owns 0020, and 0020 follows 0019.
    assert script.get_revision("0020").down_revision == "0019"


def test_0023_creates_review_notes_with_scope_indexes(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0019")
    _seed_0019(alembic_runner)
    alembic_runner.migrate_up_to("0022")
    before = set(inspect(alembic_engine).get_table_names())
    alembic_runner.migrate_up_to("0023")
    insp = inspect(alembic_engine)
    assert set(insp.get_table_names()) - before == {"review_notes"}
    indexes = {i["name"]: i for i in insp.get_indexes("review_notes")}
    assert indexes["uq_review_notes_year"]["unique"] == 1
    assert indexes["uq_review_notes_year"]["column_names"] == ["user_id", "year"]
    assert indexes["uq_review_notes_goal"]["unique"] == 1
    assert indexes["uq_review_notes_goal"]["column_names"] == ["user_id", "goal_id"]
    ondelete = {
        key["constrained_columns"][0]: key["options"].get("ondelete")
        for key in insp.get_foreign_keys("review_notes")
    }
    assert ondelete == {"user_id": "CASCADE", "goal_id": "CASCADE"}

    goal = "eeeeeeee-0000-0000-0000-000000000023"
    alembic_runner.insert_into(
        "goals",
        {
            "id": goal,
            "user_id": _U1,
            "parent_id": None,
            "period_type": "year",
            "period_start": date(2025, 1, 1),
            "title": "A goal",
            "description": "",
            "criteria": "",
            "status": "active",
            "updated_at": datetime(2025, 1, 1),
            "retired_at": None,
            "retired_reason": None,
            "position": 0,
        },
    )
    note = {
        "user_id": _U1,
        "year": 2025,
        "body": "A year.",
        "created_at": datetime(2026, 1, 1),
        "updated_at": datetime(2026, 1, 1),
    }
    alembic_runner.insert_into(
        "review_notes", note | {"id": "eeeeeeee-0000-0000-0000-000000000024", "goal_id": None}
    )
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "review_notes",
            note | {"id": "eeeeeeee-0000-0000-0000-000000000025", "goal_id": None},
        )
    alembic_runner.insert_into(
        "review_notes",
        note | {"id": "eeeeeeee-0000-0000-0000-000000000026", "goal_id": goal},
    )
    with pytest.raises(IntegrityError):
        alembic_runner.insert_into(
            "review_notes",
            note | {"id": "eeeeeeee-0000-0000-0000-000000000027", "goal_id": goal},
        )
    for n, body in ((28, ""), (29, "x" * 2001)):
        with pytest.raises(IntegrityError):
            alembic_runner.insert_into(
                "review_notes",
                note
                | {
                    "id": f"eeeeeeee-0000-0000-0000-0000000000{n}",
                    "goal_id": None,
                    "year": 2024,
                    "body": body,
                },
            )
    with alembic_engine.connect() as conn:
        conn.exec_driver_sql("PRAGMA foreign_keys=ON")
        conn.exec_driver_sql(f"delete from goals where id = '{goal}'")
        conn.commit()
        assert conn.exec_driver_sql("select count(*) from review_notes").scalar() == 1
        conn.exec_driver_sql(f"delete from users where id = '{_U1}'")
        conn.commit()
        assert conn.exec_driver_sql("select count(*) from review_notes").scalar() == 0
    alembic_runner.migrate_down_one()
    assert "review_notes" not in inspect(alembic_engine).get_table_names()


def test_the_head_revision_is_0027_and_it_follows_0026() -> None:
    from alembic.config import Config
    from alembic.script import ScriptDirectory

    config = Config()
    config.set_main_option("script_location", str(Path(__file__).parents[2] / "migrations"))
    script = ScriptDirectory.from_config(config)
    assert script.get_current_head() == "0040"
    assert script.get_revision("0040").down_revision == "0039"
    assert script.get_revision("0036").down_revision == "0035"
    assert script.get_revision("0035").down_revision == "0034"
    assert script.get_revision("0034").down_revision == "0033"
    assert script.get_revision("0033").down_revision == "0032"
    assert script.get_revision("0032").down_revision == "0031"
    assert script.get_revision("0031").down_revision == "0030"
    assert script.get_revision("0030").down_revision == "0029"
    revision = script.get_revision("0029")
    assert revision is not None
    assert revision.down_revision == "0028"
    assert script.get_revision("0028").down_revision == "0027"
    assert script.get_revision("0027").down_revision == "0026"


def test_0030_adds_the_default_event_calendar_and_keeps_users(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0029")
    alembic_runner.insert_into("users", {"id": "11111111-1111-1111-1111-111111111111"} | _USER)
    alembic_runner.migrate_up_to("0030")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("users")}
    assert "default_event_container_id" in columns
    with alembic_engine.connect() as conn:
        value = conn.execute(text("SELECT default_event_container_id FROM users")).scalar_one()
    assert value is None
    alembic_runner.migrate_down_to("0029")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("users")}
    assert "default_event_container_id" not in columns


def test_0039_adds_the_api_keys_table_and_drops_it_again(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0038")
    assert "api_keys" not in inspect(alembic_engine).get_table_names()
    alembic_runner.migrate_up_to("0039")
    insp = inspect(alembic_engine)
    assert "api_keys" in insp.get_table_names()
    columns = {c["name"] for c in insp.get_columns("api_keys")}
    assert {"user_id", "name", "prefix", "token_hash", "last_used_at"} <= columns
    uniques = [set(u["column_names"]) for u in insp.get_unique_constraints("api_keys")]
    assert {"token_hash"} in uniques  # a key is found by its digest, and two keys never share one
    alembic_runner.migrate_down_to("0038")
    assert "api_keys" not in inspect(alembic_engine).get_table_names()


def test_0038_adds_the_event_reminder_with_15_minutes_for_every_user(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0037")
    alembic_runner.insert_into("users", {"id": "11111111-1111-1111-1111-111111111111"} | _USER)
    alembic_runner.migrate_up_to("0038")
    with alembic_engine.connect() as conn:
        value = conn.execute(text("SELECT event_reminder_minutes FROM users")).scalar_one()
    assert value == 15
    alembic_runner.migrate_down_to("0037")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("users")}
    assert "event_reminder_minutes" not in columns


def _fill(engine: Engine, table: str, **given: object) -> dict[str, object]:
    """A row of ``table``: the given columns, and a plain value for every other required one."""
    row: dict[str, object] = {}
    for column in inspect(engine).get_columns(table):
        name = column["name"]
        if name in given:
            row[name] = given[name]
            continue
        if column["nullable"] or column["default"] is not None:
            continue
        kind = str(column["type"]).upper()
        if "BOOL" in kind:
            row[name] = False
        elif "INT" in kind:
            row[name] = 0
        elif "DATETIME" in kind or "TIMESTAMP" in kind:
            row[name] = datetime(2030, 3, 5, 10)
        elif "DATE" in kind:
            row[name] = date(2030, 3, 5)
        elif "JSON" in kind:
            row[name] = "[]"
        elif kind == "CHAR(32)":
            row[name] = uuid.uuid4().hex
        else:
            row[name] = "x"
    return row


def test_0037_repairs_the_numbers_of_a_week_reviewed_after_a_milestone_closed(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0036")
    user = uuid.uuid4().hex
    plan = uuid.uuid4().hex
    tasks = [uuid.uuid4().hex for _ in range(5)]
    # Task 0..2 are done and 3..4 are open. The review stored 2 committed and 2 done, because
    # the closed milestone had returned the others to the theme.
    for i, task in enumerate(tasks):
        alembic_runner.insert_into(
            "tasks",
            _fill(
                alembic_engine,
                "tasks",
                id=task,
                status="done" if i < 3 else "open",
                sync_state="synced",
            ),
        )
    alembic_runner.insert_into(
        "weekly_plans",
        _fill(
            alembic_engine,
            "weekly_plans",
            id=plan,
            user_id=user,
            week_start=date(2030, 3, 4),
            status="committed",
            reviewed_at=datetime(2030, 3, 12, 9),
        ),
    )
    alembic_runner.insert_into(
        "weekly_plan_projects",
        _fill(
            alembic_engine,
            "weekly_plan_projects",
            id=uuid.uuid4().hex,
            plan_id=plan,
            committed_task_ids=[str(uuid.UUID(t)) for t in tasks],
            reviewed_committed=2,
            reviewed_done=2,
        ),
    )

    def category(task: str, reason: str, name: str = "off_plan") -> None:
        alembic_runner.insert_into(
            "task_categories",
            _fill(
                alembic_engine,
                "task_categories",
                id=uuid.uuid4().hex,
                user_id=user,
                task_id=task,
                completed_on=date(2030, 3, 6),
                category=name,
                reason=reason,
                unsorted=False,
            ),
        )

    category(tasks[0], "committed_milestone", "goal_aligned")
    category(tasks[2], "theme")  # committed, but done in the theme after the close
    stranger = uuid.uuid4().hex
    category(stranger, "theme")  # never planned: stays off-plan
    alembic_runner.insert_into(
        "weekly_metrics",
        _fill(
            alembic_engine,
            "weekly_metrics",
            id=uuid.uuid4().hex,
            user_id=user,
            week_start=date(2030, 3, 4),
        ),
    )
    alembic_runner.migrate_up_to("0037")
    with alembic_engine.connect() as conn:
        counts = conn.execute(
            text("SELECT reviewed_committed, reviewed_done FROM weekly_plan_projects")
        ).one()
        kept: dict[str, str] = {
            str(task_id): str(value)
            for task_id, value in conn.execute(
                text("SELECT task_id, category || ':' || reason FROM task_categories")
            )
        }
        metrics = conn.execute(text("SELECT count(*) FROM weekly_metrics")).scalar_one()
    assert tuple(counts) == (5, 3)
    assert kept[tasks[2]] == "goal_aligned:committed_milestone"
    assert kept[stranger] == "off_plan:theme"
    assert metrics == 0  # the trends make the week again
    alembic_runner.migrate_down_to("0036")  # nothing to undo


def test_0036_adds_the_entry_description(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0035")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("calendar_entries")}
    assert "description" not in columns
    alembic_runner.migrate_up_to("0036")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("calendar_entries")}
    assert "description" in columns
    alembic_runner.migrate_down_to("0035")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("calendar_entries")}
    assert "description" not in columns


def test_0035_adds_the_weekly_metrics_table(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0034")
    assert "weekly_metrics" not in inspect(alembic_engine).get_table_names()
    alembic_runner.migrate_up_to("0035")
    names = inspect(alembic_engine).get_table_names()
    assert "weekly_metrics" in names
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("weekly_metrics")}
    assert {"user_id", "week_start", "tasks_done", "goal_aligned", "off_plan"} <= columns
    alembic_runner.migrate_down_to("0034")
    assert "weekly_metrics" not in inspect(alembic_engine).get_table_names()


def test_0034_adds_the_seen_hints_and_keeps_users(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0033")
    alembic_runner.insert_into("users", {"id": "11111111-1111-1111-1111-111111111111"} | _USER)
    alembic_runner.migrate_up_to("0034")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("users")}
    assert "seen_hints" in columns
    with alembic_engine.connect() as conn:
        value = conn.execute(text("SELECT seen_hints FROM users")).scalar_one()
    assert value in ("[]", [])
    alembic_runner.migrate_down_to("0033")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("users")}
    assert "seen_hints" not in columns


def test_0033_adds_the_work_flag_and_keeps_labels(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0032")
    user = "11111111-1111-1111-1111-111111111111"
    alembic_runner.insert_into("users", {"id": user} | _USER)
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("project_labels")}
    assert "is_work" not in columns
    alembic_runner.migrate_up_to("0033")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("project_labels")}
    assert "is_work" in columns
    alembic_runner.migrate_down_to("0032")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("project_labels")}
    assert "is_work" not in columns


def test_0032_adds_the_event_invitees_and_keeps_users(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0031")
    alembic_runner.insert_into("users", {"id": "11111111-1111-1111-1111-111111111111"} | _USER)
    alembic_runner.migrate_up_to("0032")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("users")}
    assert "event_invitees" in columns
    with alembic_engine.connect() as conn:
        value = conn.execute(text("SELECT event_invitees FROM users")).scalar_one()
    assert value in ("[]", [])
    alembic_runner.migrate_down_to("0031")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("users")}
    assert "event_invitees" not in columns


def test_0027_adds_checklist_source_paths_and_keeps_users(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0026")
    alembic_runner.insert_into("users", {"id": "11111111-1111-1111-1111-111111111111"} | _USER)
    alembic_runner.migrate_up_to("0027")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("users")}
    assert "checklist_sources" in columns
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select checklist_sources from users").scalar() in ("{}", {})
    alembic_runner.migrate_down_one()
    assert "checklist_sources" not in {
        c["name"] for c in inspect(alembic_engine).get_columns("users")
    }
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select count(*) from users").scalar() == 1


def test_0040_adds_the_configured_password_hash(
    alembic_runner: MigrationContext, alembic_engine: Engine
) -> None:
    alembic_runner.migrate_up_to("0039")
    alembic_runner.insert_into("users", {"id": "11111111-1111-1111-1111-111111111111"} | _USER)
    alembic_runner.migrate_up_to("0040")
    with alembic_engine.connect() as conn:
        assert conn.exec_driver_sql("select config_password_hash from users").scalar() is None
    alembic_runner.migrate_down_to("0039")
    columns = {c["name"] for c in inspect(alembic_engine).get_columns("users")}
    assert "config_password_hash" not in columns
