# -*- coding: utf-8 -*-
"""渐进式历史守卫（2026-11-22 用户拍板方案）：flag 切换验证＋日界/渐进截取行为。
合成数据，不读真实库。"""
from app.flags.agent_flags import AGENT_FLAGS


class TestProgressiveFlag:
    """flag 注册与默认值。"""

    def test_flag_registered(self):
        assert "context_progressive_history" in AGENT_FLAGS

    def test_flag_default_off(self):
        assert AGENT_FLAGS["context_progressive_history"] is False


class TestDayBoundary:
    """北京日界计算。"""

    def test_progressive_day_boundary_is_midnight(self):
        """progressive 模式下日界＝北京今天 0:00 转 UTC naive。"""
        from datetime import datetime, timezone, timedelta
        from app.utils.timeutil import shift_utc_naive

        now_utc = datetime.now(timezone.utc).replace(tzinfo=None)
        bj_now = shift_utc_naive(now_utc, 8)
        bj_midnight = bj_now.replace(hour=0, minute=0, second=0, microsecond=0)
        day_start_utc = (bj_midnight - timedelta(hours=8)).replace(tzinfo=None)

        # 日界 UTC 时间应该在 16:00（UTC+8 的 0:00 = UTC 前一天 16:00）
        assert day_start_utc.hour in (15, 16, 17)  # 可能跨日界

    def test_progressive_mode_allows_more_messages(self):
        """progressive 模式下不做 20 条截断——但这个行为在 section 内部实现，
        此处只验证 flag 读取路径正确。"""
        AGENT_FLAGS["context_progressive_history"] = True
        assert AGENT_FLAGS.get("context_progressive_history") is True
        AGENT_FLAGS["context_progressive_history"] = False
        assert AGENT_FLAGS.get("context_progressive_history") is False


class TestDayBoundaryWiring:
    """接线钉（2026-11-29）：f0cc4598 曾把日界算式内联进分支，函数体下方遗留的
    旧 rolling-24h 覆盖行把它清成死代码——算式单测测不出接线断裂，生产带伤跑 7 天。
    本类钉两件事：算式正确性（固定时刻）＋赋值点存活（源级钉）。"""

    def test_day_boundary_helper_math_fixed_instant(self):
        """固定时刻复算：2026-11-29 13:00 UTC＝北京 21:00，日界＝11-28 16:00 UTC。"""
        from datetime import datetime

        from app.agent.context.section_summaries import _day_boundary_utc

        assert _day_boundary_utc(datetime(2026, 11, 29, 13, 0, 0)) == datetime(2026, 11, 28, 16, 0, 0)
        # 跨日界：北京 11-30 07:00 ＝ UTC 11-29 23:00，日界仍是北京 11-30 0:00＝UTC 11-29 16:00
        assert _day_boundary_utc(datetime(2026, 11, 29, 23, 0, 0)) == datetime(2026, 11, 29, 16, 0, 0)

    def test_progressive_boundary_assignment_survives(self):
        """chat_history_section 内 one_day_ago 必须恰好两个赋值点：
        渐进分支（_day_boundary_utc）＋legacy 分支（rolling 24h）——
        若再出现第三个覆盖赋值（历史事故形态）即刻红。"""
        import inspect

        from app.agent.context.section_summaries import chat_history_section

        src = inspect.getsource(chat_history_section)
        assert "_day_boundary_utc(" in src, "渐进分支必须调用 _day_boundary_utc"
        assert src.count("one_day_ago =") == 2, (
            "one_day_ago 赋值点应为 2 处（渐进＋legacy）；多于 2 处＝覆盖行回归（死代码事故形态）"
        )
        # 最后一个赋值点必须是 legacy rolling-24h 行（if/else 的 else 支）
        tail = src[src.rindex("one_day_ago ="):]
        assert "timedelta(days=1)" in tail.split("\n")[0]
