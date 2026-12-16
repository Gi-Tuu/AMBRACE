"""Most recent prompt budget omissions, process-local and scoped by actor and character.

Capture IDs only during registered prompt assembly. Listing settings must not roll
probability again, bump a sticky window or record a simulated turn.
"""
from collections import OrderedDict
from contextlib import contextmanager
from contextvars import ContextVar

_current = ContextVar("setting_usage", default=None)
_recent = OrderedDict()


@contextmanager
def capture_omissions(user_id, character_id):
    report = {"world": set(), "lorebook": set()}
    token = _current.set(report)
    try:
        yield
        if user_id and character_id:
            key = (user_id, character_id)
            _recent[key] = report
            _recent.move_to_end(key)
            if len(_recent) > 256:
                _recent.popitem(last=False)
    finally:
        _current.reset(token)


def omitted(section, rows):
    report = _current.get()
    if report is not None:
        report[section].update(row.id for row in rows)


def last_omissions(user_id, character_id):
    return _recent.get((user_id, character_id), {"world": set(), "lorebook": set()})
