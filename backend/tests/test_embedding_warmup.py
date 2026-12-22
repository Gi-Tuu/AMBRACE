# -*- coding: utf-8 -*-
"""bge-m3 向量模型预热（warmup_embedding）单元测试。

不依赖真实模型文件：通过 monkeypatch 替换 _load_embed_model / check_model_available，
验证预热成功返回 True、模型缺失/加载失败静默（记录 warning 但不抛出）、以及
模型缺失时底层 _load_embed_model 按预期抛错。
"""
import asyncio
import sys
from types import ModuleType

import pytest

import app.memory.embedding as emb


@pytest.mark.parametrize(
    ("logical", "physical", "affinity", "expected"),
    [(None, None, None, 1), (64, 2, 8, 2), (64, 8, 16, 8), (64, 16, 4, 4), (64, 64, 64, 10)],
)
def test_slot_onnx_inference_threads_respect_cpu_ceiling(
    monkeypatch, logical, physical, affinity, expected
):
    """ONNX 线程数按物理核心和进程可用 CPU 取较小值，并限制在十以内。"""
    captured = {}

    class FakeSessionOptions:
        intra_op_num_threads = 0
        inter_op_num_threads = 0

    tokenizers = ModuleType("tokenizers")
    tokenizers.Tokenizer = type(
        "FakeTokenizer",
        (),
        {"from_file": staticmethod(lambda _path: object())},
    )
    onnxruntime = ModuleType("onnxruntime")
    onnxruntime.SessionOptions = FakeSessionOptions
    psutil = ModuleType("psutil")
    psutil.cpu_count = lambda logical: physical

    class FakeProcess:
        def cpu_affinity(self):
            if affinity is None:
                raise OSError("affinity unavailable")
            return list(range(affinity))

    psutil.Process = FakeProcess

    def fake_inference_session(path, *, sess_options, providers):
        captured.update(path=path, options=sess_options, providers=providers)
        return object()

    onnxruntime.InferenceSession = fake_inference_session
    monkeypatch.setitem(sys.modules, "tokenizers", tokenizers)
    monkeypatch.setitem(sys.modules, "onnxruntime", onnxruntime)
    monkeypatch.setitem(sys.modules, "psutil", psutil)
    monkeypatch.setattr(emb.os, "cpu_count", lambda: logical)
    monkeypatch.setattr(emb, "check_model_available", lambda: True)
    monkeypatch.setattr(emb, "_embed_model", None)

    emb._load_embed_model()

    assert captured["options"].intra_op_num_threads == expected
    assert captured["options"].inter_op_num_threads == 1
    assert captured["providers"] == ["CPUExecutionProvider"]


def test_warmup_success_returns_true(monkeypatch):
    """模型可加载时 warmup 返回 True，并确实调用了一次 _load_embed_model。"""
    calls = []

    def _fake_load():
        calls.append(True)

    monkeypatch.setattr(emb, "_load_embed_model", _fake_load)
    result = asyncio.run(emb.warmup_embedding())
    assert result is True
    assert calls == [True]


def test_warmup_model_missing_returns_false_no_raise(monkeypatch):
    """模型缺失时 warmup 静默返回 False，绝不抛出（服务照常启动）。"""

    def _boom():
        raise emb._embed_model_missing_error()

    monkeypatch.setattr(emb, "_load_embed_model", _boom)
    # 不应抛出
    result = asyncio.run(emb.warmup_embedding())
    assert result is False


def test_warmup_generic_failure_returns_false(monkeypatch):
    """加载过程抛任意异常（如 ONNX 会话创建失败）时安静返回 False。"""

    def _boom():
        raise RuntimeError("onnx session create failed")

    monkeypatch.setattr(emb, "_load_embed_model", _boom)
    result = asyncio.run(emb.warmup_embedding())
    assert result is False


def test_load_embed_model_raises_when_model_missing(monkeypatch):
    """模型缺失时底层同步加载函数按预期抛 RuntimeError（含下载指引）。

    P3-2（2026-09-28 修复）：显式重置全局单例 _embed_model —— 否则全量跑时若前序用例已让它非 None，
    _load_embed_model 会走缓存分支直接返回、不抛错（表现为单跑绿、全量红）。
    """
    monkeypatch.setattr(emb, "_embed_model", None)
    monkeypatch.setattr(emb, "check_model_available", lambda: False)
    with pytest.raises(RuntimeError):
        emb._load_embed_model()
