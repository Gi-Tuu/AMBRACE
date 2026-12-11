"""系统主持人：纯模板文案，不调 LLM。

多人游戏需要 GM 时由引擎调用；GM 不占角色位，前端特殊渲染（系统消息样式）。
零 LLM 保证：任何阶段文案都来自本地的模板字典，不经过模型。
"""
from __future__ import annotations


from app.i18n import tr_lang


def gm_announce(game_type: str, phase: str, *, lang: str = "zh", **kw) -> str:
    # Keep the public helper compatible with callers that omit optional values.
    if phase == "win_draw":
        phase = "draw"
    key = f"gm_{game_type}_{phase}"
    values = {"round": 1, "n": 1, "players": "?", "penalty": 2,
              "name": "", "target": "", "victim": "", "word": "", "role": "",
              "p1_name": "", "question": "", "task": "", "content": "", "thinker_name": "",
              "guesser_name": "", "answer": "", "dealer": "", "challenger": "", "card": "",
              "decl": "", "thinker": "", "guesser": "", **kw}
    text = tr_lang(lang, key, **values)
    return "" if text == key else text
