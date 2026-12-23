"""Unit tests for recording-grounded mobile knowledge graph extraction."""

from __future__ import annotations

import json
from contextlib import nullcontext
from types import SimpleNamespace

import pytest

from utils.conversations import conversation_graph as cg


def test_parse_cited_graph_handles_fences_prose_interior_quotes_trailing_commas_and_caps():
    nodes_payload = [
        {
            'label': f'Entity {idx}',
            'node_type': 'concept',
            'citations': [{'line': '1', 'quote': f'quote "inner" {idx}'}],
        }
        for idx in range(35)
    ]
    raw = (
        'Here is the extracted graph:\n```json\n'
        '{"nodes": '
        + json.dumps(nodes_payload, ensure_ascii=False).replace('quote \\"inner\\"', 'quote "inner"')
        + ',}\n```'
    )
    nodes, edges = cg._parse_cited_graph(raw)
    assert len(nodes) == cg.MAX_NODES
    assert edges == []
    assert nodes[0]['citations'] == [(1, 'quote "inner" 0')]


def test_parse_cited_graph_accepts_content_blocks_and_fails_closed_on_garbage():
    blocks = [{'type': 'text', 'text': '{"nodes": [], "edges": []}'}]
    assert cg._parse_cited_graph(blocks) == ([], [])

    with pytest.raises(ValueError, match='invalid_graph_json'):
        cg._parse_cited_graph('Sorry, I cannot extract a graph from this.')


def test_verify_chunk_result_handles_asr_spacing_punctuation_and_label_grounded_node():
    chunk = [
        ('seg-1', 0, '就是移动 S D K 本身是不用钱的，但是技术对接是要钱的。'),
        ('seg-2', 1, '有个发票，对，增值税的那个。'),
        ('seg-3', 1, '公司注销前要处理完股权转让。'),
    ]
    parsed_nodes = [
        {'label': '移动SDK', 'node_type': 'thing', 'citations': [(1, '移动SDK本身是不用钱的')]},
        # Exact reproduction of paraphrased quote where entity label literally appears on line 2.
        {'label': '增值税', 'node_type': 'concept', 'citations': [(2, '这个就是增值税是吗')]},
        # Off-by-1 line citation resolves to true line 3 (seg-3).
        {'label': '股权转让', 'node_type': 'concept', 'citations': [(2, '处理完股权转让')]},
        # Completely ungrounded hallucinated node is dropped without aborting the recording.
        {'label': '外星飞船', 'node_type': 'thing', 'citations': [(1, '完全不存在的句子')]},
    ]
    parsed_edges = [
        {
            'source_label': '移动SDK',
            'target_label': '增值税',
            'label': '无关联',
            'citations': [(1, '不存在的引文')],
        },
        {
            'source_label': '股权转让',
            'target_label': '增值税',
            'label': '关联讨论',
            'citations': [(3, '公司注销前要处理完股权转让')],
        },
    ]

    verified_nodes, verified_edges = cg._verify_chunk_result(chunk, parsed_nodes, parsed_edges)
    assert [n['label'] for n in verified_nodes] == ['移动SDK', '增值税', '股权转让']
    assert verified_nodes[0]['lines'] == [1]
    assert verified_nodes[1]['lines'] == [2]
    assert verified_nodes[2]['lines'] == [3]
    assert len(verified_edges) == 1
    assert verified_edges[0]['lines'] == [3]


def test_verify_chunk_result_fails_closed_when_all_candidate_nodes_are_ungrounded():
    chunk = [('seg-1', 0, '今天去公园散步了。')]
    parsed_nodes = [
        {'label': '火箭发射', 'node_type': 'event', 'citations': [(1, '火星基地发射火箭')]},
    ]
    with pytest.raises(ValueError, match='invalid_graph_citation'):
        cg._verify_chunk_result(chunk, parsed_nodes, [])


def test_stage_resolves_normalized_endpoints_and_skips_dangling_edges():
    chunk = [('seg-1', 0, '移动 S D K 需要技术对接。')]
    verified = (
        [
            {'label': 'S D K', 'node_type': 'thing', 'lines': [1]},
            {'label': '技术对接', 'node_type': 'concept', 'lines': [1]},
        ],
        [
            {'source_label': 'SDK', 'target_label': '技术对接', 'label': '需要', 'lines': [1]},
            {'source_label': 'SDK', 'target_label': '未收录节点', 'label': '依赖', 'lines': [1]},
        ],
    )
    nodes, edges = {}, {}
    cg._stage('uid-1', 'conv-1', chunk, verified, nodes, edges)

    assert len(nodes) == 2
    assert len(edges) == 1
    edge = next(iter(edges.values()))
    assert edge['label'] == '需要'
    assert edge['conversation_sources'] == {'conv-1': {'seg-1'}}


def test_extract_retries_once_on_transient_parse_failure(monkeypatch):
    chunk = [('seg-1', 0, '今天和张伟讨论了项目排期。')]
    responses = iter(
        [
            SimpleNamespace(content='not valid json at all'),
            SimpleNamespace(
                content=json.dumps(
                    {
                        'nodes': [
                            {'label': '张伟', 'node_type': 'person', 'citations': [{'line': 1, 'quote': '和张伟讨论了'}]}
                        ],
                        'edges': [],
                    },
                    ensure_ascii=False,
                )
            ),
        ]
    )
    fake_llm = SimpleNamespace(invoke=lambda _prompt: next(responses))
    monkeypatch.setattr(cg, 'get_llm', lambda _feature: fake_llm)
    monkeypatch.setattr(cg, 'track_usage', lambda *_args, **_kwargs: nullcontext())

    verified_nodes, verified_edges = cg._extract('uid-1', chunk)
    assert len(verified_nodes) == 1
    assert verified_nodes[0]['label'] == '张伟'
    assert verified_edges == []


def test_serialize_projection_bounds_oversized_payload_with_referential_closure():
    nodes = {}
    edges = {}
    for idx in range(25):
        node_id = f'node-{idx}'
        nodes[f'k{idx}'] = {
            'id': node_id,
            'label': f'Node {idx} ' + ('x' * 80),
            'node_type': 'concept',
            'memory_ids': [],
            'aliases': [],
            'conversation_sources': {'conv-1': {f'seg-{s}' for s in range(idx % 5 + 1)}},
        }
    for idx in range(24):
        edges[(f'node-{idx}', f'node-{idx + 1}', 'rel')] = {
            'id': f'edge-{idx}',
            'source_id': f'node-{idx}',
            'target_id': f'node-{idx + 1}',
            'label': 'rel',
            'memory_ids': [],
            'conversation_sources': {'conv-1': {'seg-0'}},
        }

    payload = cg._serialize_projection(nodes, edges, max_bytes=2000)
    assert len(payload.encode()) <= 2000
    decoded = json.loads(payload)
    visible_ids = {node['id'] for node in decoded['nodes']}
    assert visible_ids
    for edge in decoded['edges']:
        assert edge['source_id'] in visible_ids
        assert edge['target_id'] in visible_ids


def test_noise_filter_and_node_type_normalization():
    chunk = [
        ('seg-1', 0, '我从供应商那边拿手环硬件，成本八十五，晚上六点顺丰从深圳发往新疆。'),
    ]
    raw_content = json.dumps(
        {
            'nodes': [
                {'label': 'speaker 0', 'node_type': 'speaker', 'citations': [{'line': 1, 'quote': '我从供应商那边'}]},
                {'label': '我', 'node_type': 'person', 'citations': [{'line': 1, 'quote': '我从供应商那边'}]},
                {'label': '八十五', 'node_type': 'value', 'citations': [{'line': 1, 'quote': '成本八十五'}]},
                {'label': '晚上六点', 'node_type': 'time', 'citations': [{'line': 1, 'quote': '晚上六点顺丰'}]},
                {'label': '供应商', 'node_type': 'organization_or_person', 'citations': [{'line': 1, 'quote': '从供应商那边'}]},
                {'label': '手环', 'node_type': 'product', 'citations': [{'line': 1, 'quote': '拿手环硬件'}]},
                {'label': '深圳', 'node_type': 'location', 'citations': [{'line': 1, 'quote': '从深圳发往新疆'}]},
                {'label': '新疆', 'node_type': 'location', 'citations': [{'line': 1, 'quote': '从深圳发往新疆'}]},
            ],
            'edges': [],
        },
        ensure_ascii=False,
    )
    parsed_nodes, parsed_edges = cg._parse_cited_graph(raw_content)
    verified_nodes, _ = cg._verify_chunk_result(chunk, parsed_nodes, parsed_edges)
    by_label = {node['label']: node['node_type'] for node in verified_nodes}
    assert by_label == {
        '供应商': 'organization',
        '手环': 'thing',
        '深圳': 'place',
        '新疆': 'place',
    }


def test_trivial_transcripts_skip_extraction_and_grounded_noise_becomes_empty():
    assert not cg._has_extractable_content([[('seg-1', 0, '你。')]])
    assert not cg._has_extractable_content([[('seg-1', 0, '然后，嗯，地址。')]])
    assert cg._has_extractable_content([[('seg-1', 0, '深圳到新疆的航空件，替换手表。')]])

    # Grounded citations on pronoun-only output return empty cleanly rather than failing.
    chunk = [('seg-1', 0, '你跟他联系一下吧。')]
    parsed_nodes = [
        {'label': '你', 'node_type': 'person', 'raw_node_type': 'person', 'citations': [(1, '你跟他联系')]},
        {'label': '他', 'node_type': 'person', 'raw_node_type': 'person', 'citations': [(1, '你跟他联系')]},
    ]
    assert cg._verify_chunk_result(chunk, parsed_nodes, []) == ([], [])


def test_extract_includes_existing_labels_hint(monkeypatch):
    seen_prompts: list[str] = []
    chunk = [('seg-1', 0, '今天继续优化手环表带和APP。')]

    def fake_invoke(prompt: str):
        seen_prompts.append(prompt)
        return SimpleNamespace(
            content=json.dumps(
                {
                    'nodes': [
                        {'label': '手环', 'node_type': 'thing', 'citations': [{'line': 1, 'quote': '优化手环表带'}]},
                    ],
                    'edges': [],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(cg, 'get_llm', lambda _feature: SimpleNamespace(invoke=fake_invoke))
    monkeypatch.setattr(cg, 'track_usage', lambda *_args, **_kwargs: nullcontext())

    verified_nodes, _ = cg._extract('uid-1', chunk, existing_labels=['手环', 'APP'])
    assert len(verified_nodes) == 1
    assert 'Existing user entities' in seen_prompts[0]
    assert '手环' in seen_prompts[0]
    assert 'Concrete-referent test' in seen_prompts[0]
    assert 'bare, unqualified generic category nouns' in seen_prompts[0]
    assert 'do NOT force a specific product, person, or project into an overly broad legacy category label' in seen_prompts[0]
