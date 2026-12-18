"""LifeStore em MEMÓRIA: aplica as mesmas operações de campo (app/social/store.py)."""

import copy
from typing import Any

from app.social.store import Changes, apply_changes


class InMemoryLifeStore:
    def __init__(self) -> None:
        self.states: dict[str, dict[str, Any]] = {}
        self.feeds: dict[str, dict[str, Any]] = {}
        self.state_writes = 0

    async def get_state(self, squad_id: str) -> dict[str, Any]:
        return copy.deepcopy(self.states.get(squad_id, {}))

    async def update_state(self, squad_id: str, changes: Changes) -> None:
        self.state_writes += 1
        apply_changes(self.states.setdefault(squad_id, {}), changes)

    async def get_feed(self, squad_id: str) -> dict[str, Any]:
        return copy.deepcopy(self.feeds.get(squad_id, {}))

    async def update_feed(self, squad_id: str, changes: Changes) -> None:
        apply_changes(self.feeds.setdefault(squad_id, {}), changes)

    def events(self, squad_id: str) -> list[dict[str, Any]]:
        """Eventos do feed, do mais novo para o mais velho."""
        events = self.feeds.get(squad_id, {}).get("events", {}).values()
        return sorted(events, key=lambda e: e["at"], reverse=True)
