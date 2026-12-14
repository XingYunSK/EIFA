"""PostgreSQL document store using the existing synchronous SDK's typed requests.

The SDK builds paths, masks and transforms locally. No remote RPC transport is
created. A collection index bounds the candidate set before typed comparisons.
"""

import json
import os
import math
import secrets
from contextlib import contextmanager
from functools import cmp_to_key
from threading import Lock

import psycopg
from google.api_core import exceptions
from google.auth.credentials import AnonymousCredentials
from google.cloud import firestore
from google.cloud.firestore_v1 import types as t
from google.cloud.firestore_v1.field_path import FieldPath
from google.cloud.firestore_v1.order import Order, TypeOrder
from psycopg.types.json import Jsonb

from database.memory_change_head import augment_commit


def field(doc, path):
    if path == '__name__':
        return t.Value(reference_value=doc.name)
    fields = doc.fields
    for key in FieldPath.from_string(path).parts:
        if key not in fields:
            return None
        value = fields[key]
        fields = value.map_value.fields
    return value


def assign(doc, path, value):
    *parents, key = FieldPath.from_string(path).parts
    fields = doc.fields
    for parent in parents:
        if parent not in fields or 'map_value' not in fields[parent]:
            if value is None:
                return
            fields[parent] = t.Value(map_value=t.MapValue())
        fields = fields[parent].map_value.fields
    if value is None:
        if key in fields:
            del fields[key]
    else:
        fields[key] = value


def project(doc, paths):
    result = t.Document(name=doc.name, create_time=doc.create_time, update_time=doc.update_time)
    for path in paths:
        if path != '__name__':
            assign(result, path, field(doc, path))
    return result


def matches(doc, condition):
    if 'composite_filter' in condition:
        group = condition.composite_filter
        combine = any if group.op.name == 'OR' else all
        return combine(matches(doc, item) for item in group.filters)
    if 'unary_filter' in condition:
        test = condition.unary_filter
        value = field(doc, test.field.field_path)
        if value is None:
            return False
        null = 'null_value' in value
        nan = 'double_value' in value and math.isnan(value.double_value)
        return {'IS_NULL': null, 'IS_NOT_NULL': not null, 'IS_NAN': nan, 'IS_NOT_NAN': not nan}[test.op.name]
    test = condition.field_filter
    left = field(doc, test.field.field_path)
    if left is None:
        return False
    right = test.value
    op = test.op.name
    if op in ('IN', 'NOT_IN'):
        values = right.array_value.values
        found = any(Order.compare(left, item) == 0 for item in values)
        if op == 'NOT_IN':
            return not found and 'null_value' not in left and all('null_value' not in item for item in values)
        return found
    if op in ('ARRAY_CONTAINS', 'ARRAY_CONTAINS_ANY'):
        choices = [right] if op == 'ARRAY_CONTAINS' else right.array_value.values
        return any(Order.compare(a, b) == 0 for a in left.array_value.values for b in choices)
    if op != 'NOT_EQUAL' and TypeOrder.from_value(left) != TypeOrder.from_value(right):
        return False
    cmp = Order.compare(left, right)
    return {
        'EQUAL': cmp == 0,
        'NOT_EQUAL': cmp != 0,
        'LESS_THAN': cmp < 0,
        'LESS_THAN_OR_EQUAL': cmp <= 0,
        'GREATER_THAN': cmp > 0,
        'GREATER_THAN_OR_EQUAL': cmp >= 0,
    }[op]


def select(docs, query):
    if 'find_nearest' in query:
        raise NotImplementedError('Vector search requires a separate index')
    order = [(item.field.field_path, -1 if item.direction.name == 'DESCENDING' else 1) for item in query.order_by]
    if not any(path == '__name__' for path, _ in order):
        order.append(('__name__', order[-1][1] if order else 1))

    def compare(doc, values):
        for (path, direction), value in zip(order, values):
            delta = Order.compare(field(doc, path), value)
            if delta:
                return direction * delta
        return 0

    def included(doc):
        if 'where' in query and not matches(doc, query.where):
            return False
        if any(field(doc, path) is None for path, _ in order):
            return False
        if 'start_at' in query and compare(doc, query.start_at.values) < (0 if query.start_at.before else 1):
            return False
        if 'end_at' in query and compare(doc, query.end_at.values) > (-1 if query.end_at.before else 0):
            return False
        return True

    rows = [doc for doc in docs if included(doc)]
    rows.sort(key=cmp_to_key(lambda a, b: compare(a, (field(b, path) for path, _ in order))))
    end = query.offset + query.limit if 'limit' in query else None
    rows = rows[query.offset : end]
    if 'select' in query:
        paths = [item.field_path for item in query.select.fields]
        rows = [project(doc, paths) for doc in rows]
    return rows


def transform(old, change, now):
    if 'set_to_server_value' in change:
        return t.Value(timestamp_value=now)
    if 'increment' in change:
        delta = change.increment
        if old is None or TypeOrder.from_value(old) != TypeOrder.NUMBER:
            return delta
        if 'integer_value' in old and 'integer_value' in delta:
            total = old.integer_value + delta.integer_value
            return t.Value(integer_value=max(-(2**63), min(2**63 - 1, total)))
        return t.Value(double_value=old.double_value + old.integer_value + delta.double_value + delta.integer_value)
    values = list(old.array_value.values) if old is not None else []
    if 'append_missing_elements' in change:
        for item in change.append_missing_elements.values:
            if all(Order.compare(item, v) for v in values):
                values.append(item)
    elif 'remove_all_from_array' in change:
        values = [v for v in values if all(Order.compare(item, v) for item in change.remove_all_from_array.values)]
    else:
        raise NotImplementedError('Unsupported document transform')
    return t.Value(array_value=t.ArrayValue(values=values))


class PostgresDocuments:
    def __init__(self):
        self.transactions = {}
        self.lock = Lock()
        with self.connect() as db:
            db.execute('SELECT pg_advisory_xact_lock(728214216)')
            db.execute('''CREATE TABLE IF NOT EXISTS hollamuse_documents (
                path text PRIMARY KEY, collection_path text NOT NULL, collection_id text NOT NULL,
                document jsonb NOT NULL)''')
            db.execute('CREATE INDEX IF NOT EXISTS hollamuse_parent ON hollamuse_documents(collection_path)')
            db.execute('CREATE INDEX IF NOT EXISTS hollamuse_group ON hollamuse_documents(collection_id)')

    def connect(self):
        return psycopg.connect(
            os.environ['HOLLAMUSE_DATABASE_DSN'],
            connect_timeout=4,
            options='-c idle_in_transaction_session_timeout=60000 -c lock_timeout=10000',
        )

    def begin_transaction(self, request, **kwargs):
        db = self.connect()
        db.isolation_level = psycopg.IsolationLevel.SERIALIZABLE
        key = secrets.token_bytes(24)
        with self.lock:
            self.transactions[key] = db
        return t.BeginTransactionResponse(transaction=key)

    def rollback(self, request, **kwargs):
        with self.lock:
            db = self.transactions.pop(t.RollbackRequest(request).transaction, None)
        if db is not None:
            db.close()

    @contextmanager
    def connection(self, request, finish=False):
        key = getattr(request, 'transaction', None)
        try:
            if not key:
                with self.connect() as db:
                    yield db
                return
            with self.lock:
                db = self.transactions.pop(key, None) if finish else self.transactions.get(key)
            if db is None:
                raise exceptions.Aborted('Expired transaction')
            if finish:
                with db:
                    yield db
            else:
                yield db
        except (
            psycopg.errors.SerializationFailure,
            psycopg.errors.DeadlockDetected,
            psycopg.errors.LockNotAvailable,
        ) as exc:
            raise exceptions.Aborted('Concurrent document change') from exc

    def batch_get_documents(self, request, **kwargs):
        req = t.BatchGetDocumentsRequest(request)
        with self.connection(req) as db:
            now = db.execute('SELECT clock_timestamp()').fetchone()[0]
            found = dict(
                db.execute('SELECT path,document FROM hollamuse_documents WHERE path=ANY(%s)', (list(req.documents),))
            )
        for name in req.documents:
            if name not in found:
                yield t.BatchGetDocumentsResponse(missing=name, read_time=now)
            else:
                doc = t.Document.from_json(json.dumps(found[name]))
                if 'mask' in req:
                    doc = project(doc, req.mask.field_paths)
                yield t.BatchGetDocumentsResponse(found=doc, read_time=now)

    @staticmethod
    def apply(db, write):
        name = write.delete or write.update.name or write.transform.document
        if not name:
            raise NotImplementedError('Unsupported write')
        parent, collection, _ = name.rsplit('/', 2)
        db.execute('SELECT pg_advisory_xact_lock(hashtextextended(%s,0))', (name,))
        row = db.execute('SELECT document FROM hollamuse_documents WHERE path=%s FOR UPDATE', (name,)).fetchone()
        now = db.execute('SELECT clock_timestamp()').fetchone()[0]
        doc = t.Document.from_json(json.dumps(row[0])) if row else t.Document(name=name, create_time=now)
        guard = write.current_document
        if 'exists' in guard and guard.exists != bool(row):
            if row:
                raise exceptions.AlreadyExists(name)
            raise exceptions.NotFound(name)
        if 'update_time' in guard and (not row or guard.update_time != doc.update_time):
            raise exceptions.FailedPrecondition(name)
        if write.delete:
            db.execute('DELETE FROM hollamuse_documents WHERE path=%s', (name,))
            return t.WriteResult()
        if 'update_mask' in write:
            for path in write.update_mask.field_paths:
                assign(doc, path, field(write.update, path))
        elif 'update' in write:
            doc.fields = write.update.fields
        results = []
        for change in list(write.update_transforms) + list(write.transform.field_transforms):
            value = transform(field(doc, change.field_path), change, now)
            assign(doc, change.field_path, value)
            results.append(t.Value(null_value=0) if 'array_value' in value else value)
        doc.update_time = now
        db.execute(
            '''INSERT INTO hollamuse_documents VALUES (%s,%s,%s,%s)
            ON CONFLICT(path) DO UPDATE SET document=excluded.document''',
            (name, parent + '/' + collection, collection, Jsonb(t.Document.to_dict(doc))),
        )
        return t.WriteResult(update_time=now, transform_results=results)

    def commit(self, request, **kwargs):
        prepared, count = augment_commit(request)
        req = t.CommitRequest(prepared)
        with self.connection(req, finish=True) as db:
            results = [self.apply(db, write) for write in req.writes]
            now = db.execute('SELECT clock_timestamp()').fetchone()[0]
        return t.CommitResponse(write_results=results[:count], commit_time=now)

    def query(self, request, query):
        (source,) = query.from_
        with self.connection(request) as db:
            now = db.execute('SELECT clock_timestamp()').fetchone()[0]
            if source.all_descendants:
                rows = db.execute(
                    'SELECT document FROM hollamuse_documents WHERE collection_id=%s AND starts_with(path,%s)',
                    (source.collection_id, request.parent + '/'),
                )
            else:
                rows = db.execute(
                    'SELECT document FROM hollamuse_documents WHERE collection_path=%s',
                    (request.parent + '/' + source.collection_id,),
                )
            return select((t.Document.from_json(json.dumps(row[0])) for row in rows), query), now

    def run_query(self, request, **kwargs):
        req = t.RunQueryRequest(request)
        docs, now = self.query(req, req.structured_query)
        for doc in docs:
            yield t.RunQueryResponse(document=doc, read_time=now)

    def batch_write(self, request, **kwargs):
        req = t.BatchWriteRequest(request)
        result = self.commit(t.CommitRequest(database=req.database, writes=req.writes))
        return t.BatchWriteResponse(write_results=result.write_results, status=[{} for _ in req.writes])

    @staticmethod
    def aggregate(agg, docs):
        if 'count' in agg:
            count = min(len(docs), agg.count.up_to) if 'up_to' in agg.count else len(docs)
            return t.Value(integer_value=count)
        path = agg.sum.field.field_path if 'sum' in agg else agg.avg.field.field_path
        numbers = []
        for doc in docs:
            value = field(doc, path)
            if value is not None and TypeOrder.from_value(value) == TypeOrder.NUMBER:
                numbers.append(value.integer_value if 'integer_value' in value else value.double_value)
        total = sum(numbers)
        if 'avg' in agg:
            return t.Value(double_value=total / len(numbers)) if numbers else t.Value(null_value=0)
        if isinstance(total, int) and -(2**63) <= total < 2**63:
            return t.Value(integer_value=total)
        return t.Value(double_value=float(total))

    def run_aggregation_query(self, request, **kwargs):
        req = t.RunAggregationQueryRequest(request)
        query = req.structured_aggregation_query
        docs, now = self.query(req, query.structured_query)
        values = {}
        for index, agg in enumerate(query.aggregations, 1):
            values[agg.alias or f'field_{index}'] = self.aggregate(agg, docs)
        yield t.RunAggregationQueryResponse(result=t.AggregationResult(aggregate_fields=values), read_time=now)

    def children(self, prefix):
        with self.connect() as db:
            rows = db.execute(
                'SELECT DISTINCT split_part(substr(path,%s),\'/\',1) FROM hollamuse_documents WHERE starts_with(path,%s) ORDER BY 1',
                (len(prefix) + 1, prefix),
            )
            return [row[0] for row in rows]

    def list_collection_ids(self, request, **kwargs):
        return self.children(t.ListCollectionIdsRequest(request).parent + '/')

    def list_documents(self, request, **kwargs):
        req = t.ListDocumentsRequest(request)
        prefix = req.parent + '/' + req.collection_id + '/'
        return [t.Document(name=prefix + key) for key in self.children(prefix)]


def postgres_client():
    client = firestore.Client(project='hollamuse', credentials=AnonymousCredentials())
    client._firestore_api_internal = PostgresDocuments()
    return client


def create_profile(db, uid):
    """Initialize the owner in the same transaction as the account and session."""
    from database._client import get_firestore_client
    from google.cloud.firestore_v1._helpers import pbs_for_create

    ref = get_firestore_client().collection('users').document(uid)
    writes = pbs_for_create(ref._document_path, {'uid': uid, 'created_at': firestore.SERVER_TIMESTAMP})
    try:
        for write in writes:
            PostgresDocuments.apply(db, write)
    except exceptions.AlreadyExists:
        pass
