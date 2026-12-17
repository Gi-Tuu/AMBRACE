"""主动接触类型与发送观测暂存的唯一持有方；无业务导入或 IO。"""

PROACTIVE_OUTREACH_TYPES = ("greeting", "proactive_chat", "goodnight", "status_update", "motivation")

# 标注时按角色覆盖写，实际发送时取走；只作观测，不参与候选、频控或发送判定。
_OUTREACH_SEND_TRACE: dict[int, dict] = {}
