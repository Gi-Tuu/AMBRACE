"""Compare each observable transition with the frozen implementation, including malformed input."""
import random

import pytest

from _chunker_reference import ReferenceChunker
from app.agent import response_parser as parser


SAMPLES = [
    "普通正文。第二句。第三句！末尾。",
    "  leading spaces \t中文🙂️\n\n next line.  ",
    "正文。（外层（内层）继续）尾声。",
    "正文（外层[内层)混合】未闭合。",
    "【记忆：合成资料】正文。【推理】尾声。",
    "前文。[SEARCH]合成查询[/SEARCH]后文。[RECALL]合成词[/RECALL]末尾。",
    "前文。[MOMENT]一条合成动态。[/MOMENT]后文。",
    "【 GEN_IMAGE 】虚构插画【 / GEN_IMAGE 】正文\n[IMG_TEXT]合成配文[/IMG_TEXT]末尾。",
    "正文。[CAL_NOTE]合成事项[/CAL_NOTE]\n[MEMO]合成记录[/MEMO]尾声。",
    "[DEVICE_ACT]{}[/DEVICE_ACT][mcp.demo.tool]{\"text\":\"fixture\"}[/mcp.demo.tool]尾声。",
    "正文。【cron:合成标记】后文。[timer:20m]再见。",
    "\t空格\n[笑]（没有结尾，保留普通尾部",
    "只有未完成动作[MOMENT]合成内容",
    "【推理：外层【记忆：内层】】嵌套结束。",
    "[SEARCH]跨行\n正文[/SEARCH]尾声。",
    "[]【】()（）[mcp.x.y]{}[/mcp.x.z]不匹配尾声。",
]


def _pieces(text, step):
    if step == "random":
        rng = random.Random(117)
        position = 0
        while position < len(text):
            size = rng.randint(1, 19)
            yield text[position:position + size]
            position += size
    else:
        for i in range(0, len(text), step):
            yield text[i:i + step]


def _compare(text, step, emotion=""):
    old = ReferenceChunker(emotional_state=emotion)
    new = parser.IncrementalResponseChunker(emotional_state=emotion)
    for piece in ["", *_pieces(text, step), ""]:
        assert new.feed(piece) == old.feed(piece), (text, piece)
        assert (new.disp_delta, new.clean_text) == (old.disp_delta, old.clean_text), (text, piece)
        assert new._advance_hold() == parser._find_hold_index(new._raw)
    assert new.flush() == old.flush(), text
    assert (new.disp_delta, new.clean_text, new._raw, new._block) == (old.disp_delta, old.clean_text, old._raw, old._block)
    for piece in ("新一轮。", "（新动作", "结束）末尾。"):
        assert new.feed(piece) == old.feed(piece)
        assert (new.disp_delta, new.clean_text) == (old.disp_delta, old.clean_text)
    assert new.flush() == old.flush()


@pytest.mark.parametrize("text", SAMPLES)
@pytest.mark.parametrize("step", [1, 16, 10000, "random"])
@pytest.mark.parametrize("emotion", ["", "sad"])
def test_gate_each_chunk_delta_blocks_flush_and_reuse_match(text, step, emotion):
    _compare(text, step, emotion)


def test_gate_seeded_malformed_streams_match_without_filtering():
    rng = random.Random(20261217)
    alphabet = ["中", "a", "🙂", " ", "\t", "\n", "。", "！", "[", "]", "【", "】", "(", ")", "（", "）", "SEARCH", "推理", "MOMENT"]
    for _ in range(400):
        text = "".join(rng.choice(alphabet) for _ in range(rng.randint(0, 90)))
        _compare(text, "random", rng.choice(["", "sad"]))


def test_gate_confirmed_prefix_is_not_scanned_again_for_hold_or_plain_clean(monkeypatch):
    def fail(*args, **kwargs):
        raise AssertionError("confirmed plain prefix was scanned by the legacy full cleaner")

    monkeypatch.setattr(parser, "_find_hold_index", fail)
    monkeypatch.setattr(parser, "strip_stream_display", fail)
    chunker = parser.IncrementalResponseChunker()
    output = []
    text = "合成正文。" * 100
    for char in text:
        output.extend(chunker.feed(char))
    assert chunker._scan_pos == len(text)
    output.extend(chunker.flush())
    assert "".join(output) == text
    assert chunker._scan_pos == 0 and chunker._brackets == [] and chunker._has_markers is False


def test_gate_structured_stream_still_uses_the_shared_cleaner(monkeypatch):
    calls = []
    original = parser.strip_stream_display

    def clean(text):
        calls.append(text)
        return original(text)

    monkeypatch.setattr(parser, "strip_stream_display", clean)
    chunker = parser.IncrementalResponseChunker()
    chunker.feed("前文。")
    assert calls == []
    chunker.feed("[MOMENT]合成动态[/MOMENT]后文。")
    assert calls and "MOMENT" not in chunker.clean_text
