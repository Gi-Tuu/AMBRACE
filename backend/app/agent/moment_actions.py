"""Execute only the current model's complete moment action, then report real results."""
from dataclasses import replace

from app.agent.actions import extract_moment, strip_moment
from app.utils.logger import get_logger

_logger = get_logger("agent.moments")


def _result_text(lang: str, result: dict) -> str:
    from app.ui_catalogs import catalogs
    packs = catalogs()
    pack = packs.get(lang) or packs.get(lang.split("-")[0]) or packs["zh"]
    if result.get("ok"):
        template = pack["messages"]["momentPublished"]
        return template.replace("{content}", str(result.get("content") or ""))
    return pack["messages"]["publishFailed"]


async def finish_chat_moment(state: dict, response: str) -> dict:
    if state.get("moment_publish_handled"):
        return await _append_result(state, state.get("moment_publish_result") or {"ok": False})
    if "MOMENT" not in (response or "").upper():
        return state
    content = extract_moment(response)
    state["ai_response"] = strip_moment(state.get("ai_response") or "")
    if (content is None or not state.get("moment_publish_allowed")
            or state.get("group_id") is not None):
        return state
    state["moment_publish_handled"] = True
    result = {"ok": False}
    try:
        from app.agent.tools import get_tool
        from app.agent.tool_runner import execute_tool
        from app.application.moment_chat_service import publish_chat_moment

        async def publish(payload):
            return await publish_chat_moment(
                payload["text"], user_id=state.get("user_id"),
                character_id=state.get("character_id"), session_id=state.get("session_id"),
            )

        spec = get_tool("moment_publish")
        if spec is not None:
            execution = await execute_tool(
                replace(spec, execute=publish), {"text": content},
                user_id=state.get("user_id"), character_id=state.get("character_id"),
                session_id=state.get("session_id"),
            )
            if execution.get("status") == "ok":
                result = execution.get("result") or result
    except Exception as exc:
        _logger.warning("Chat moment failed: %s", type(exc).__name__)
    state["moment_publish_result"] = result
    text = _result_text(state.get("lang") or "zh", result)
    messages = state.setdefault("context_messages", [])
    messages.append({"role": "system", "content": "【朋友圈执行结果】" + text + "\n本轮已经处理，不要再次发布。"})
    from app.agent.context.message_policy import _enforce_user_message_last
    _enforce_user_message_last(messages, user_index=state.get("_host_user_msg_index"))
    return await _append_result(state, result)


async def _append_result(state: dict, result: dict) -> dict:
    text = _result_text(state.get("lang") or "zh", result)
    if text in (state.get("ai_response") or ""):
        return state
    state["ai_response"] = "\n".join(filter(None, [state.get("ai_response"), text]))
    if state.get("streamed"):
        blocks = state.setdefault("stream_blocks", [])
        index = len(blocks)
        blocks.append(text)
        state["stream_display"] = state["ai_response"]
        sink = state.get("stream_sink")
        if sink is not None:
            try:
                await sink("delta", {"text": "\n" + text})
                if state.get("tts") and state.get("block_sink") is not None:
                    from app.agent.nodes import _synth_stream_block
                    url = await _synth_stream_block(text, state)
                    block = await state["block_sink"](index, text, url)
                    state.setdefault("stream_saved", []).append(block)
                    await sink("block", {"index": index, **block})
            except Exception as exc:
                _logger.warning("Chat moment receipt delivery failed: %s", type(exc).__name__)
    return state
