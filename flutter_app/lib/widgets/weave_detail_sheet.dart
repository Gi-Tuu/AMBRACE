import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';

import '../models/memory.dart';
import '../models/weave_card.dart';
import '../features/memory/memory_detail_screen.dart';
import '../utils/beijing_time.dart';
import "package:ai_companion/theme/tokens.dart";

/// 织库卡片详情小窗（列表页与画布页共用）
class WeaveDetailSheet extends StatelessWidget {
  final WeaveCard card;
  final Future<void> Function() onDelete;

  const WeaveDetailSheet(
      {super.key, required this.card, required this.onDelete});

  Widget _kv(IconData icon, String label, String value, AppLocalizations l10n) {
    final empty = value == '不详';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: AppColors.accent),
        const SizedBox(width: 6),
        Text(
          '$label${l10n.sepColon}',
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: AppColors.textPrimary,
          ),
        ),
        Expanded(
          child: Text(
            empty ? l10n.unknownDetail : value,
            style: TextStyle(
              fontSize: 12.5,
              color: empty ? AppColors.textTertiary : const Color(0xFF555555),
            ),
          ),
        ),
      ],
    );
  }

  Widget _listBlock(String title, List<String> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          for (final it in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '· ',
                    style: TextStyle(fontSize: 12.5, color: AppColors.accent),
                  ),
                  Expanded(
                    child: Text(
                      it,
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: Color(0xFF555555),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final d = card.detail;
    return Container(
      height: MediaQuery.of(context).size.height * 0.74,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 8),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    card.title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                if (card.characterName.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.bgLight,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      card.characterName,
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.textSecondary),
                    ),
                  ),
                IconButton(
                  icon: const Icon(Icons.close,
                      size: 20, color: AppColors.textSecondary),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
              children: [
                Text(
                  card.summary,
                  style: const TextStyle(
                      fontSize: 13, height: 1.5, color: AppColors.textGray),
                ),
                const SizedBox(height: 12),
                if (d != null) ...[
                  _kv(Icons.schedule, l10n.sheetTime, d.time, l10n),
                  const SizedBox(height: 7),
                  _kv(Icons.wb_sunny_outlined, l10n.sheetWeather, d.weather, l10n),
                  const SizedBox(height: 7),
                  _kv(Icons.place_outlined, l10n.sheetLocation, d.location, l10n),
                  const SizedBox(height: 7),
                  _kv(Icons.sentiment_satisfied_outlined, l10n.mood, d.mood, l10n),
                  _listBlock(l10n.memoryEvent, d.events),
                  _listBlock(l10n.sheetDetails, d.details),
                ],
                const SizedBox(height: 6),
                if (card.memories != null && card.memories!.isNotEmpty) ...[
                  Text(
                    l10n.sheetParticipatingMemories,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final m in card.memories!) _memoryTile(context, m),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 14),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.error,
                  side: const BorderSide(color: AppColors.error),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: () async {
                  Navigator.pop(context);
                  await onDelete();
                },
                child: Text(l10n.weaveDeleteCard),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Memory _toMemory(WeaveMemoryRef m) => Memory(
        id: m.id,
        memoryType: m.memoryType,
        subType: m.subType,
        sourceLabel: m.sourceLabel,
        sourceIcon: m.sourceIcon,
        content: m.content,
        importance: m.importancePct.round(),
        importancePct: m.importancePct,
        createdAt: m.createdAt,
      );

  void _openMemory(BuildContext ctx, WeaveMemoryRef m) {
    Navigator.push(
      ctx,
      MaterialPageRoute<void>(
        builder: (_) => MemoryDetailScreen(memory: _toMemory(m), inHandset: true),
      ),
    );
  }

  Widget _memoryTile(BuildContext ctx, WeaveMemoryRef m) {
    return GestureDetector(
      onTap: () => _openMemory(ctx, m),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.bgLight,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              m.sourceIcon ?? '📌',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (m.sourceLabel != null && m.sourceLabel!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(
                        m.sourceLabel!,
                        style: const TextStyle(
                            fontSize: 10.5, color: AppColors.accent),
                      ),
                    ),
                  Text(
                    m.content,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, height: 1.4, color: Color(0xFF444444)),
                  ),
                  if (m.createdAt.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        formatInTz(m.createdAt),
                        style: const TextStyle(
                            fontSize: 10.5, color: AppColors.textTertiary),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
