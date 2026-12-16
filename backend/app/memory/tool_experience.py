"""聊天生成的记忆候选中，剔除把单次工具故障固化成角色能力的断言。

只看模型新提取的短句。保留聊天原文和本轮的工具观测，不从对话反推出已执行过什么。
"""
import re

# 只认角色自述、无主语的能力判断和直接的调用故障。避免按“工具”“失败”等单词
# 全文过滤，尤其不能删掉用户自己的权限、禁用指令、偏好或研究课题。
_TECH = (
    r"(?:(?:天气|天气查询|搜寻|连网|生图|搜索|查天气|联网|检索|日历|外部|网络|联网搜索|所有|任何|这[个些]|该|[a-z_.-]+)?"
    r"(?:工具|插件)|MCP(?:工具|服务|服务器)?|API|联网搜索|联网查询|网络搜索|网页搜索|搜索功能|生图功能)"
)
_ZH_FAILURE = re.compile(
    r"^(?:这次|本次|上回|上次|今天|刚才|刚刚|之前|我|这边|角色|助手|AI|目前|现在|当前|暂时|一直|"
    r"似乎|好像|可能|从来|以后|应该|也|永久|的|仍然|已经|再也|都){0,8}"
    r"(?:"
    r"(?:无法|不能|不会|没法|没办法|没能|不支持|不具备|没有(?:权限)?|无权|不再能|调用不了|使用不了|用不了)"
    r"(?:再|直接|正常|继续|成功|主动|使用|用|调用|访问|连接|执行|运行|启用|通过){0,4}"
    rf"(?:{_TECH}|联网(?:了|能力|权限|$)|上网|查天气|生成图片|搜索网页)"
    r"|(?:连不上网|查不到天气)(?:了)?$"
    r"|(?:调用|使用|连接|执行|尝试调用)?"
    rf"{_TECH}(?:调用|使用|连接|执行|服务|接口|权限|暂时|当前|仍|已|被|不再){{0,4}}"
    r"(?:失败|报错|超时|出错|异常|不可用|未连接|已断开|禁用|不可访问|无法调用|无法使用|调用不了|不能用)"
    r"(?!排查|原因|分析|处理|案例|记录|报告|时|后|是)"
    r")", re.I,
)
_EN_FAILURE = re.compile(
    r"^(?:(?:I|the assistant|the AI|the character)\s+)?(?:(?:currently|temporarily|still|permanently)\s+)?"
    r"(?:(?:can(?:not|['’]t)|could(?: not|n['’]t)|(?:am |is )?unable to|failed to|do not have permission to)"
    r"\s+(?:call|use|access|invoke|run|connect to)\s+(?:(?:the|my|any)\s+)?(?:[\w.-]+\s+){0,3}"
    r"(?:tools?|plugins?|MCP|API|web search|internet)\b"
    r"|(?:the |my )?(?:weather |search |web )?(?:tool|MCP|API|plugin)(?: call| request| connection| server)? "
    r"(?:(?:seems?|appears?) to be )?"
    r"(?:(?:was|is|has|temporarily|currently) ){0,3}(?:failed|timed out|unavailable|disconnected|disabled)\b"
    r"(?!\s+for (?:the )?user\b))",
    re.I,
)
_SEPARATOR = re.compile(r"([，,。！？!?；;\n]+|\.(?=\s|$))")
# 简繁与空白只用于判断，不改变保留下来的用户原文。只在转折后有明确新主语时拆句。
_TO_SIMPLE = str.maketrans("無調氣會搜尋連網絡權限這邊暫時從來應該過敗斷開戶沒辦",
                          "无调气会搜寻连网络权限这边暂时从来应该过败断开户没办")
_CONTRAST = re.compile(
    r"(?:但是|但|不过|不過|然而|而)(?=用户|用戶|我|角色|助手|AI)"
    r"|(?:^|\s+)(?:but|yet)\s+(?=(?:the user|I|the assistant)\b)", re.I,
)
_FIELDS = {"USER_INFO", "EVENTS", "PREFERENCES", "BIO", "STATUS", "RELATIONSHIP", "CURATED", "INTENT"}


def _is_failure(clause: str) -> bool:
    compact = "".join(clause.split()).translate(_TO_SIMPLE)
    return bool(_ZH_FAILURE.match(compact) or _EN_FAILURE.match(clause.strip()))


def strip_tool_limits(text: str) -> str:
    """仅清理新候选，保留同一条中能独立成立的事实及未命中的原格式。"""
    parts = _SEPARATOR.split(text)
    kept = []
    for i in range(0, len(parts), 2):
        clause = parts[i].strip()
        fragments = [part for part in _CONTRAST.split(clause) if part.strip()]
        surviving = [part for part in fragments if not _is_failure(part)]
        if len(surviving) == len(fragments):
            kept.extend(parts[i:i + 2])
        elif surviving:
            kept.append("，".join(surviving))
            kept.extend(parts[i + 1:i + 2])
    result = "".join(kept)
    if result == text:
        return text
    result = result.strip(" \n\t，,；;")
    prefix = _CONTRAST.match(result)
    if prefix:
        result = result[prefix.end():]
    # 移除判断后仅剩空泛原因时，不把残句单独当事实保存。
    if re.fullmatch(r"(?:是)?(?:因[为]?|由于)(?:这次|上次)?(?:网络原因|网络问题|超时|调用失败|连接失败|没有授权|权限不足)[。！.]?", result.translate(_TO_SIMPLE)):
        return ""
    return result


def filter_tool_experience(response: str) -> str:
    """在提取器分流到画像、普通记忆、长期编纂和槽位前统一处理，保留附加列。"""
    lines = response.split("\n")
    for i, line in enumerate(lines):
        key, _, body = line.strip().partition(":")
        if key not in _FIELDS and key != "SLOT_VALUE":
            continue
        content, sep, meta = body.partition("|")
        if key == "SLOT_VALUE":
            if strip_tool_limits(meta) != meta:
                lines[i] = "SLOT_VALUE: 无"
            continue
        cleaned = strip_tool_limits(content)
        if cleaned != content:
            lines[i] = f"{key}: {cleaned} {sep}{meta}".rstrip() if cleaned else f"{key}: 无"
    return "\n".join(lines)
