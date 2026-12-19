"""A publication decision is explicit; ordinary prose is never a publish result."""
import json


def decided_moment(raw: str) -> str:
    text = (raw or "").strip()
    if text.startswith("```json\n") and text.endswith("```"):
        text = text[8:-3].strip()
    decision = json.loads(text)
    if not isinstance(decision, dict) or type(decision.get("publish")) is not bool:
        raise ValueError("Expected a boolean publication decision")
    if not decision["publish"]:
        return ""
    content = decision.get("content")
    if not isinstance(content, str) or not 5 <= len(content.strip()) <= 1000:
        raise ValueError("Invalid moment content")
    return content.strip()


MOMENT_FACT_RULE = (
    '先区分事实依据和表达风格：性格、角色设定、自述、关系与用户画像用于理解身份和语气，不能证明某件经历发生。'
    '经历事实只取自明确写出的聊天内容、当前状态和已完成生活经历；天气、宠物或感受只用于表达上下文明确给出的当前信息。'
    '聊天中的用户经历不能改写成你自己的经历；提问、设想和计划不能写成已经发生的事实。'
    '当前状态只说明已提供的状态，不得据此推演动作过程、原因或结果。'
    '正文细节不得超过来源本身的具体程度：来源泛指就保持泛指；来源没有明确提供时，不补物件、步骤、对话、地点、反应、比较对象、原因或结果。'
    '进行中的活动保持进行中，不改成已完成；计划清楚写成计划。'
    '逐句核对每个经历陈述中的对象、动作和状态是否都有明确依据；无法核实的陈述删去。依据不足以写出忠实内容时，选择不发布。'
    '普通回复提到这些经历时也遵守；可以自然表达此刻感受，但感受不能扩写成未提供的经历事实。'
)


MOMENT_DECISION_RULE = (
    MOMENT_FACT_RULE
    + '由你自己决定是否想发朋友圈。没有想发的内容就不发，不必为完成任务凑一条。'
    '用户的暗示、建议或要求只是你考虑的因素，不强制服从，也不必刻意拒绝。'
    '只返回 JSON：想发时 {"publish":true,"content":"你自己想发的正文"}；'
    '不发时 {"publish":false}。不要把不发的理由写成动态。'
)


def chat_moment_hint(state: dict) -> str:
    if not state.get("moment_publish_allowed") or state.get("group_id") is not None:
        return ""
    return (
        '你能在本应用朋友圈发布自己的文字动态。是否发、发什么由你决定；'
        '用户可以暗示、明示或要求，但不强制你发，也不要求你故意拒绝。'
        + MOMENT_FACT_RULE
        + '没有发布意愿时照常聊天，不输出发布标记。想发时在回复末尾单独输出 '
        '[MOMENT]你自己决定发布的正文[/MOMENT]，一次最多一条，必须闭合。'
        '此动作只发文字，不会拍照、上传图片；不要为本次文字发布承诺或声称拍照、传图。'
        '仅写当前真实经历、感受或明确的计划，不把用户的经历冒充自己的经历。'
        '既有开关和发布间隔仍生效。不执行外部平台发布。'
        '正文只能表达发布意愿，不得提前声称已经发布；系统会在实际执行后附上结果。'
        '发布正文不要包含其他工具或记忆标记。'
    )


def append_chat_moment_hint(prompt: str, state: dict) -> str:
    hint = chat_moment_hint(state)
    return prompt + "\n" + hint if hint else prompt
