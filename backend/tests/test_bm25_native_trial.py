"""Optional native trial must match the real Python scorer or use its unchanged fallback."""
import asyncio
import os
import random
from types import SimpleNamespace

import pytest
from rank_bm25 import BM25Okapi

from app.memory import bm25_index as sparse
from app.memory import bm25_native_trial as trial


def _entry(documents):
    scorer = BM25Okapi(documents) if documents else None
    return sparse._IndexEntry(list(range(101, 101 + len(documents))), documents, scorer, 0)


@pytest.mark.parametrize("documents,query", [
    ([], ["x"]),
    ([["x"], ["y"]], ["x"]),  # exactly half: zero IDF is still a match
    ([["x"], ["x"], ["x", "y"]], ["x"]),  # negative average IDF
    ([["x", "x", "z"], ["y"], ["x"]], ["x", "x"]),
    ([["绘画", "🙂"], ["阅读"], ["绘画", "散步"]], ["绘画", "🙂"]),
    ([["x"], ["y"]], ["missing"]),
    ([["x"], ["y"]], []),
])
@pytest.mark.parametrize("top_k", [None, -2, -1, 0, 1, 5, 100])
def test_gate_trial_preserves_exact_candidates_scores_and_slicing(documents, query, top_k):
    entry = _entry(documents)
    index = trial.BM25TrialIndex(entry)
    if os.environ.get("AMBRACE_NATIVE_REQUIRED") == "1" and documents:
        assert index.backend == "rust"
    expected = sparse.score_entry(entry, query, top_k) if documents and query else []
    assert index.search_tokens(query, top_k) == expected


def test_gate_trial_random_corpora_match_without_score_tolerance():
    rng = random.Random(20261217)
    for _ in range(40):
        docs = [[rng.choice(["画", "花", "book", "🙂", "z"]) for _ in range(rng.randint(1, 16))]
                for _ in range(rng.randint(2, 40))]
        entry = _entry(docs)
        index = trial.BM25TrialIndex(entry)
        if os.environ.get("AMBRACE_NATIVE_REQUIRED") == "1":
            assert index.backend == "rust"
        for query in (["画"], ["花", "花", "book"], ["🙂", "z"], ["missing"]):
            assert index.search_tokens(query, None) == sparse.score_entry(entry, query, None)


@pytest.mark.parametrize("phase", ["import", "build", "query"])
def test_gate_trial_missing_or_failed_extension_uses_python(monkeypatch, phase):
    entry = _entry([["x", "x"], ["x", "y"], ["z"]])

    class BrokenKernel:
        def __init__(self, *args):
            if phase == "build":
                raise ValueError("unsupported input")

        def candidates(self, query):
            raise RuntimeError("trial computation failed")

    def load(name):
        assert name == "_ambrace_bm25"
        if phase == "import":
            raise ImportError("optional extension unavailable")
        return SimpleNamespace(BM25Kernel=BrokenKernel)

    monkeypatch.setattr(trial, "importlib", SimpleNamespace(import_module=load))
    index = trial.BM25TrialIndex(entry)
    assert index.search_tokens(["x"], None) == sparse.score_entry(entry, ["x"], None)
    assert index.backend == "python"


def test_gate_normal_search_never_selects_the_trial(monkeypatch):
    entry = _entry([["x"], ["x", "y"], ["z"]])

    async def get_index(*args, **kwargs):
        return entry

    def fail(*args, **kwargs):
        raise AssertionError("ordinary search selected the optional experiment")

    monkeypatch.setattr(sparse, "_get_index", get_index)
    monkeypatch.setattr(sparse, "tokenize", lambda query: [query])
    monkeypatch.setattr(trial, "importlib", SimpleNamespace(import_module=fail))
    assert asyncio.run(sparse.search(42, "x")) == sparse.score_entry(entry, ["x"])
