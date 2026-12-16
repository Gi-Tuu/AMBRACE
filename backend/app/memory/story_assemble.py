# -*- coding: utf-8 -*-
"""沿链/沿边「半故事化」组装（Ariadne 模块 C，2026-09-04）——纯组装，零 LLM。

把检索命中沿记忆链（chain_id/parent_id，建链器另案）组织成小段叙事：只重排 + 连接词，
不创作、不补全、不推断因果以外的内容；保留每条的 [日期]、说话人、认知状态标注由
format_memory_line 层负责——本模块输入为检索命中 dict，输出为注入行列表。

红线（方案 §5.3）：沿链素材必须来自真实记忆（chain_index 由 get_chain_index_for_hits 提供）；
组装行受检索区既有 token 配额硬裁剪（section 层），绝不因成链把整链灌爆上下文。

接线：get_chain_index_for_hits 已实现——读建链器（memory_chain_builder flag，默认关）写入的
chain_id，把本轮命中 id 反查回同链节点索引（每链 ≤4、总 ≤8）。建链器 flag 关/元数据缺失时返回 {}，
section 接线在空 index 时走原路径（逐字节等价退化），绝不因取链失败阻塞主回复。
"""
from __future__ import annotations

# 简单轮换连接词（避免千篇一律；可扩）
_LINK = ("之后", "后来", "紧接着")
_rot = 0


def assemble_story_lines(retrieved: list[dict], chain_index: dict[int, list[dict]]) -> list[str]:
    """沿链组装（纯函数）。

    - retrieved: 检索命中 dict 列表（已 N 轮去重的 candidate）；
    - chain_index: 命中 id → 同链相邻节点列表（含自身；建链器提供）；
    - 输出行：孤立点走单行；能成链（同 chain_id ≥2 节点）的合并为一个缩进小块，
      按时间升序，首个节点前缀 ┌、其余 └+轮换连接词；已进块的链成员不再重复平铺。
    """
    from app.memory.format import format_memory_line

    def line(node, prefix, limit):
        # 兼容只有正文和日期的旧命中，不根据无来源短句猜测时态。
        hint = None if node.get("type") or node.get("memory_type") else "enduring"
        text = format_memory_line(node, prefix=prefix, max_len=limit, include_speaker=True, tense_hint=hint)
        return text.replace("[记录于 ", "[", 1) if node.get("created_at") else text

    global _rot
    out = []
    consumed = set()
    for hit in retrieved:
        mid = hit.get("id")
        if mid is not None and mid in consumed:
            continue
        chain = chain_index.get(mid)
        if chain and len(chain) >= 2:
            for j, node in enumerate(sorted(chain, key=lambda x: str(x.get("created_at") or ""))):
                if node.get("id") in consumed:
                    continue
                consumed.add(node.get("id"))
                prefix = "┌" if j == 0 else f"└{_LINK[(_rot + j) % len(_LINK)]}"
                out.append(line(node, prefix + " ", 120))
            _rot += 1
        else:
            out.append(line(hit, "- ", 150))
            consumed.add(mid)
    return [text for text in out if text][:8]



async def get_chain_index_for_hits(hit_ids: list, *, character_id: int | None = None,
                                   group_id: int | None = None) -> dict[int, list[dict]]:
    """命中 id → 同链节点索引（含自身，时间升序）。每链 ≤4、总 ≤8，受检索区 token 配额在外层硬裁剪。

    依赖建链器 flag：``memory_chain_builder`` 关（无可靠链数据）时返回 {}，section 走原路径，
    等价退化（F-1 第一处配套修复）。纯读、失败静默返回 {}，绝不阻塞主回复。
    """
    ids = [int(x) for x in (hit_ids or []) if x is not None]
    if not ids:
        return {}
    try:
        from app.flags.agent_flags import AGENT_FLAGS
        if not AGENT_FLAGS.get("memory_chain_builder", False):
            return {}
        from sqlalchemy import select
        from app.db.database import async_session_factory
        from app.models.memory import Memory

        from sqlalchemy import or_
        from app.memory.visibility import as_hit, chain_key, chain_scope, conversation_clause, current_clause, owner_clause, summary_sources_clause

        per_chain, total = 4, 8
        async with async_session_factory() as db:
            query = select(Memory).where(
                Memory.id.in_(ids), Memory.chain_id.is_not(None), conversation_clause(group_id), owner_clause(),
                current_clause(), summary_sources_clause())
            if character_id is not None:
                query = query.where(Memory.character_id == character_id)
            hits = (await db.scalars(query)).all()
            by_id = {row.id: row for row in hits if row.chain_id}
            groups = {}
            # 检索顺序优先，每组保留实际命中，再把剩余名额分给邻居。
            remaining = total
            for mid in dict.fromkeys(ids):
                hit = by_id.get(mid)
                if hit is None or not remaining:
                    continue
                group = groups.setdefault(chain_key(hit), [])
                if len(group) < per_chain:
                    group.append(hit)
                    remaining -= 1
            if not groups:
                return {}
            scopes = [chain_scope(group[0]) for group in groups.values()]
            nodes = (await db.scalars(select(Memory).where(
                or_(*scopes), conversation_clause(group_id), owner_clause(), current_clause(), summary_sources_clause()
            ).order_by(Memory.created_at.asc(), Memory.id.asc()))).all()

        extras = {key: [] for key in groups}
        for node in nodes:
            if node.id not in by_id:
                extras[chain_key(node)].append(node)
        for i in range(per_chain - 1):
            for key, group in groups.items():
                if remaining and len(group) < per_chain and len(extras[key]) > i:
                    group.append(extras[key][i])
                    remaining -= 1

        out = {}
        for group in groups.values():
            nodes = [as_hit(n) for n in sorted(group, key=lambda x: (x.created_at, x.id))]
            out[group[0].id] = nodes
        return out
    except Exception:
        return {}
