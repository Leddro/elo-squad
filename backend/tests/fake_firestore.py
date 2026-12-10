"""Firestore assíncrono em MEMÓRIA que conta as leituras como o Firestore cobra.

Cobrança (cota gratuita: 50 mil leituras por dia):
  - `document.get()`: 1 leitura, exista ou não o documento;
  - `get_all(refs)`: 1 por documento pedido;
  - consulta (`stream()`): 1 por documento devolvido, e no mínimo 1.

Só o que os stores usam: coleção/documento, set (com merge e Increment),
update, delete, lote, get_all e consulta com FieldFilter.
"""

import copy
from collections.abc import AsyncIterator
from typing import Any

_OPS = {
    "==": lambda a, b: a == b,
    "<": lambda a, b: a < b,
    ">=": lambda a, b: a >= b,
    "in": lambda a, b: a in b,
}


def _merge(saved: dict[str, Any], data: dict[str, Any]) -> dict[str, Any]:
    """set(merge=True): mapas se juntam campo a campo e o Increment soma."""
    from google.cloud.firestore_v1.transforms import Increment

    out = dict(saved)
    for key, value in data.items():
        if isinstance(value, Increment):
            out[key] = out.get(key, 0) + value.value
        elif isinstance(value, dict) and value and isinstance(out.get(key), dict):
            out[key] = _merge(out[key], value)
        elif isinstance(value, dict):
            out[key] = _merge({}, value)  # mapa vazio substitui o gravado, como no Firestore
        else:
            out[key] = value
    return out


class FakeSnapshot:
    def __init__(self, ref: FakeDocument, data: dict[str, Any] | None) -> None:
        self.reference = ref
        self.id = ref.id
        self.exists = data is not None
        self._data = data

    def to_dict(self) -> dict[str, Any] | None:
        return copy.deepcopy(self._data)


class FakeDocument:
    def __init__(self, db: FakeFirestore, path: str) -> None:
        self._db = db
        self.path = path
        self.id = path.rsplit("/", 1)[1]

    def collection(self, name: str) -> FakeCollection:
        return FakeCollection(self._db, f"{self.path}/{name}")

    async def get(self) -> FakeSnapshot:
        self._db.reads += 1
        return self._db.snapshot(self)

    async def set(self, data: dict[str, Any], merge: bool = False) -> None:
        self._db.write(self, data, merge)

    async def update(self, data: dict[str, Any]) -> None:
        self._db.write(self, data, merge=True)

    async def delete(self) -> None:
        self._db.writes += 1
        self._db.docs.pop(self.path, None)


class FakeQuery:
    def __init__(self, db: FakeFirestore, path: str, filters: list[Any]) -> None:
        self._db = db
        self._path = path
        self._filters = filters

    def where(self, *, filter: Any) -> FakeQuery:
        return FakeQuery(self._db, self._path, [*self._filters, filter])

    async def stream(self) -> AsyncIterator[FakeSnapshot]:
        found = []
        for path, data in sorted(self._db.docs.items()):
            parent = path.rpartition("/")[0]
            if parent != self._path:
                continue
            if all(f.field_path in data and _OPS[f.op_string](data[f.field_path], f.value) for f in self._filters):
                found.append(FakeSnapshot(FakeDocument(self._db, path), copy.deepcopy(data)))
        self._db.reads += max(1, len(found))
        for snap in found:
            yield snap


class FakeCollection(FakeQuery):
    def __init__(self, db: FakeFirestore, path: str) -> None:
        super().__init__(db, path, [])

    def document(self, doc_id: str) -> FakeDocument:
        return FakeDocument(self._db, f"{self._path}/{doc_id}")


class FakeBatch:
    def __init__(self, db: FakeFirestore) -> None:
        self._db = db
        self._ops: list[tuple[FakeDocument, dict[str, Any] | None, bool]] = []

    def set(self, ref: FakeDocument, data: dict[str, Any], merge: bool = False) -> None:
        self._ops.append((ref, data, merge))

    def update(self, ref: FakeDocument, data: dict[str, Any]) -> None:
        self._ops.append((ref, data, True))

    def delete(self, ref: FakeDocument) -> None:
        self._ops.append((ref, None, False))

    async def commit(self) -> None:
        for ref, data, merge in self._ops:
            if data is None:
                await ref.delete()
            else:
                self._db.write(ref, data, merge)


class FakeFirestore:
    def __init__(self) -> None:
        self.docs: dict[str, dict[str, Any]] = {}
        self.reads = 0
        self.writes = 0

    def collection(self, name: str) -> FakeCollection:
        return FakeCollection(self, name)

    def batch(self) -> FakeBatch:
        return FakeBatch(self)

    async def get_all(self, refs: list[FakeDocument]) -> AsyncIterator[FakeSnapshot]:
        refs = list(refs)
        self.reads += len(refs)
        for ref in refs:
            yield self.snapshot(ref)

    def snapshot(self, ref: FakeDocument) -> FakeSnapshot:
        data = self.docs.get(ref.path)
        return FakeSnapshot(ref, copy.deepcopy(data) if data is not None else None)

    def write(self, ref: FakeDocument, data: dict[str, Any], merge: bool) -> None:
        self.writes += 1
        saved = self.docs.get(ref.path, {}) if merge else {}
        self.docs[ref.path] = _merge(saved, data)
