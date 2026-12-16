"""游戏引擎基类。

所有游戏状态机继承此类。规则判定全部确定性代码，零 LLM；LLM 只在
ai_player.py 生成发言/选择。v1.1 接口对齐：
load / persist_event / persist_state / finish / current_turn_seat /
player_at / meta / fallback_action / all_events_ordered / view_for /
public_events / build_ai_prompt / expected_action / setup / apply_action /
advance / check_winner / timeout。
"""
from __future__ import annotations

import json
from abc import ABC, abstractmethod
from dataclasses import dataclass, field

from app.i18n import tr_lang
from app.utils.timeutil import now_naive_utc


@dataclass
class PlayerView:
    """单个玩家的可见视图（信息隔离的核心数据结构）。"""

    seat: int
    player_type: str  # user / ai
    character_id: int | None
    name: str
    role: str  # 该玩家自己的角色（其他人看到的是 "?"）
    alive: bool
    is_spectator: bool
    private: dict = field(default_factory=dict)  # 手牌/词语等
    public_state: dict = field(default_factory=dict)  # 公开状态（是否存活等）


@dataclass
class GameContext:
    """传给 AI 玩家 LLM 的上下文——只含该玩家可见的信息。"""

    game_type: str
    rules_summary: str
    public_events: list[dict]
    players_public: list[dict]
    my_view: PlayerView
    my_persona: dict
    phase: str
    round: int
    my_turn: bool


@dataclass
class ActionResult:
    ok: bool
    event: dict | None = None
    next_phase: str | None = None
    error: str = ""


class GameEngine(ABC):
    """游戏状态机基类。

    约定：
    - `self.session`：GameSession ORM 对象（或测试中的轻量桩）。
    - `self.players`：GamePlayer ORM 列表（含观战者）。
    - `self.state`：运行时状态 dict（从 state_json 加载/持久化）。
    - `self._events`：本局事件 list[dict]（权威流水，与 game_events 表一致）。
    - `state["player_meta"]`：{seat: {name, character_id, personality, chat_style}}，
      持久化在 state_json，保证 load 后无需查库即可取人名/人设。
    """

    game_type: str = ""
    player_mode: str = ""  # single / dual / multi
    min_players: int = 2
    max_players: int = 8
    needs_gm: bool = False

    def __init__(self, session):
        self.session = session
        self.state: dict = {}
        self.players: list = []
        self._events: list[dict] = []
        # #62 Phase 3：本局用户在该游戏下的自定义内容覆盖（load_content 载入）。
        self._content_overrides: dict[str, list] = {}
        # P3-1（2026-09-18）：本局创建者界面语言（load 时从 User 取），供 name_of 等系统播报本地化；
        # 取不到回落 settings.default_lang。不新增全局单例。
        self.lang: str | None = None

    # ── 生命周期（子类实现）────
    @abstractmethod
    async def setup(self, player_seats: list[dict] | None = None) -> list[dict]:
        """发牌/分配角色/初始化状态。返回初始公开事件列表（GM 播报）。"""
        raise NotImplementedError

    @abstractmethod
    async def apply_action(self, seat: int, action: str, payload: dict) -> ActionResult:
        """校验并执行一个玩家动作。非法动作返回 ok=False。"""
        raise NotImplementedError

    @abstractmethod
    async def advance(self) -> list[dict]:
        """阶段推进（所有人发言完→投票，投票完→结算）。返回新事件列表。"""
        raise NotImplementedError

    @abstractmethod
    async def check_winner(self) -> str | None:
        """返回胜利方标识，None=未结束。"""
        raise NotImplementedError

    async def timeout(self) -> list[dict]:
        """Apply the game's fallback action and then advance in event order."""
        seat = self.current_turn_seat()
        if seat is None:
            return []
        fb = await self.fallback_action(seat)
        payload = dict(fb.get("payload") or {})
        if fb.get("content"):
            payload.setdefault("content", fb["content"])
        res = await self.apply_action(seat, fb.get("action", ""), payload)
        out = []
        if res.ok and res.event:
            out.append(res.event)
        out.extend(await self.advance())
        return out

    # ── 视图（信息隔离）────
    @abstractmethod
    def view_for(self, seat: int) -> PlayerView:
        """构造某玩家的可见视图。其他人 hidden 信息绝不出现。"""
        raise NotImplementedError

    def public_events(self) -> list[dict]:
        """所有 visibility=public 的事件（观战者也看这些）。"""
        return [e for e in self.all_events_ordered() if e.get("visibility", "public") == "public"]

    def public_events_for(self, seat: int) -> list[dict]:
        """该玩家可见事件：公开事件 + 指向本座次的 private 事件。"""
        out = []
        for e in self.all_events_ordered():
            if e.get("visibility", "public") == "public":
                out.append(e)
            elif e.get("private_to_seat") == seat:
                out.append(e)
        return out

    def my_events(self, seat: int) -> list[dict]:
        """该玩家自己的行动事件。"""
        return [e for e in self.all_events_ordered() if e.get("actor_seat") == seat]

    # ── AI 决策提示（子类实现）────
    @abstractmethod
    def build_ai_prompt(self, seat: int) -> GameContext:
        """组装 AI 玩家的 LLM 上下文（只含可见信息 + 人设）。"""
        raise NotImplementedError

    @abstractmethod
    def expected_action(self, seat: int) -> str:
        """当前该玩家应做什么（describe/vote/choose_truth/...）。"""
        raise NotImplementedError

    @abstractmethod
    async def fallback_action(self, seat: int) -> dict:
        """LLM 失败时的兜底合法动作（不阻塞游戏）。"""
        raise NotImplementedError

    # ── v1.1 补全接口（通用实现 + 子类实现）────
    def player_at(self, seat: int):
        """返回座位对应的玩家对象；不存在返回 None。"""
        for p in self.players:
            if p.seat == seat:
                return p
        return None

    def current_turn_seat(self) -> int | None:
        """返回当前需要行动的座次；None=轮到用户/已结束/等待阶段流转。子类实现。"""
        raise NotImplementedError

    def meta(self) -> dict:
        """游戏元信息（来自注册表）。"""
        from app.games.registry import _GAME_META
        return _GAME_META.get(self.game_type, {
            "name": self.game_type, "player_mode": self.player_mode,
            "min_players": self.min_players, "max_players": self.max_players,
            "needs_gm": self.needs_gm, "description": "",
        })

    def all_events_ordered(self) -> list[dict]:
        """全部事件按发生顺序。"""
        return list(self._events)

    # ── 持久化（基类通用实现，子类可覆盖）────
    async def load(self, db) -> None:
        """从 DB 恢复引擎：session / players / state / events。"""
        from sqlalchemy import select
        from app.models.game import GameSession, GamePlayer, GameEvent
        session = await db.get(GameSession, self.session.id)
        if session is not None:
            self.session = session
        # P3-1（2026-09-18）：记录本局创建者界面语言（解析逻辑抽到 resolve_lang，
        # 供不经 load() 的创建路径复用），取不到回落 settings 默认。
        await self.resolve_lang(db)
        res = await db.execute(
            select(GamePlayer).where(GamePlayer.session_id == self.session.id).order_by(GamePlayer.seat)
        )
        self.players = list(res.scalars().all())
        try:
            self.state = json.loads(self.session.state_json or "{}") or {}
        except Exception:
            self.state = {}
        evs = await db.execute(
            select(GameEvent).where(GameEvent.session_id == self.session.id).order_by(GameEvent.id)
        )
        self._events = [_event_to_dict(e) for e in evs.scalars().all()]
        await self.load_content(db)

    async def resolve_lang(self, db) -> None:
        """解析本局创建者界面语言 → self.lang（P3-1 引入，P3-⑤ 2026-09-19 抽成公共方法）。

        供 name_of 等系统播报本地化；取不到（无 user_id / 用户不存在 / 异常）置 None，
        由 _resolve_lang 回落 settings.default_lang。
        抽出来的原因：创建对局路径（app/application/game_service.py _create_session_in_db）只调 setup()
        不调 load()，若不显式调用一次，新建局首轮的匿名名回落会用服务端默认语言而非用户语言。
        """
        try:
            if self.session is not None and self.session.user_id is not None:
                from app.models.user import User

                u = await db.get(User, int(self.session.user_id))
                self.lang = u.lang if u is not None else None
            else:
                self.lang = None
        except Exception:
            self.lang = None

    # ── 内容源（#62 Phase 3：用户自定义 > 插件内容包 > 内置常量兜底）────
    async def load_content(self, db) -> None:
        """载入本局创建者的自定义内容覆盖（失败静默=无覆盖，绝不阻塞对局）。

        供 action / resume 等经 ``load(db)`` 的路径自动获得；创建对局路径由
        ``_create_session_in_db`` 显式调用一次（见 app/application/game_service.py）。
        """
        self._content_overrides = {}
        try:
            from app.games import content_store
            user_id = getattr(self.session, "user_id", None)
            if user_id is None or not self.game_type:
                return
            self._content_overrides = await content_store.load_user_overrides(
                db, user_id=int(user_id), game_type=self.game_type
            )
        except Exception:
            self._content_overrides = {}

    def content(self, key: str, default=None) -> list:
        """解析生效内容：用户自定义 > 插件内容包 > 内置 default（首个非空来源整段胜出）。

        引擎改动最小化示例：``pool = self.content("word_pool", _WORD_POOL)``。
        default 传 None 时回落 content_store 已登记的内置常量（无则空数组）。
        """
        from app.games import content_store
        vals = self._content_overrides.get(key)
        if vals:
            return list(vals)
        vals = content_store.plugin_content(self.game_type, key)
        if vals:
            return list(vals)
        if default is None:
            return content_store.builtin_content(self.game_type, key) or []
        return list(default)

    async def persist_event(self, db, event: dict):
        """落一条 game_event（不 commit，由调用方统一提交）。"""
        from app.models.game import GameEvent
        row = GameEvent(
            session_id=self.session.id,
            round=int(event.get("round", self.session.round or 0)),
            phase=event.get("phase", self.session.phase or ""),
            event_type=event.get("event_type", "announce"),
            actor_seat=event.get("actor_seat"),
            target_seat=event.get("target_seat"),
            content=event.get("content", ""),
            payload_json=json.dumps(event.get("payload", {}), ensure_ascii=False),
            visibility=event.get("visibility", "public"),
            private_to_seat=event.get("private_to_seat"),
        )
        db.add(row)
        self._events.append(event)
        return row

    async def persist_state(self, db) -> None:
        """把 state / players 写回 GameSession 与 GamePlayer（不 commit）。"""
        from app.models.game import GamePlayer
        session = self.session
        session.state_json = json.dumps(self.state, ensure_ascii=False)
        # phase / winner_side 由引擎直接写在 ORM 对象上（session is self.session），
        # 持久化依赖 SQLAlchemy 脏检查在 commit 时落盘——此处不需要也不应该自赋值。
        for p in self.players:
            row = await db.get(GamePlayer, p.id) if getattr(p, "id", None) else None
            if row is None:
                continue
            if getattr(p, "role", None) is not None:
                row.role = p.role
            row.alive = bool(getattr(p, "alive", True))
            row.is_spectator = bool(getattr(p, "is_spectator", False))
            row.score = int(getattr(p, "score", 0) or 0)
            priv = p.private_json
            if isinstance(priv, (dict, list)):
                row.private_json = json.dumps(priv, ensure_ascii=False)
            elif priv is not None:
                row.private_json = str(priv)
        db.add(session)

    async def finish(self, db, winner: str) -> None:
        """游戏结束：置 status/winner/finished_at（子类可覆盖补充计分）。"""
        self.session.status = "finished"
        self.session.winner_side = winner
        self.session.finished_at = now_naive_utc()
        db.add(self.session)

    def abort_in_place(self) -> None:
        """调用方直接置 aborted（不写胜负/记忆）。"""
        self.session.status = "aborted"

    # 口径2（2026-09-06 用户拍板）：引擎是否具备平局语义。默认 True=兼容现状四引擎与
    # finish(draw)；未来无 draw 收敛的引擎显式置 False——护栏 ABORT_DRAW 分流点据此走
    # 无胜负终止（abort_in_place + 告警），不伪造平局。类属性，实例可覆盖。
    has_draw_semantics: bool = True

    # ── 通用工具（人设/命名）────
    def _meta(self, seat: int) -> dict:
        return self.state.get("player_meta", {}).get(str(seat), {})

    def _set_meta(self, seat: int, **kw) -> None:
        pm = self.state.setdefault("player_meta", {})
        entry = pm.setdefault(str(seat), {})
        entry.update(kw)

    def name_of(self, seat: int, lang: str | None = None) -> str:
        m = self._meta(seat)
        name = m.get("name")
        if name:
            return name
        p = self.player_at(seat)
        if p is None:
            return tr_lang(self._resolve_lang(lang), "game_seat", seat=seat)
        if p.player_type == "user":
            # P3-1（2026-09-18）：真人玩家缺名字时不再硬编码中文，走服务端 i18n（tr_lang）。
            # lang 优先级：调用方显式传入 > 本局引擎语言（load 取 User.lang）> settings.default_lang。
            return tr_lang(self._resolve_lang(lang), "game_player_anonymous")
        return tr_lang(self._resolve_lang(lang), "game_seat", seat=seat)

    def announce(self, phase: str, **values) -> str:
        from app.games.gm import gm_announce
        return gm_announce(self.game_type, phase, lang=self._resolve_lang(None), **values)

    def system_text(self, key: str, **values) -> str:
        return tr_lang(self._resolve_lang(None), "gm_" + key, **values)

    def _resolve_lang(self, lang: str | None) -> str:
        """解析 name_of 等本地化所需语言：显式 > 引擎自身 > settings 默认。"""
        if lang:
            return lang
        if self.state.get("ui_language"):
            return self.state["ui_language"]
        if getattr(self, "lang", None):
            return self.lang  # type: ignore[return-value]
        from app.config import settings

        return getattr(settings, "default_lang", "zh")

    def persona_of(self, seat: int) -> dict:
        m = self._meta(seat)
        return {
            "personality": m.get("personality") or "自然",
            "chat_style": m.get("chat_style") or "口语化",
            "name": m.get("name") or self.name_of(seat),
        }

    def character_id_of(self, seat: int) -> int | None:
        return self._meta(seat).get("character_id") or getattr(self.player_at(seat), "character_id", None)

    def is_ai(self, seat: int) -> bool:
        p = self.player_at(seat)
        return p is not None and p.player_type == "ai" and not p.is_spectator

    def player_private(self, seat: int) -> dict:
        """某玩家私有信息（手牌/词语）dict，兼容列存储为 str 或 dict。"""
        p = self.player_at(seat)
        if p is None:
            return {}
        return _private_dict(p.private_json)

    def active_players(self) -> list:
        """非观战的玩家列表。"""
        return [p for p in self.players if not p.is_spectator]

    def in_play_players(self) -> list:
        """当前仍在对局中的玩家：非观战且存活（区别于 active_players，后者不排除已出局者）。"""
        return [p for p in self.players if not p.is_spectator and p.alive]

    async def apply_surrender(self, seat: int) -> dict:
        """通用投降（确定性，零 LLM），所有游戏共用。

        返回：
          {"ok": False, "error": ...}                                 非法投降
          {"ok": True, "end": True,  "winner": "seat_x"/"draw",
           "events": [...]}                                           投降后应结束
          {"ok": True, "end": False, "events": [...]}                 多人 3+：转观战，对局继续

        约定：调用方负责 persist_event / settle / commit；本方法只改内存状态并产出事件。
        """
        p = self.player_at(seat)
        if p is None or p.is_spectator or not p.alive:
            return {"ok": False, "error": self.system_text("error_seat_inactive")}

        name = self.name_of(seat)
        phase = self.session.phase or "surrender"
        # 投降方：判负（出局）并转为观战，后续 view/回合/信息隔离自然把他排除
        p.alive = False
        p.is_spectator = True
        # #62 Phase 3：标记投降座次——统计结算时据此把"转观战者"补记为负场（不被漏记）。
        marks = self.state.setdefault("surrendered_seats", [])
        if isinstance(marks, list) and seat not in marks:
            marks.append(seat)

        remaining = self.in_play_players()
        if len(remaining) <= 1:
            # 单人 / 双人 / 多人仅剩 2 人：投降方输，对局结束
            # 约定（P3-8）：现有引擎 min_players=2，remaining 为空只在「对方早已出局、本人再投降」
            # 时出现，故按平局收；未来若引入单人模式（player_mode="single"），该分支应判玩家负而不是 draw。
            winner = f"seat_{remaining[0].seat}" if remaining else "draw"
            return {
                "ok": True, "end": True, "winner": winner,
                "events": [{
                    "event_type": "surrender", "actor_seat": seat, "phase": "result",
                    "content": self.system_text("resign" if remaining else "resign_draw", name=name),
                    "visibility": "public", "payload": {"by_seat": seat, "ended": True},
                }],
            }

        # 多人 3+：仅转入观战，对局继续
        return {
            "ok": True, "end": False, "winner": None,
            "events": [{
                "event_type": "surrender", "actor_seat": seat, "phase": phase,
                "content": self.system_text("spectate", name=name),
                "visibility": "public", "payload": {"by_seat": seat, "ended": False},
            }],
        }

    def build_player_meta(self, name_by_seat: dict[int, dict]) -> None:
        """API 创建游戏时注入玩家元信息：{seat: {name, character_id, personality, chat_style}}。"""
        self.state["player_meta"] = {str(k): v for k, v in name_by_seat.items()}


def _private_dict(v) -> dict:
    """把列的私有 JSON（str 或 dict）解析为 dict。"""
    if isinstance(v, dict):
        return v
    try:
        return json.loads(v or "{}")
    except Exception:
        return {}


def _event_to_dict(row) -> dict:
    """GameEvent ORM 行 → dict（供视图/AI prompt 使用）。"""
    try:
        payload = json.loads(row.payload_json) if row.payload_json else {}
    except Exception:
        payload = {}
    return {
        "id": row.id,
        "round": row.round,
        "phase": row.phase,
        "event_type": row.event_type,
        "actor_seat": row.actor_seat,
        "target_seat": row.target_seat,
        "content": row.content,
        "payload": payload,
        "visibility": row.visibility,
        "private_to_seat": row.private_to_seat,
        "created_at": row.created_at.isoformat() if row.created_at else None,
    }
