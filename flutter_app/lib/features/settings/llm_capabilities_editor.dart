import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';

class LlmCapabilitiesEditor extends StatelessWidget {
  const LlmCapabilitiesEditor(
      {super.key, required this.value, required this.onChanged});

  final Map<String, dynamic> value;
  final ValueChanged<Map<String, dynamic>> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    Widget choice(String field, String label, Map<String, String> options) {
      final selected = value[field]?.toString() ?? '';
      final entries = <String, String>{'': l10n.llmAuto, ...options};
      if (!entries.containsKey(selected)) entries[selected] = selected;
      return DropdownButtonFormField<String>(
        key: ValueKey('$field-$selected'),
        initialValue: selected,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: entries.entries
            .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
            .toList(),
        onChanged: (selection) {
          if (selection == null) return;
          final updated = Map<String, dynamic>.from(value);
          if (selection.isEmpty) {
            updated.remove(field);
          } else if (field == 'temperature') {
            updated[field] = selection == 'true';
          } else if (field == 'reasoning_budget' ||
              field == 'max_output_tokens') {
            updated[field] = int.parse(selection);
          } else {
            updated[field] = selection;
          }
          onChanged(updated);
        },
      );
    }

    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(l10n.llmCompatibility),
      children: [
        Text(l10n.llmCompatibilityHint),
        choice('thinking_format', l10n.llmThinkingFormat, {
          'none': l10n.off,
          'thinking': 'thinking',
          'enable_thinking': 'enable_thinking',
          'reasoning_effort': 'reasoning_effort',
          'chat_template_kwargs': 'chat_template_kwargs',
        }),
        choice('thinking_mode', l10n.llmThinkingMode, {
          'toggle': l10n.llmThinkingToggle,
          'always': l10n.llmThinkingAlways,
          'never': l10n.llmThinkingNever,
        }),
        choice('temperature', l10n.llmTemperature,
            {'true': l10n.enable, 'false': l10n.off}),
        choice('output_token_field', l10n.llmOutputField, {
          'max_tokens': 'max_tokens',
          'max_completion_tokens': 'max_completion_tokens',
        }),
        choice('reasoning_budget', l10n.llmReasoningBudget, {
          for (final n in [0, 2048, 4096, 8192]) '$n': '$n',
        }),
        choice('max_output_tokens', l10n.llmOutputLimit, {
          for (final n in [2048, 4096, 8192, 16384, 32768, 65536, 131072])
            '$n': '$n',
        }),
      ],
    );
  }
}
