"""Frozen pre-W4 behavior oracle; tests compare every feed, flush and reset against it."""
import re

from app.agent.response_parser import (
    _UNCLOSED_TAIL_MARKER_RE, _bracket_depth, _find_hold_index,
    strip_stream_display, strip_unclosed_markers,
)


class ReferenceChunker:
    """增量语义切块器：边流式接收 LLM 增量，边按句子/情绪边界切出「完整块」。

    行为与 split_response 尽量对齐（句末标点 + 3 句/80 字成块；情绪态整段不拆），
    同时保证：
    - 块边界单调（不闪退）：未闭合的 `【`/`[`/`（`/`(` 及其后文本暂不入块；
    - 生成结束调用 flush() 冲刷最后一块；
    - 块文本为「剥离展示标记后」的干净正文（与落库正文一致）。
    """

    def __init__(self, emotional_state: str = "", max_sentences: int = 3, max_len: int = 80):
        self._raw = ""
        self._clean = ""
        self._block = ""
        self.disp_delta = ""  # 本次 feed 产生的增量展示文本（供上游 typewriter 推送）
        self._emotional = emotional_state in ("angry", "sad", "upset")
        self._max_s = int(max_sentences or 3)
        self._max_len = int(max_len or 80)

    @property
    def clean_text(self) -> str:
        """当前累计的干净展示文本（所有标记已剥离，供生成结束落库）。"""
        return self._clean

    def feed(self, delta: str) -> list[str]:
        """喂入增量文本，返回本轮切出的完整块（可能为空）；增量展示文本存 disp_delta。"""
        self.disp_delta = ""
        if not delta:
            return []
        self._raw += delta
        self.disp_delta = self._recompute_clean()
        if not self.disp_delta:
            return []
        if self._emotional:
            self._block += self.disp_delta
            return []
        self._block += self.disp_delta
        return self._emit_blocks()

    def _recompute_clean(self) -> str:
        """按未闭合括号定位 hold 点，剥离已闭合标记，返回本次新增的干净展示文本。"""
        hold = _find_hold_index(self._raw)
        clean = strip_stream_display(self._raw[:hold])
        if not clean.startswith(self._clean):
            # 防御：理论上不会发生（committed 前缀只增长），发生则丢弃本次增量，保证单调
            self._clean = clean
            return ""
        new = clean[len(self._clean):]
        self._clean = clean
        return new

    def _emit_blocks(self) -> list[str]:
        """把积累块按句子边界切出完整块（3 句/80 字规则），剩余留在 _block。"""
        if not self._block:
            return []
        blocks, rem = self._split_sentences(self._block)
        self._block = rem
        return blocks

    def _split_sentences(self, buf: str) -> tuple[list[str], str]:
        sents = re.split("(?<=[。！？!?；;…])", buf)
        incomplete = sents[-1] if sents else ""
        complete = sents[:-1]
        out: list[str] = []
        acc = ""
        acc_len = 0
        cnt = 0
        depth = 0
        for s in complete:
            s = s.strip()
            if not s:
                continue
            acc += s
            acc_len += len(s)
            cnt += 1
            depth = _bracket_depth(depth, s)
            # 2026-09-15：未闭合括号不落刀（并入下一块），否则括号段被切成两个气泡
            if depth <= 0 and (cnt >= self._max_s or acc_len > self._max_len):
                out.append(acc)
                acc = ""
                acc_len = 0
                cnt = 0
        rem = (acc + incomplete).strip() if acc else incomplete.strip()
        return out, rem

    def flush(self) -> list[str]:
        """流结束：冲刷最后一块（含残余缓冲）。

        §4.6：冲刷前先对「最后一个未闭合开括号→结尾」做一次回收扫描，把悬空括号之后的
        正文捞回来（原实现该段随 hold 一起被丢弃，只有括号本身是垃圾）。
        """
        if self._emotional:
            text = self._clean.strip()
            self._reset()
            return [text] if text else []
        recovered = self._recover_dangling_tail()
        if recovered:
            self._clean += recovered
            self._block += recovered
        # 处理可能残余的完整块 + 强制冲刷不足一块的剩余
        blocks, rem = self._split_sentences(self._block)
        out = list(blocks)
        if rem:
            out.append(rem)
        self._reset()
        return [b for b in out if b.strip()]

    def _recover_dangling_tail(self) -> str:
        """回收「最后一个未闭合开括号→结尾」的正文（§4.6）。

        feed 期间该段被 hold 住不进展示；流结束时若它不是已知动作/结构化标记的前缀，
        只丢弃悬空的开括号本身、保留其后正文（否则维持原策略整段丢弃）。
        返回空串表示无需回收（无悬空括号，或该段是标记前缀）。
        """
        hold = _find_hold_index(self._raw)
        if hold >= len(self._raw):
            return ""
        tail = self._raw[hold:]
        if _UNCLOSED_TAIL_MARKER_RE.match(tail):
            return ""
        body = strip_unclosed_markers(tail[1:])  # 丢悬空开括号本身
        return strip_stream_display(body)

    def _reset(self) -> None:
        self._raw = ""
        self._clean = ""
        self._block = ""
        self.disp_delta = ""
