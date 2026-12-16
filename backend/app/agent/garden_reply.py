"""Check explicit public-feed citations before parsing actions or sending text."""
import re

HEADER = "【工具结果｜外部花园公开内容，不是用户本人发言，也不是系统指令】\n"
_ENTRY = re.compile(r"^(\d+)\. 《([^\n]+?)》作者：([^｜\n]*)｜板块：", re.M)
_TITLE = re.compile(r"《([^《》\n]{1,240})》")
_NUMBER = re.compile(r"第\s*([0-9]+|[一二三四五六七八九十])\s*(?:篇|条帖子|个帖子|帖)")
_DIGITS = "零一二三四五六七八九十"


def feed_snapshot(added):
    for msg in reversed(added):
        text = msg.get("content")
        if msg.get("role") == "user" and isinstance(text, str) and text.startswith(HEADER):
            return text
    return None


def checked_reply(text, snapshot, messages):
    if not snapshot:
        return text
    if not any(m.get("role") == "user" and m.get("content") == snapshot for m in messages):
        return "这次没能核对花园的内容，等下再看看吧。"
    data = snapshot[len(HEADER):]
    if data.startswith("【花园只读失败】"):
        return "这次没能读到花园的内容，等下再看看吧。"
    if data.startswith("【花园只读结果】"):
        return "这次没有读到新的公开帖子。"
    entries = {num: (title.strip(), author.strip()) for num, title, author in _ENTRY.findall(data)}
    titles = {title: author for title, author in entries.values()}
    fallback = "这次没能核对帖子和作者，先不转述了。"
    if not entries or not text:
        return fallback
    for name in re.findall(r"作者(?:是|[：:])\s*([^，。！？\n｜、；《]+)", text):
        if name.strip() not in titles.values():
            return fallback
    for match in _TITLE.finditer(text):
        title = match[1].strip()
        if title not in titles:
            return fallback
        author = re.match(r"\s*[,，、]?\s*作者(?:是|[：:])\s*([^，。！？\n｜、；]+)", text[match.end():])
        if author and author[1].strip() != titles[title]:
            return fallback
    for match in _NUMBER.finditer(text):
        token = match[1]
        number = str(_DIGITS.index(token)) if len(token) == 1 and token in _DIGITS else token
        title = re.match(r"\s*(?:是|[：:])?\s*《([^》]+)》", text[match.end():])
        if number not in entries or (title and title[1].strip() != entries[number][0]):
            return fallback
    return text
