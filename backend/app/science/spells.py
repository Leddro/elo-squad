"""Feitiços de invocador: do id da partida (match-v5) para nome e ícone."""

from dataclasses import dataclass
from typing import Any


@dataclass(frozen=True, slots=True)
class Spell:
    id: int
    name: str
    icon_url: str | None

    def to_json(self) -> dict[str, Any]:
        return {"id": self.id, "name": self.name, "iconUrl": self.icon_url}


class SpellCatalog:
    def __init__(self, spells: dict[int, Spell]) -> None:
        self._spells = spells

    @classmethod
    def from_ddragon(cls, data: dict[str, Any], cdn: str) -> "SpellCatalog":
        """`data` = summoner.json["data"] do Data Dragon; `cdn` = endereço da versão."""
        return cls({
            int(s["key"]): Spell(int(s["key"]), s["name"], f"{cdn}/img/spell/{s['image']['full']}")
            for s in data.values()
        })

    def get(self, spell_id: int) -> Spell:
        return self._spells.get(spell_id) or Spell(spell_id, str(spell_id), None)
