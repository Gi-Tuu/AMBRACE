# -*- coding: utf-8 -*-
"""开关目录元数据（A4，2026-09-20）：把 App 侧硬编码的「高级开关目录」改由后端下发。

设计要点：
- 键的唯一真源是 ``app/flags/agent_flags.py`` 的 AGENT_FLAGS（断点 #8 起从 ``app/agent/loop.py`` 下沉，``loop.py`` 仅 re-export）；本模块**只**提供展示元数据
  （标题/说明/分组/顺序/是否常用），不参与开关的读写与生效判定；
- 文案面向用户（一句话，可读），不出现 flag/DB/prompt 等实现术语；zh / en 成对提供；
- ``visible=True`` = App「常用开关」直显（与 App 侧 _visibleKeys 的 10 键一致），
  其余键收进折叠的高级区；
- ``scope`` 不在这里重复定义，一律由 ``flag_service.USER_SCOPED_FLAG_KEYS`` 推导
  （user=按账号生效 / server=服务器级），避免两套真源漂移；
- 纯内存字典，无 IO：``AGENT_FLAGS`` 有 70+ 键，meta 拼接是 O(n) 纯内存。

新增键时：AGENT_FLAGS 加键后**必须**在本表补一行（缺项由
tests/test_flag_catalog_metadata.py 兜底失败）；未登记的键会落进「其他」组并以键名当标题，
不会丢失，但说明会是通用兜底文案。
"""
from app.ui_catalogs import builtin

_EN = builtin("en")

# 分组：顺序即界面从上到下顺序（对齐 App 侧 feature_flag_catalog.dart 的 _groupOrder）
CATALOG_GROUPS: list[dict] = [
    {'id': 'agent', 'order': 1, 'label_zh': '智能体运行与认知', 'label_en': 'Agent Runtime & Cognition'},
    {'id': 'proactive', 'order': 2, 'label_zh': '主动消息', 'label_en': 'Proactive Messages'},
    {'id': 'games', 'order': 3, 'label_zh': '群聊小游戏', 'label_en': 'Group Chat Games'},
    {'id': 'life', 'order': 4, 'label_zh': 'AI 自主生活', 'label_en': 'AI Autonomous Life'},
    {'id': 'lifesense', 'order': 5, 'label_zh': '生命感增强', 'label_en': 'Life-like Enhancements'},
    {'id': 'outreach_natural', 'order': 6, 'label_zh': '主动消息自然化（B1）',
     'label_en': 'Natural Proactive Outreach (B1)'},
    {'id': 'memory', 'order': 7, 'label_zh': '记忆检索与注入（实验灰度）',
     'label_en': 'Memory Retrieval & Injection (Beta)'},
    {'id': 'curated', 'order': 8, 'label_zh': '编纂知识与前瞻意图', 'label_en': 'Curated Knowledge & Foresight'},
    {'id': 'cross_char', 'order': 9, 'label_zh': '跨角色用户事实（B1）',
     'label_en': 'Cross-character User Facts (B1)'},
    {'id': 'working', 'order': 10, 'label_zh': '工作记忆（M3）', 'label_en': 'Working Memory (M3)'},
    {'id': 'provider', 'order': 11, 'label_zh': '插件与提供商', 'label_en': 'Plugins & Providers'},
    {'id': 'pacing', 'order': 12, 'label_zh': '主动投放节制（B1）', 'label_en': 'Proactive pacing (B1)'},
    {'id': 'review', 'order': 13, 'label_zh': '主动复习与回忆化（H）', 'label_en': 'Review & reminiscence (H)'},
    {'id': 'channel', 'order': 14, 'label_zh': '渠道绑定与群认知', 'label_en': 'Channel binding & group cognition'},
    {'id': 'tool_trace', 'order': 15, 'label_zh': '工具轨迹治理', 'label_en': 'Tool trace governance'},
    {'id': 'device_action', 'order': 16, 'label_zh': '行动通道', 'label_en': 'Device Action Channel'},
    # 兜底组：未登记键落这里（App 侧同名「其他高级开关」，排在最后）
    {'id': 'other', 'order': 99, 'label_zh': '其他高级开关', 'label_en': 'Other Advanced Flags'},
]

OTHER_GROUP = 'other'
_GROUP_ORDER: dict[str, int] = {g['id']: g['order'] for g in CATALOG_GROUPS}
_UNKNOWN_ORDER = 9999          # 未登记键的组内顺序（排在同组最后）
_UNKNOWN_DESC_ZH = '高级运行时开关，普通使用保持默认即可，无需调整。'
_UNKNOWN_DESC_EN = _EN['flag.unknown.desc']

# ── 每键一行：(key, group, order, visible, title_zh, desc_zh) ──
# order 口径：visible=True 的键取 1..10（= App 常用开关的既有排列），其余键取
# 「组号×100 + 组内序号」，保证按 order 排序即可还原既有界面顺序。
_FLAG_ROWS: list[tuple] = [
    # ── 智能体运行与认知 ──
    ('weave_3d', 'agent', 1, True, '织库 3D 视图', '在织库里用 3D 方式查看记忆关系网。'),
    ('agent_social_light_context', 'agent', 2, True, '社交精简背景',
     '社交短回复只带精简背景，响应更快、更省资源。'),
    ('agent_loop_group_chat', 'agent', 3, True, '群聊统一回复流程',
     '群聊回复接入各自记忆与背景，各角色互不串线。'),
    ('agent_loop_social', 'agent', 4, True, '外部动态主动搭话',
     'AI 主动提它在外部看到的新动态、到点的节日提醒时，会带上自己的记忆和你们的背景，也不会把外来的内容当成你俩的事记下来。'),
    ('agent_loop_scheduler', 'agent', 102, False, '主动任务过程留痕',
     '把到点提醒、主动关心这些任务的处理过程记下来，只用于排查问题；关掉也不影响这些提醒本身。'),
    ('agent_loop_chat', 'agent', 101, False, '聊天工具统一入口',
     '只管聊天里日历备注、备忘录这类本地工具的记录方式；关掉也照常记录，只是换旧的保存路径。'),
    ('context_budget_reserve', 'agent', 105, False, '长对话预算预留与裁剪留痕',
     '对话很长时，先给回复和工具各留出一块空间，再对超出的背景内容做取舍，并记下这次裁掉了什么，'
     '避免要紧的部分被悄悄丢掉却查不到。'),
    ('context_progressive_history', 'agent', 128, False, '旧对话摘要渐进缩短',
     '越早的对话摘要只保留开头的一部分、留得越少，把位置让给最近的对话；'
     '记忆本身不受影响，关闭时与现在完全一样。'),
    ('observation_label_v1', 'agent', 106, False, '工具结果标注出处',
     '它用完搜索、备忘录这类工具后，给自己留的那条结果会额外标上「这条有多确定、出自哪个工具」，'
     '方便它分辨信息可靠程度；只影响它自己怎么看这条结果，不影响它说什么、也不影响你看到的回复。'
     '默认关闭，关闭时与现在完全一样。'),
    ('projection_inject_v1', 'agent', 127, False, '对话状态校准',
     '回复前参考当前身份、现状和进行中的事项。可随时关闭；不会额外生成回复。'),
    ('cognitive_projection_shadow', 'agent', 107, False, '认知笔记留痕（实验）',
     '开启后，角色会在后台把自己的「这一刻知道什么、正在关注什么、手头在办什么」记一笔实验笔记，'
     '用来核对它的判断有没有跑偏；这些笔记不会说给你听，也不会改变它回复你的内容。'
     '默认关闭，关闭时它不会为这件事多做任何查询。'),
    ('decision_contract_shadow', 'agent', 108, False,
     '决定过程留痕（实验）',
     '开启后，角色每说完一句话，会在后台记一条笔记：这一步它做了什么、为什么这么做、当时受哪些限制。'
     '这些笔记只用来核对它的判断有没有跑偏，不会改变它说什么，也不会给你看到任何额外内容。默认关闭。'),

    # ── 主动消息 ──
    ('proactive_naturalness_score', 'proactive', 201, False, '主动消息自然度评分',
     '发出前先打分，太生硬就重写一次，仍然别扭就不发。'),
    ('proactive_inactive_char_skip', 'proactive', 203, False, '久未互动的角色免打扰',
     '近一天没有互动的角色不再主动搭话，把额度留给常聊的角色。'),
    ('proactive_strategy_plugins', 'proactive', 204, False, '内容策略交给插件',
     '改由策略插件决定主动内容，内核不再重复产出同类内容。'),
    ('proactive_segment_guard', 'proactive', 205, False, '分块护栏',
     '发送前过滤残缺句子与空段落，并做常识校验，避免发出半句话。'),
    ('proactive_topic_guard', 'proactive', 206, False, '同一话题不重复催',
     '你已经回应过、说过不用了，或同一件生活小事几小时内已被提过两次时，它就先不在这件事上主动念叨你。'),
    ('two_pass_trace', 'proactive', 207, False, '开口前先读一遍现状',
     '主动发消息前，先把它已知的当前状况（正在进行的事、你的近况、还没完成的约定）摆在最前面，'
     '减少拿已经过时的情况当作此刻继续说。只影响它怎么组织措辞，不会因此多叫一次模型。'),
    ('two_pass_trace_all_chars', 'proactive', 208, False, '两遍重读全量放开',
     '两遍重读：对所有角色放开（默认关；开=不再看灰度白名单）'),
    ('proactive_self_search', 'proactive', 209, False, '主动搭话时自行查证',
     '它主动找你说话时，遇到没把握的信息可以先自己查一下；查到什么，用得上才自然地说，用不上也可以不提。'
     '默认关闭，关掉时与现在完全一样。'),
    ('phone_auto_notify_mention', 'proactive', 210, False, '主动提起手机通知',
     '它主动跟你聊手机上刚收到的消息前，会先看这个角色是否还主动找你、以及免打扰和频控限制。'
     '默认开启；关掉后它不再主动提起这些内容，手机上的信息照常只在你问起时使用。'),

    # A39 批 2a（10-09）：实验闸，默认关＝记约定的方式与现在逐字节一致
    ('proactive_freshness_shadow', 'proactive', 212, False, '开口前再看一眼现状（只记录，实验）',
     '开启后，它在生成主动消息前会先回头看一眼现状（比如你那句话之后有没有接着说别的、那个话头还算不算未完成），并把判断结果记进开发日志；**这一步不改变它发不发消息**，只攒读数。默认关闭，关闭时不会多查任何东西。'),
    ('proactive_freshness_gate', 'proactive', 213, False, '开口前先看现状，过期就不说',
     '开启后，上一步的判断真的会生效：如果那件事已经不用提了（你已经接着说过、或话题早已收尾），这条主动消息就不生成、不花这次调用。需要同时打开上一项才有效果。默认开启（2026-11-11 起常驻）。'),

    # A40（A37 批 3，10-10）：闸③两档（发送前最后一眼），默认两个都关＝一条额外复查都不发
    ('proactive_gate3_shadow', 'proactive', 214, False, '发出去前再看一眼（只记录，实验）',
     '开启后，它在把主动消息发出去之前会再回头看一眼当下的情况（你在那之后有没有又说了话、这一小时的额度是否已经用完），'
     '并把看到的结论记进开发日志；**这一步不改变它发不发消息**，只攒读数。默认关闭，关闭时不会多查任何东西。'),
    ('proactive_gate3_enforce', 'proactive', 215, False, '发出去前再看一眼，情况变了就不发',
     '开启后，上一步的结论真的会生效：如果那段时间里你已经接着说了别的、或这一小时该说的已经说够了，这条就先不发，'
     '也不会被记成已经发过——排着的后续内容仍会在合适的时候继续。需要同时打开上一项才有效果。默认关闭。'),

    # ── 群聊小游戏 ──
    ('group_chat_games', 'games', 301, False, '小游戏总开关',
     '小游戏功能的总开关：关闭后玩法列表清空、也不能从面板开局，卡住的对局不再自动推进；已经开始的对局仍可查看。'),

    # ── AI 自主生活 ──
    ('life_loop_enabled', 'life', 401, False, '自主生活循环',
     '每隔一段时间让角色自主决定下一步做什么，形成自己的生活节奏。'),
    ('life_loop_llm', 'life', 402, False, '生活文案生成',
     '允许用大模型写生活动态，每个角色每天最多两次，更生动也更费资源。'),
    ('life_home_worldmap_enabled', 'life', 404, False, '小家大地图',
     '小家里用一整张地图展示各个房间和角色当前所在位置；关掉则回到原来的单个房间视图。'),
    ('promise_self_side_split', 'life', 405, False, '承诺按受益方分流',
     '角色自己办的事到点自己回来说明，不再反过来叫你。'),
    ('life_share_enabled', 'lifesense', 503, False, '活动自然分享',
     '做完一件事后，角色会在合适的时机自然地跟你提一句。'),
    ('life_state_semantics_v1', 'lifesense', 562, False, '状态口径分工',
     '体力见底优先睡、长期疲劳单独触发休息，不再把两者混用（默认关）。'),
    ('life_state_dead_fields_v1', 'lifesense', 563, False, '死字段收敛',
     'focus 改为从体力实时推导（不再落库），活动日志停写无人读取的 mood_delta（默认关）。'),
    ('vector_auto_repair', 'memory', 721, False, '向量缺失自动补建',
     '每日向量对账发现缺失时自动重嵌补齐，不再只告警（默认关）。'),
    ('memory_correction_supersede_v1', 'memory', 722, False, '纠错检索取代链',
     '用户明确改口且无引用出处时：检索矛盾旧记忆并由模型确认后取代（取代链需同时开启，默认关）。'),
    ('proactive_tick_cache', 'memory', 720, False, '主动 tick 缓存',
     '同一轮主动检查里只查一次角色集合，减少重复数据库查询（默认关）。'),
    ('working_state_parse_tolerant_v1', 'memory', 724, False, '工作记忆容错解析',
     '模型输出夹带文字或截断时容错提取 JSON 并重试一次，避免工作记忆写入被静默丢弃（默认关）。'),
    ('vector_content_check_v1', 'memory', 723, False, '向量内容对账',
     '比对库内内容哈希与向量 metadata，发现同 ID 内容漂移并补建（默认关）。'),
    ('memory_lifecycle_view_v1', 'memory', 726, False, '记忆生命周期视图',
     '在记忆详情里看到它处于哪个生命周期位置（版本、是否已被新记忆取代、来源事件与写入记录）。'),
    ('memory_action_first_v1', 'memory', 725, False, '先记下再解释',
     '交代要记的事时先把条目落下来，再在回复里解释或追问；信息不全也先按已知部分记下。'),
    ('memory_content_revision_v1', 'memory', 721, False, '内容改写闭环',
     '手动改写记忆内容后同步证据键并留痕，避免证据与内容失配（默认关）。'),
    ('memory_grading_v1', 'memory', 719, False, '记忆分级落地',
     '未标注的记忆不再被当成事实，推断与计划不会晋升为核心记忆（默认关）。'),
    ('memory_write_gate_v1', 'memory', 718, False, '直写记忆分级归属',
     '把内心模拟、派生摘要与工作状态按推断处理，并禁止插件自报记忆来源（默认关）。'),
    ('life_settle_dt_v2', 'lifesense', 561, False, '生活结算按时长计',
     '生活状态按真实经过时间结算，夜间只结算一次、离线后按停机时长补算（默认关）。'),
    ('proactive_kernel_full_gate', 'lifesense', 560, False, '直发通道全量内核闸',
     '给状态触发路径补上久未互动停发、每小时上限与夜间睡眠静默三项检查（默认关）。'),
    ('preoccupation_enabled', 'lifesense', 504, False, '心事微澜',
     '闹别扭、吃醋或情绪低落之后，它会把这份心思压在心底几天，情绪也跟着偏低，直到你哄一句或时间慢慢冲淡。'),

    # ── 主动消息自然化（B1）──
    ('proactive_outreach_v2', 'outreach_natural', 10, True, '主动消息自然化',
     '按闲置时长和手头素材挑一个自然的由头再找你，少硬接旧话题。'),
    ('emotion_drive_modulation', 'outreach_natural', 12, False, '情绪影响惦记程度',
     '它惦记你的那份心情，会跟着它自己的情绪变快或变慢；关掉后完全按原来的节奏，不受情绪影响。'),
    ('relational_drive_shadow', 'outreach_natural', 11, False, '惦记程度后台观察',
     '在后台悄悄记下角色对你的「想念、牵挂、想分享」这些感觉随时间起伏的痕迹，只用于核对效果，'
     '不改变任何回复、主动消息和发送时机。默认关闭。'),
    ('thought_pool_shadow', 'outreach_natural', 13, False, '聊天话题储备后台观察',
     '在后台把角色日常里冒出来的小事（做完的一件事、新听到的说法、没人接的一句话）按每天限量'
     '整理成一份话题储备，只用于核对整理得合不合适；不改变任何回复、主动消息、发送时机和措辞。'
     '默认关闭。'),
    ('message_shape_notify_limit', 'outreach_natural', 14, False, '通知里的话收成一句',
     '对方不在线时，提醒角色把要说的收成一句短的，通知里也能看全；聊天记录仍保留完整内容。'
     '默认开启（2026-11-12 起常驻）。'),
    ('thought_pool_v1', 'outreach_natural', 15, False, '聊天话题储备真正派上用场',
     '把后台整理好的话题储备，在角色主动开口或聊天时真正用作谈资（只换「聊哪件事」，'
     '不改变何时发、发几条和任何发送时机）。默认开启（2026-11-11 起常驻）。'),

    # ── 记忆检索与注入（实验灰度）──
    ('memory_temporal_recall', 'memory', 701, False, '时间线索记忆检索',
     '你提到具体时间时，额外按那个时间段再找一遍记忆。'),
    ('memory_recall_second_hop', 'memory', 702, False, '主动补查记忆',
     '允许角色在回答前再补查一次记忆，答案更完整。'),
    ('memory_story_assemble', 'memory', 703, False, '记忆成段叙述',
     '把同一件事的前后记忆串成一小段有前因后果的叙述再使用；需先开启记忆自动挂链，否则没有变化。'),
    ('memory_peak_cutoff', 'memory', 704, False, '记忆自然收敛',
     '相关度整体偏低时自动减少条数，不再硬凑。'),
    ('memory_chain_builder', 'memory', 705, False, '记忆自动挂链',
     '新记忆会自动挂到相近的旧记忆上，形成可追溯的记忆链。'),
    ('memory_tiered_decay', 'memory', 707, False, '记忆分层衰减',
     '有把握的事记得更久，没把握的推测忘得更快；重要的事到点后先收存起来而不是直接删掉，之后还能找回。'),
    ('memory_trace_debug', 'memory', 709, False, '记忆运行留痕',
     '把找记忆、淡忘、合并、降级这些过程的详细留痕记下来，只用于排查问题，不改变任何回复内容。'),
    ('memory_supersede', 'memory', 710, False, '改口后收起旧记忆',
     '你明确纠正过的事，被推翻的旧记忆会正式收起来，连怀旧、复习也不再翻出；关掉则它们仍可能被想起。'),
    ('current_facts_active_only', 'memory', 711, False, '近况只用最新信息',
     '描述你的近况时只采用最新信息，旧信息不再冒充现状。'),
    ('memory_source_proof_v1', 'memory', 717, False, '记忆来源证明（实验）',
     '为记忆保留可核验的来源证明；默认关闭，普通使用无需调整。'),
    ('memory_write_receipt', 'memory', 714, False, '记忆写入回执',
     '每条记忆写入时留一条回执，方便确认与排查。'),
    ('memory_admission_gate', 'memory', 715, False, '记录准入把关',
     '记东西前先过一道规则：它自己推测的会标为待核实、不冒充你说过的，跟你无关的技术杂讯也不会入库，长期事实另外查重、判矛盾。'),
    ('vector_user_scope', 'memory', 717, False, '向量按账号隔离',
     '向量记忆按账号分开读取，不同账号之间互不可见。'),
    ('survival_checklist', 'memory', 718, False, '长对话压缩后仍记住要紧事',
     '对话很长时，较早的内容会被收拢压缩；这条把「你正在推进的目标、还没办完的约定、你说过的硬性要求」单独保住，'
     '压缩后也不丢，减少它拿已经过时的情况当作此刻继续说。'),
    ('decision_layer_shadow', 'memory', 719, False, '重要程度与归类判断留痕',
     '在“这条记忆有多重要”“这是往事还是安排”这类自动判断上，额外记一条过程留痕，便于事后核对判断得准不准；'
     '判断结果与现在完全一样，不会因此改任何东西，关掉则不留这条记录。'),
    ('fact_lifecycle_policy', 'memory', 720, False, '事实过期口径留痕',
     '按一张统一的策略表统计每类记忆的留存与过期情况，默认只在后台记录、不改动任何内容；'
     '拨到最高档时，只把已过期的安排标为过时——不再当作此刻的情况，也不删除任何记录。'),
    ('recall_gate_shadow', 'memory', 721, False, '检索时机判断留痕',
     '每一轮回复前额外记一条「这一轮要不要翻记忆」的判断过程，便于事后核对该判断准不准；'
     '是否会翻记忆与现在完全一样，不会因此改任何东西，关掉则不留这条记录。'),
    ('recall_gate', 'memory', 723, False, '寒暄轮次不翻记忆',
     '只在明显是打招呼、道晚安这类没有内容的短话上跳过翻记忆这一步；只要有实质内容、'
     '或像在问以前的事，照旧会去翻。默认关闭，关掉时与现在完全一样。'),
    ('ai_rating_vote3', 'memory', 724, False, '评星多看几轮再决定',
     '它给自己记的东西打分时，会多打几轮再看多数意见（只先记下，不改打分结果）；默认关闭。'),
    ("write_dedup_active_only", "memory", 723, False, "写入去重只认现行记录", "新记忆入库查重时只跟仍然有效的记录比对，避免新内容被已经失效的旧记录吞掉。默认关闭。"),
    ("perception_source_tag", "memory", 724, False, "手机观察单独归类", "从手机屏幕上看到的内容单独归类存放，不跟你亲口说过的话混在一起，两者也不会互相吞并。"),
    ("perception_isolate", "memory", 725, False, "手机观察不进长期画像", "屏幕上看到的内容，在你确认「这是真的」之前，不参与核心记忆晋升、也不进摘要和身份画像；对话里仍然找得到。默认关闭。"),
    ("recall_recency_bonus", "memory", 726, False, "近期的事优先想起", "同样对得上号时，刚发生的事排在前面，很久以前的往后靠一靠；找到的条数不变。默认关闭。"),
    ("recall_neighbor_block", "memory", 727, False, "想起一件，顺带想起前后的事", "找到某段记忆时，如果这一轮还留着空位，会顺带带上它前后半小时内记下的事；不占用已经找到的位置。默认关闭。"),
    ("recall_entity_match", "memory", 728, False, "按人名和称呼想起事", "你话里提到某个人（名字、小名、「我妈」这类称呼）时，除了意思相近的内容，也会把原文写着这个称呼或它等价说法的事一起找出来，跟其他线索一起排，不单独插队。默认关闭。"),

    ('marker_requires_user_evidence', 'memory', 729, False, '它自己记的先核对一遍',
     '它自己写下的记录会先对照你本轮说过的话核一遍，找不到依据的在后台留一条记录，便于事后核对得准不准；'
     '记录方式与现在完全一样，不会因此改动或删除任何内容，关掉则不留这条记录。'),
    ('actor_semantics_shadow', 'memory', 730, False, '谁说的话记在谁名下（先只留痕）',
     '新记录入库前会另外核一遍「按统一口径该记在谁名下」，跟当前实际记法不一致时只在后台留一条痕迹，'
     '便于事后核对得准不准；不改动任何记录，也不影响它说什么、记什么，关掉则不核这一遍。'),
    ('memory_fallback_shadow', 'memory', 731, False, '它没记下的事，系统代记（先只留痕）',
     '开启后，如果这一轮对话里它既没写日历也没写备忘，而**你亲口说了「记一下／提醒我＋日期」**，系统会按固定规则补一条，并只在开发日志里留下"本来会补什么"。这一步**一个字都不写进你的日历或记忆本**，只攒读数，用来先看清"代记会不会记错"。默认关闭，关闭时这条链路什么都不多做。'),
    ('memory_fallback_gate', 'memory', 732, False, '它没记下的事，系统真的补上',
     '开启后，上一步算出来的东西才会真的出现在你的小手机日历里：只在你说「记一下／提醒我＋日子」而它没落标记时补，正文用你的原话不重写，认不出日期或只是"每到某天"这种周期约定就**一律不补**。需要上一项先打开？不需要——这一项单独可用，但建议先开上一项看一批留痕再开本项。默认关闭，回退＝关掉本项并删掉补出来的那几条。'),
    ('curated_knowledge', 'curated', 801, False, '长期知识层',
     '角色设定、你的硬档案等长期知识始终在场，不随记忆淡忘。'),
    ('prospective_intent_enabled', 'curated', 802, False, '未来约定记录',
     '对话里出现「以后要做的事」时记下来，留作以后提起。'),
    ('global_user_facts', 'cross_char', 5, True, '跨角色共享你的近况',
     '开启后你的近况会在所有角色之间共享，避免角色停留在旧印象。'),
    ('user_fact_location', 'cross_char', 6, True, '位置与城市',
     '记录你所在的城市或位置，用于日常寒暄与主动关心。'),
    ('user_current_location_share', 'cross_char', 7, True, '位置跨角色共享',
     '只把「你在哪」这一类信息共享给所有角色，敏感类别仍需单独开启。'),
    ('user_fact_relationship', 'cross_char', 8, True, '感情状态（隐私）',
     '记录你的感情状态，属敏感信息，需你单独开启。'),
    ('user_fact_health', 'cross_char', 9, True, '健康状况（隐私）',
     '记录你的健康近况，属敏感信息，需你单独开启。'),
    ('cross_char_fact_projection', 'cross_char', 902, False, '变化留痕',
     '在「跨角色对齐」开启的前提下，你的近况发生更新时，记忆本里会额外留一条同步记录。'),
    ('user_fact_job', 'cross_char', 903, False, '工作与学业', '记录你的工作或学业近况。'),
    ('user_fact_living', 'cross_char', 904, False, '居住状况', '记录你是独居还是和谁一起住。'),
    ('user_fact_goal_state', 'cross_char', 905, False, '近期目标与状态',
     '记录你最近在忙什么、状态如何。'),

    # ── 工作记忆（M3）──
    ('working_state_enabled', 'working', 1001, False, '工作记忆积累',
     '每轮对话后记录当下的认知状态，为后续回复做准备。'),
    ('working_state_inject', 'working', 1002, False, '工作记忆注入',
     '把记录下来的状态带进回复，让对话更连贯。'),

    # ── 插件与提供商 ──
    ('provider_registry', 'provider', 1101, False, '模型服务注册口',
     '允许通过插件注册新的模型或语音服务，并按配置选用。'),
    ('plugin_disabled_route_gate', 'provider', 1102, False, '插件停用后彻底不可访问',
     '插件被停用后，它的接口与页面也一并停止响应。'),
    ('plugin_capability_notes', 'provider', 1105, False, '插件能力说明校验',
     '校验插件 manifest 的可选字段 capability_notes（每条权限声明的 why / risk / data），默认开启。'
     '开启后，插件自述为高风险的能力，在权限校验临时出错时会被拒绝（宁可拦下不误放）。'
     '关＝整段不解析、也不据此收紧，旧插件不受影响。声明只是说明，授权仍是门禁。'),
    ('plugin_user_scope', 'provider', 1103, False, '插件列表按账号收敛',
     '插件列表只看得到内置插件与自己家庭安装的插件，别的家庭装的插件不再出现。'),
    ('plugin_runtime_scope', 'provider', 1104, False, '插件功能按账号隔离',
     '别人家庭安装的插件不再参与你的对话、工具与页面，插件也不能替你操作别人的角色数据。'),
    ('openai_compat_endpoint', 'provider', 1106, False, '通用对话接口（内部验证）',
     '开放一个标准格式的对话接口，让第三方工具用你自己的角色对话；每次调用都独立，'
     '服务端不留存对话、不写记忆。默认关闭。'),

    # ── 主动投放节制（B1）──
    ('outreach_session_rate_v1', 'pacing', 1203, False, '会话级节流',
     '同一会话的消息限制条数与最小间隔，避免连环催促。'),

    # ── 主动复习与回忆化（H）──
    ('review_plan_expire_stale', 'review', 1304, False, '过期安排自动标记',
     '每日维护时把过期的安排自动标为已过时。'),
    ('review_plan_validity_extract', 'review', 1305, False, '记录安排有效期',
     '记录安排时附带有效期，便于以后判断是否已过期。'),

    # ── 渠道绑定与群认知 ──
    ('channel_binding_v2', 'channel', 1401, False, '渠道绑定按账号独立',
     '外部聊天渠道由每个账号各自绑定自己的角色，互不共用；关掉则退回所有账号共用同一条旧绑定。'),
    ('domain_event_log_enabled', 'channel', 1402, False, '事件流水记录',
     '把系统里的关键事件记成流水，方便审计与排查。'),
    ('domain_event_retention_days', 'channel', 1403, False, '事件流水保留天数',
     '事件流水保留多久，0 表示永久保留；数值型，无法在 App 内热改。'),
    ('group_cognition_v2', 'channel', 1404, False, '群聊认知升级',
     '让群里形成共享记忆与群体认知，还需逐个群单独开启。'),
    ('group_memory_compact', 'channel', 1405, False, '群记忆夜间合并',
     '超过一周的群记忆每晚合并成一条摘要，旧记录软删除。'),
    ('account_purge_scheduler', 'channel', 1406, False, '回收站到期自动清除',
     '宽限期到期的回收站账号，在夜间低峰自动彻底删除；默认开启（起常驻），关闭即停止夜间清除。'),

    # ── 工具轨迹治理 ──
    ('device_actions_enabled', 'device_action', 1601, False, '手机操作总开关',
     'AI 能不能在你的手机上替你做事（打开应用、点按、输入文字）的总闸；关掉后这类请求一律不执行。默认关闭。'),
    ('device_actions_plugin_enabled', 'device_action', 1602, False, '插件提交手机操作',
     '在总开关已开的前提下，允许被放开的插件提交手机操作请求；没被放开的插件仍会被拒绝。默认关闭。'),
    ('device_actions_force_dry_run', 'device_action', 1603, False, '只看结论不动手机',
     '开启后，即使各项许可都已通过，也只给出判断结论，不会真的去操作手机。默认开启。'),
]

FLAG_CATALOG: dict[str, dict] = {
    row[0]: {
        'title_zh': row[4], 'title_en': _EN.get(f'flag.{row[0]}.title', row[4]),
        'desc_zh': row[5], 'desc_en': _EN.get(f'flag.{row[0]}.desc', row[5]),
        'group': row[1], 'order': row[2], 'visible': bool(row[3]),
    }
    for row in _FLAG_ROWS
}
del _EN


def ui_strings(code: str) -> dict[str, str]:
    language = "en" if code == "en" else "zh"
    values = {"flag.unknown.desc": _UNKNOWN_DESC_EN if code == "en" else _UNKNOWN_DESC_ZH}
    for key, meta in FLAG_CATALOG.items():
        for field in ("title", "desc"):
            values[f"flag.{key}.{field}"] = meta[f"{field}_{language}"]
    return values


def _is_zh(lang: str) -> bool:
    '''语言判定：zh*（含 zh-CN / zh-Hans）走中文，其余走英文；缺省 zh。'''
    return str(lang or 'zh').lower().startswith('zh')


def _user_scoped_keys() -> frozenset:
    '''按账号生效的键集合（唯一真源 = flag_service，本模块不复制一份）。'''
    from app.application.flag_service import USER_SCOPED_FLAG_KEYS
    return USER_SCOPED_FLAG_KEYS


def meta_for(key: str, lang: str = 'zh') -> dict:
    '''单键展示元数据（O(1) 纯内存；未登记键落「其他」组、标题用键名）。

    返回 {title, desc, group, group_order, order, visible} —— App 端 meta 字段契约。
    '''
    zh = _is_zh(lang)
    m = FLAG_CATALOG.get(key)
    if m is None:
        return {'title': key or '', 'desc': _UNKNOWN_DESC_ZH if zh else _UNKNOWN_DESC_EN,
                'group': OTHER_GROUP, 'group_order': _GROUP_ORDER[OTHER_GROUP],
                'order': _UNKNOWN_ORDER, 'visible': False}
    group = m['group'] if m['group'] in _GROUP_ORDER else OTHER_GROUP
    return {'title': m['title_zh'] if zh else m['title_en'],
            'desc': m['desc_zh'] if zh else m['desc_en'],
            'group': group, 'group_order': _GROUP_ORDER[group],
            'order': m['order'], 'visible': bool(m['visible'])}


def catalog_for(keys, lang: str = 'zh') -> list[dict]:
    '''按分组产出目录：[{group, group_order, items:[{key, title, desc, order, visible, scope}]}]。

    纯内存 O(n)：n = 传入键数（AGENT_FLAGS 全量约 78）；分组按 CATALOG_GROUPS 顺序、
    组内按 order 排序；未登记键进「其他」组。
    '''
    zh = _is_zh(lang)
    user_scoped = _user_scoped_keys()  # 一次取齐，避免逐键导入（O(n) 纯内存）
    buckets: dict[str, list[dict]] = {}
    for k in keys or []:
        m = FLAG_CATALOG.get(k)
        if m is None:
            item = {'key': k, 'title': k or '',
                    'desc': _UNKNOWN_DESC_ZH if zh else _UNKNOWN_DESC_EN,
                    'order': _UNKNOWN_ORDER, 'visible': False}
            group = OTHER_GROUP
        else:
            group = m['group'] if m['group'] in _GROUP_ORDER else OTHER_GROUP
            item = {'key': k, 'title': m['title_zh'] if zh else m['title_en'],
                    'desc': m['desc_zh'] if zh else m['desc_en'],
                    'order': m['order'], 'visible': bool(m['visible'])}
        item['scope'] = 'user' if k in user_scoped else 'server'
        buckets.setdefault(group, []).append(item)
    out = []
    for g in CATALOG_GROUPS:  # 已按 order 升序
        items = buckets.get(g['id'])
        if not items:
            continue
        items.sort(key=lambda i: (i['order'], i['key']))
        out.append({'group': g['id'], 'group_order': g['order'],
                    'label_zh': g['label_zh'], 'label_en': g['label_en'],
                    'label': g['label_zh'] if zh else g['label_en'],
                    'items': items})
    return out
