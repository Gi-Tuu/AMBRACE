"""Explicit fixture patches for orchestration and the groups it invokes."""
def _patch_chat_dependency(monkeypatch, name, value):
    from app.application import chat_service, chat_store, chat_settlement, chat_tooling
    for owner in (chat_service, chat_store, chat_settlement, chat_tooling):
        if hasattr(owner, name):
            monkeypatch.setattr(owner, name, value)


def _patch_game_dependency(monkeypatch, name, value):
    from app.api import games
    from app.application import game_service
    for owner in (games, game_service):
        if hasattr(owner, name):
            monkeypatch.setattr(owner, name, value)
