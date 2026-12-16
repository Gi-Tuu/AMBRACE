part of 'world_settings_screen.dart';

// 老服务直接返回 JSON 字符串；新服务已解析为数组。
List<String> _words(Object? raw) {
  if (raw is String) {
    try {
      raw = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
  }
  return raw is List ? raw.whereType<String>().toList() : const [];
}

// 常驻与按需条目共享新增表单。编辑已保存的条目只改原记录，保持其来源和历史。
class _WorldEntryEditor extends StatefulWidget {
  const _WorldEntryEditor({required this.characterId, this.item});

  final int characterId;
  final Map<String, dynamic>? item;

  @override
  State<_WorldEntryEditor> createState() => _WorldEntryEditorState();
}

class _WorldEntryEditorState extends State<_WorldEntryEditor> {
  late final TextEditingController _title;
  late final TextEditingController _content;
  late final TextEditingController _keywords;
  late final TextEditingController _exclude;
  late final TextEditingController _group;
  late final TextEditingController _sticky;
  late final TextEditingController _coolDown;
  late bool _trigger;
  late bool _active;
  late bool _isRegex;
  late int _probability;
  bool _saving = false;
  bool _replaceUnknown = false;
  late final bool _missingConditions;

  bool get _needsReview => _missingConditions && !_replaceUnknown;
  String? _error;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _trigger = item != null;
    // Some 4.0 servers accept every field on PUT but omit these conditions on GET.
    _missingConditions = item != null && const [
      'is_regex', 'probability', 'inclusion_group', 'sticky_rounds', 'cooldown_rounds',
    ].any((key) => item[key] == null);
    _title = TextEditingController(text: item?['title'] as String?);
    _content = TextEditingController(text: item?['content'] as String?);
    _keywords = TextEditingController(text: _words(item?['keywords']).join(', '));
    _exclude = TextEditingController(text: _words(item?['exclude_keywords']).join(', '));
    _active = item?['active'] != false;
    _isRegex = item?['is_regex'] == true;
    _probability = (item?['probability'] as num?)?.toInt() ?? 100;
    _group = TextEditingController(text: item?['inclusion_group'] as String?);
    _sticky = TextEditingController(text: item?['sticky_rounds']?.toString() ?? "0");
    _coolDown = TextEditingController(text: item?['cooldown_rounds']?.toString() ?? "0");
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    _keywords.dispose();
    _exclude.dispose();
    _group.dispose();
    _sticky.dispose();
    _coolDown.dispose();
    super.dispose();
  }

  // 原有表达式可能包含逗号。只改正文时，按原顺序原样保留全部触发词。
  List<String> _parse(String raw, String field) {
    final existing = _words(widget.item?[field]);
    if (raw == existing.join(', ')) return existing;
    // 正则中的量词（如 {2,4}）、字符集与转义逗号不应拆分。
    final words = <String>[];
    int start = 0;
    bool escaped = false, inSet = false, inBraces = false;
    for (int i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (_isRegex) {
        if (escaped) {
          escaped = false;
          continue;
        }
        if (ch == '\\') {
          escaped = true;
          continue;
        }
        if (ch == '[') inSet = true;
        if (ch == ']') inSet = false;
        if (!inSet && ch == '{') inBraces = true;
        if (!inSet && ch == '}') inBraces = false;
        if (inBraces || inSet) continue;
      }
      if (ch == ',' || ch == '，' || ch == '\n') {
        words.add(raw.substring(start, i).trim());
        start = i + 1;
      }
    }
    words.add(raw.substring(start).trim());
    return words.where((word) => word.isNotEmpty).toList();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    final text = _content.text.trim();
    final item = widget.item;
    final keys = _parse(_keywords.text, 'keywords');
    final valid = keys.any((s) => _isRegex || s.runes.length >= 2);
    // 老版允许空关键词，不能在编辑时把这类记录强行改成常驻。
    final keptEmpty = item != null && keys.isEmpty && _words(item['keywords']).isEmpty;
    if (_trigger && (_title.text.trim().isEmpty || text.isEmpty || (!valid && !keptEmpty))) {
      setState(() => _error = l10n.worldRequired);
      return;
    }
    if (text.isEmpty || _saving || _needsReview || (!_trigger && text.runes.length > _worldLimit)) return;
    setState(() { _saving = true; _error = null; });
    try {
      final api = ApiClient();
      final sticky = int.tryParse(_sticky.text.trim()) ?? 0;
      final coolDown = int.tryParse(_coolDown.text.trim()) ?? 0;
      final exclude = _parse(_exclude.text, 'exclude_keywords');
      if (!_trigger) {
        await api.createWorldFact(widget.characterId, text);
      } else if (item == null) {
        await api.createLorebook(widget.characterId,
            title: _title.text.trim(), content: text,
            keywords: keys, excludeKeywords: exclude, active: _active,
            isRegex: _isRegex, probability: _probability,
            inclusionGroup: _group.text.trim(),
            stickyRounds: sticky, cooldownRounds: coolDown);
      } else {
        await api.updateLorebook(widget.characterId, item['id'] as int,
            revision: item['revision'] as String?,
            title: _title.text.trim(), content: text,
            keywords: keys, excludeKeywords: exclude, active: _active,
            isRegex: _isRegex, probability: _probability,
            inclusionGroup: _group.text.trim(),
            stickyRounds: sticky, cooldownRounds: coolDown);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      if (widget.item != null && _entryChanged(e)) {
        Navigator.pop(context, false);
        return;
      }
      setState(() {
        _saving = false;
        _error = l10n.saveFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final length = _content.text.trim().runes.length;
    final tooLong = !_trigger && length > _worldLimit;
    return SceneDialog(
      title: Text(widget.item == null ? l10n.worldFactAdd : l10n.lorebookEdit),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _content,
            onChanged: (_) => setState(() {}),
            minLines: 2, maxLines: 5,
            autofocus: widget.item == null,
            decoration: InputDecoration(
              labelText: l10n.lorebookContentField,
              hintText: l10n.worldFactContentHint,
              hintMaxLines: 3,
              helperText: _trigger ? null : l10n.worldAlways,
              counterText: _trigger ? null : '$length / $_worldLimit',
              counterStyle: tooLong ? const TextStyle(color: AppColors.error) : null,
            ),
          ),
          if (widget.item == null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.worldTrigger),
              value: _trigger,
              onChanged: (v) => setState(() { _trigger = v; _error = null; }),
            ),
          if (_trigger) ...[
            TextField(
              controller: _title,
              decoration: InputDecoration(labelText: l10n.lorebookTitleField),
              maxLength: 50,
            ),
            TextField(
              controller: _keywords,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: l10n.lorebookKeywords,
                helperText: l10n.lorebookKeywordsHint,
                helperMaxLines: 4,
              ),
            ),
            if (_missingConditions)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(l10n.worldReplaceUnknown),
                value: _replaceUnknown,
                onChanged: _saving ? null : (v) => setState(() => _replaceUnknown = v == true),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(l10n.worldAdvanced),
              initiallyExpanded: _missingConditions || _isRegex || _probability != 100 || _exclude.text.isNotEmpty ||
                  _group.text.isNotEmpty || _sticky.text != '0' || _coolDown.text != '0',
              children: [
                TextField(
                  controller: _exclude,
                  decoration: InputDecoration(
                    labelText: l10n.lorebookExclude,
                    helperText: l10n.lorebookExcludeHint,
                    helperMaxLines: 4,
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.lorebookRegex),
                  subtitle: Text(l10n.lorebookRegexHint),
                  value: _isRegex,
                  onChanged: (v) => setState(() => _isRegex = v),
                ),
                Row(children: [
                  Expanded(child: Text(l10n.lorebookProbability)),
                  Text('$_probability%'),
                ]),
                Slider(
                  value: _probability.toDouble(),
                  min: 0, max: 100, divisions: 100,
                  label: '$_probability%',
                  onChanged: (v) => setState(() => _probability = v.round()),
                ),
                Text(l10n.lorebookProbabilityHint),
                TextField(
                  controller: _group,
                  decoration: InputDecoration(
                    labelText: l10n.lorebookGroup,
                    helperText: l10n.lorebookGroupHint,
                    helperMaxLines: 4,
                  ),
                ),
                TextField(
                  controller: _sticky,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: l10n.lorebookSticky,
                    helperText: l10n.lorebookStickyHint,
                    helperMaxLines: 4,
                  ),
                ),
                TextField(
                  controller: _coolDown,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: l10n.lorebookCooldown,
                    helperText: l10n.lorebookCooldownHint,
                    helperMaxLines: 4,
                  ),
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.lorebookActive),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
            ),
          ],
          if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.error)),
        ],
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(l10n.cancel)),
        TextButton(onPressed: _saving || _needsReview || tooLong || length == 0 ? null : _save, child: Text(l10n.save)),
      ],
    );
  }
}
