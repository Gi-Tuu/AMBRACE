"""Explicit optional BM25 experiment; ordinary search never imports or selects this module."""
import importlib

from app.memory.bm25_index import score_entry

_FALLBACK_ERRORS = (ImportError, ValueError, TypeError, RuntimeError, OverflowError, IndexError)


class BM25TrialIndex:
    """Own a trial kernel for an immutable index snapshot and keep its Python fallback."""

    def __init__(self, entry):
        self.entry = entry
        self._native = None
        scorer = entry.bm25
        if scorer is not None:
            try:
                module = importlib.import_module("_ambrace_bm25")
                self._native = module.BM25Kernel(
                    entry.tok_docs, scorer.idf, scorer.doc_len, scorer.avgdl, scorer.k1, scorer.b,
                )
            except _FALLBACK_ERRORS:
                pass

    @property
    def backend(self):
        return "rust" if self._native is not None else "python"

    def search_tokens(self, query, top_k=5):
        if self.entry.bm25 is None or not query:
            return []
        if self._native is not None:
            try:
                return [(self.entry.memory_ids[index], score)
                        for index, score in self._native.candidates(query)][:top_k]
            except _FALLBACK_ERRORS:
                self._native = None
        return score_entry(self.entry, query, top_k)
