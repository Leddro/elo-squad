"""Páginas de runas: da partida (match-v5) para uma chave, e da chave para o app.

A chave guarda a página inteira num texto que serve de campo no Firestore:
    "8100-8112-8139-8138-8135_8300-8304-8347_5008-5008-5001"
    árvore principal + 4 runas _ árvore secundária + 2 runas _ 3 fragmentos
"""

from dataclasses import dataclass
from typing import Any

DDRAGON_IMG = "https://ddragon.leagueoflegends.com/cdn/img"
_STATMODS = "https://raw.communitydragon.org/latest/plugins/rcp-be-lol-game-data/global/default/v1/perk-images/statmods"

# Fragmentos (não estão no runesReforged.json do Data Dragon). Nomes do
# cliente em português; ícones do Community Dragon, como o cliente usa.
SHARDS: dict[int, tuple[str, str]] = {
    5008: ("Força Adaptativa", "statmodsadaptiveforceicon"),
    5005: ("Velocidade de Ataque", "statmodsattackspeedicon"),
    5007: ("Aceleração de Habilidade", "statmodscdrscalingicon"),
    5010: ("Velocidade de Movimento", "statmodsmovementspeedicon"),
    5001: ("Escalamento de Vida", "statmodshealthplusicon"),
    5011: ("Vida", "statmodshealthscalingicon"),
    5013: ("Tenacidade e Resistência a Lentidão", "statmodstenacityicon"),
    5002: ("Armadura", "statmodsarmoricon"),
    5003: ("Resistência Mágica", "statmodsmagicresicon"),
}
_SHARD_SLOTS = ("offense", "flex", "defense")


def page_key(perks: dict[str, Any] | None) -> str | None:
    """`participant["perks"]` → chave da página; None se vier incompleta."""
    if not perks:
        return None
    styles = perks.get("styles", [])
    if len(styles) < 2:
        return None
    primary = [s.get("perk") for s in styles[0].get("selections", [])]
    secondary = [s.get("perk") for s in styles[1].get("selections", [])]
    shards = [perks.get("statPerks", {}).get(slot) for slot in _SHARD_SLOTS]
    parts = [styles[0].get("style"), *primary, styles[1].get("style"), *secondary, *shards]
    if len(primary) != 4 or len(secondary) != 2 or not all(isinstance(p, int) for p in parts):
        return None
    return (
        f"{styles[0]['style']}-{'-'.join(map(str, primary))}"
        f"_{styles[1]['style']}-{'-'.join(map(str, secondary))}"
        f"_{'-'.join(map(str, shards))}"
    )


@dataclass(frozen=True, slots=True)
class Rune:
    id: int
    name: str
    icon_url: str | None

    def to_json(self) -> dict[str, Any]:
        return {"id": self.id, "name": self.name, "iconUrl": self.icon_url}


class RuneCatalog:
    def __init__(self, runes: dict[int, Rune]) -> None:
        self._runes = runes

    @classmethod
    def from_ddragon(cls, data: list[dict[str, Any]]) -> "RuneCatalog":
        """`data` = runesReforged.json do Data Dragon (árvores e runas)."""
        runes: dict[int, Rune] = {
            shard_id: Rune(shard_id, name, f"{_STATMODS}/{icon}.png") for shard_id, (name, icon) in SHARDS.items()
        }
        for style in data:
            runes[style["id"]] = Rune(style["id"], style["name"], f"{DDRAGON_IMG}/{style['icon']}")
            for slot in style.get("slots", []):
                for r in slot.get("runes", []):
                    runes[r["id"]] = Rune(r["id"], r["name"], f"{DDRAGON_IMG}/{r['icon']}")
        return cls(runes)

    def get(self, rune_id: int) -> Rune:
        return self._runes.get(rune_id) or Rune(rune_id, str(rune_id), None)

    def page_json(self, key: str, games: int) -> dict[str, Any] | None:
        """Chave → o que o app mostra. None se a chave não tiver o formato esperado."""
        try:
            primary, secondary, shards = ([int(x) for x in part.split("-")] for part in key.split("_"))
        except ValueError:
            return None
        if len(primary) != 5 or len(secondary) != 3 or len(shards) != 3:
            return None
        return {
            "primaryStyle": self.get(primary[0]).to_json(),
            "primary": [self.get(r).to_json() for r in primary[1:]],  # 1ª = runa principal
            "secondaryStyle": self.get(secondary[0]).to_json(),
            "secondary": [self.get(r).to_json() for r in secondary[1:]],
            "shards": [self.get(r).to_json() for r in shards],
            "games": games,  # partidas da build com esta página
        }
