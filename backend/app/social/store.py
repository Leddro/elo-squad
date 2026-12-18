"""Persistência da vida do squad: dois documentos por squad.

- squads/{id}/life/state: liga, meta, duplas, duelos, apostas, títulos...
- squads/{id}/life/feed: {"events": {eventId: FeedEvent}}

As escritas são ATUALIZAÇÕES DE CAMPO (`update` com caminhos), não "ler,
mudar e regravar o documento": a reação de um amigo e a atualização de hora em
hora mexem em campos diferentes e não se atropelam. Os valores especiais
(apagar campo, somar, juntar/tirar de lista) viram as operações atômicas do
Firestore, sem transação.
"""

from dataclasses import dataclass
from typing import Any, Protocol

Path = tuple[str, ...]


class _Delete:
    def __repr__(self) -> str:
        return "DELETE"


DELETE = _Delete()  # apaga o campo


@dataclass(frozen=True, slots=True)
class Increment:
    amount: int


@dataclass(frozen=True, slots=True)
class ArrayAdd:
    values: tuple[Any, ...]


@dataclass(frozen=True, slots=True)
class ArrayRemove:
    values: tuple[Any, ...]


Changes = dict[Path, Any]


class LifeStore(Protocol):
    async def get_state(self, squad_id: str) -> dict[str, Any]:
        """{} quando o documento ainda não existe."""
        ...

    async def update_state(self, squad_id: str, changes: Changes) -> None: ...

    async def get_feed(self, squad_id: str) -> dict[str, Any]: ...

    async def update_feed(self, squad_id: str, changes: Changes) -> None: ...


class FirestoreLifeStore:
    COLLECTION = "life"

    def __init__(self, db: Any) -> None:  # google.cloud.firestore.AsyncClient
        self._db = db

    def _doc(self, squad_id: str, name: str) -> Any:
        return self._db.collection("squads").document(squad_id).collection(self.COLLECTION).document(name)

    async def _get(self, squad_id: str, name: str) -> dict[str, Any]:
        snap = await self._doc(squad_id, name).get()
        return (snap.to_dict() or {}) if snap.exists else {}

    async def _update(self, squad_id: str, name: str, changes: Changes) -> None:
        if not changes:
            return
        from google.api_core.exceptions import NotFound
        from google.cloud import firestore
        from google.cloud.firestore_v1.field_path import FieldPath

        def translate(value: Any) -> Any:
            match value:
                case _Delete():
                    return firestore.DELETE_FIELD
                case Increment(amount):
                    return firestore.Increment(amount)
                case ArrayAdd(values):
                    return firestore.ArrayUnion(list(values))
                case ArrayRemove(values):
                    return firestore.ArrayRemove(list(values))
            return value

        # to_api_repr põe crases quando a chave não é um nome simples (ex.: uid com "-").
        data = {FieldPath(*path).to_api_repr(): translate(v) for path, v in changes.items()}
        ref = self._doc(squad_id, name)
        try:
            await ref.update(data)
        except NotFound:  # primeira escrita: o update exige o documento
            await ref.set({}, merge=True)
            await ref.update(data)

    async def get_state(self, squad_id: str) -> dict[str, Any]:
        return await self._get(squad_id, "state")

    async def update_state(self, squad_id: str, changes: Changes) -> None:
        await self._update(squad_id, "state", changes)

    async def get_feed(self, squad_id: str) -> dict[str, Any]:
        return await self._get(squad_id, "feed")

    async def update_feed(self, squad_id: str, changes: Changes) -> None:
        await self._update(squad_id, "feed", changes)


def apply_changes(doc: dict[str, Any], changes: Changes) -> None:
    """As mesmas operações num dicionário em memória (testes e a cópia local
    que o job usa depois de escrever)."""
    for path, value in changes.items():
        *parents, last = path
        node = doc
        for key in parents:
            node = node.setdefault(key, {})
        match value:
            case _Delete():
                node.pop(last, None)
            case Increment(amount):
                node[last] = node.get(last, 0) + amount
            case ArrayAdd(values):
                current = node.setdefault(last, [])
                current.extend(v for v in values if v not in current)
            case ArrayRemove(values):
                node[last] = [v for v in node.get(last, []) if v not in values]
            case _:
                node[last] = value
