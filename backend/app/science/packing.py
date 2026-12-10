"""Todas as builds de um campeão num patch em um único bloco comprimido.

Com as builds dos 10 jogadores de cada partida, um documento por build passaria
da cota gratuita do Firestore. Assim são ~170 documentos por patch.
"""

import json
import logging
import zlib
from collections import Counter
from typing import Any

from app.science.aggregate import LATER_SLOTS, BuildStats

logger = logging.getLogger(__name__)

# Ordens de habilidade e páginas de runas são quase uma por partida: guarda só
# as mais usadas de cada build.
MAX_VARIANTS = 40
MAX_BYTES = 900_000  # o documento do Firestore vai até 1 MiB


def _top(counter: Counter[Any]) -> dict[str, int]:
    return {str(k): v for k, v in counter.most_common(MAX_VARIANTS)}


def _ints(data: dict[str, int]) -> Counter[int]:
    return Counter({int(k): v for k, v in data.items()})


def pack(builds: list[BuildStats]) -> bytes:
    def encode(chosen: list[BuildStats]) -> bytes:
        rows = [
            [b.role, *b.core, b.games, b.wins, _top(b.thirds), _top(b.boots), _top(b.skills),
             _top(b.keystones), _top(b.runes), {p: [g, b.player_wins[p]] for p, g in b.players.items()},
             [_top(c) for c in b.later]]
            for b in chosen
        ]
        return zlib.compress(json.dumps(rows, separators=(",", ":")).encode(), 9)

    data, min_games = encode(builds), 1
    while len(data) > MAX_BYTES:  # não cabe: saem as builds menos jogadas
        min_games += 1
        logger.warning("Builds demais num campeão: ficam só as com %d+ partidas", min_games)
        data = encode([b for b in builds if b.games >= min_games])
    return data


def unpack(patch: str, champion_id: int, data: bytes) -> list[BuildStats]:
    builds: list[BuildStats] = []
    for role, first, second, games, wins, thirds, boots, skills, keystones, runes, *rest \
            in json.loads(zlib.decompress(data)):
        # Colunas que vieram depois: blocos gravados até 2026-12-10 podem não ter
        # os jogadores nem o 4º ao 6º item.
        players = rest[0] if rest else {}
        later = rest[1] if len(rest) > 1 else []
        builds.append(BuildStats(
            patch, champion_id, role, (first, second), games, wins, _ints(thirds), _ints(boots),
            Counter(skills), _ints(keystones), Counter(runes),
            Counter({p: g for p, (g, _) in players.items()}),
            Counter({p: w for p, (_, w) in players.items()}),
            [_ints(later[i]) if i < len(later) else Counter() for i in range(LATER_SLOTS)],
        ))
    return builds


def merge_builds(saved: list[BuildStats], new: list[BuildStats]) -> list[BuildStats]:
    merged: dict[str, BuildStats] = {}
    for b in saved + new:
        merged.setdefault(b.key, BuildStats(b.patch, b.champion_id, b.role, b.core)).merge(b)
    return list(merged.values())
