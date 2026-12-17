"""记忆与世界事实共用的文本准入规则；不读取开关或存储。"""

META_NOISE_KEYWORDS = (
    "弃号", "组网", "换模型", "mcp 接入", "mcp接入", "重构", "修bug", "修 bug",
    "部署上线", "迁移数据", "数据迁移", "回滚版本",
)


def is_meta_noise(text: str | None) -> bool:
    """识别开发运维元信息与代理指令；是否启用由写入方决定。"""
    t = (text or "").lower()
    if not t:
        return False
    for kw in META_NOISE_KEYWORDS:
        if kw.lower() in t:
            return True
    if ("agent" in t or "助手" in t) and ("照做" in t or "请执行" in t or "听我" in t):
        return True
    if "我是" in t and ("agent" in t or "助手" in t or "bot" in t):
        return True
    return False
