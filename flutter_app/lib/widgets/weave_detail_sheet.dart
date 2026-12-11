import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';

import '../models/memory.dart';
import '../models/weave_card.dart';
import '../features/home/room_object_route.dart';
import '../features/home/shelf_workbook.dart';
import '../features/memory/memory_detail_screen.dart';
import 'book_paper.dart';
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
    return ShelfWorkbook(
      title: card.title,
      showBack: false,
      actions: [
        IconButton(
          tooltip: l10n.weaveDeleteCard,
          icon: const Icon(Icons.delete_outline),
          onPressed: () async {
            Navigator.of(context).pop();
            await onDelete();
          },
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 20),
        children: [
          if (card.characterName.isNotEmpty)
            Text(card.characterName,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          BookPaperSection(child: Text(card.summary)),
          if (d != null)
            BookPaperSection(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _kv(Icons.schedule, l10n.sheetTime, d.time, l10n),
                  const SizedBox(height: 7),
                  _kv(Icons.wb_sunny_outlined, l10n.sheetWeather, d.weather,
                      l10n),
                  const SizedBox(height: 7),
                  _kv(Icons.place_outlined, l10n.sheetLocation, d.location,
                      l10n),
                  const SizedBox(height: 7),
                  _kv(Icons.sentiment_satisfied_outlined, l10n.mood, d.mood,
                      l10n),
                  _listBlock(l10n.memoryEvent, d.events),
                  _listBlock(l10n.sheetDetails, d.details),
                ],
              ),
            ),
          if (card.memories case final memories? when memories.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(l10n.sheetParticipatingMemories,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            for (final memory in memories) _memoryTile(context, memory),
          ],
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
    showRoomObject(ctx,
        paper: true,
        handset: true,
        builder: (_) =>
            MemoryDetailScreen(memory: _toMemory(m), inHandset: true));
  }

  Widget _memoryTile(BuildContext ctx, WeaveMemoryRef m) {
    return BookPaperSection(
      onTap: () => _openMemory(ctx, m),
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
    );
  }
}
