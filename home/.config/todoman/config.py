from __future__ import annotations

import os
from collections.abc import Iterator
from datetime import date, datetime
from typing import Any

import click

path = "~/.local/share/calendars/*"

# Must match a calendar name.
default_list = "personal"

date_format = "%Y-%m-%d"

time_format = "%H:%M"

dt_separator = " "

default_priority = 5

default_due = 0

startofweek = 0

color = "auto"

startable = True

show_completed = False

humanize = True


_original_style = click.style


def _mocha_style(text: str, **kwargs: Any) -> str:
    color_map: dict[str, tuple[int, int, int]] = {
        "magenta": (203, 166, 247),
        "red": (243, 139, 168),
        "yellow": (249, 226, 175),
        "white": (186, 194, 222),
    }

    fg = kwargs.get("fg")
    if isinstance(fg, str) and fg in color_map:
        kwargs["fg"] = color_map[fg]

    return _original_style(text, **kwargs)


click.style = _mocha_style  # ty: ignore[invalid-assignment]


# Todoman sorts undated tasks first and due dates farthest first.
if os.environ.get("TODOMAN_DISABLE_CUSTOM_LIST") != "1":
    from todoman.model import Database, Todo

    NO_PRIORITY = 10_000
    NO_DUE = (1, float("inf"))
    NO_CREATED = float("inf")

    _original_todos = Database.todos

    def _priority_value(todo: Todo) -> int:
        priority = getattr(todo, "priority", 0)
        if isinstance(priority, int) and priority > 0:
            return priority
        return NO_PRIORITY

    def _timestamp(value: date | datetime | None) -> float | None:
        if isinstance(value, datetime):
            return value.timestamp()
        if isinstance(value, date):
            return datetime(value.year, value.month, value.day).timestamp()
        return None

    def _due_value(todo: Todo) -> tuple[int, float]:
        timestamp = _timestamp(getattr(todo, "due", None))
        if timestamp is not None:
            return (0, timestamp)
        return NO_DUE

    def _urgency_key(todo: Todo) -> tuple[Any, ...]:
        created = _timestamp(getattr(todo, "created_at", None)) or NO_CREATED
        list_name = getattr(getattr(todo, "list", None), "name", "")
        return (
            _priority_value(todo),
            _due_value(todo),
            created,
            list_name,
            getattr(todo, "id", 0) or 0,
        )

    def _todos_by_urgency(self: Database, **kwargs: Any) -> Iterator[Todo]:
        todos = list(_original_todos(self, **kwargs))
        if not kwargs.get("sort"):
            todos.sort(key=_urgency_key)
        return iter(todos)

    Database.todos = _todos_by_urgency
