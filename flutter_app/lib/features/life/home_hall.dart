import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'home_visual_models.dart';

class HomeHall extends StatelessWidget {
  const HomeHall({super.key, required this.rooms, required this.onEnter});

  final List<Room> rooms;
  final ValueChanged<String> onEnter;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (rooms.isEmpty) {
      return Center(child: Text(l10n.homeRoomsEmpty));
    }

    return ColoredBox(
      color: const Color(0xff2c251e),
      child: LayoutBuilder(builder: (context, bounds) {
        final width = bounds.maxWidth.clamp(0.0, 700.0);
        final columns = width >= 590
            ? 4
            : width >= 260
                ? 2
                : 1;
        const gap = 12.0;
        final doorWidth = (width - 32 - (columns - 1) * gap) / columns;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 30),
          child: Center(
            child: Wrap(
              spacing: gap,
              runSpacing: 18,
              children: [
                for (final room in rooms)
                  SizedBox(
                    width: doorWidth,
                    child: _RoomDoor(
                      key: ValueKey('home-door-${room.id}'),
                      room: room,
                      onEnter: () => onEnter(room.id),
                    ),
                  ),
              ],
            ),
          ),
        );
      }),
    );
  }
}

class _RoomDoor extends StatelessWidget {
  const _RoomDoor({super.key, required this.room, required this.onEnter});

  final Room room;
  final VoidCallback onEnter;

  @override
  Widget build(BuildContext context) {
    final (color, icon) = switch (room.id) {
      'living' => (const Color(0xff705240), Icons.weekend_outlined),
      'bedroom' => (const Color(0xff574838), Icons.bed_outlined),
      'kitchen' => (const Color(0xff53543d), Icons.soup_kitchen_outlined),
      'bathroom' => (const Color(0xff45534d), Icons.bathtub_outlined),
      _ => (const Color(0xff745743), Icons.meeting_room_outlined),
    };
    const brass = Color(0xffc5a775);

    return Semantics(
      button: true,
      child: Material(
        color: color,
        shape: const RoundedRectangleBorder(
          side: BorderSide(color: Color(0xff9d7f5a), width: 3),
          borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            image: const DecorationImage(
              image: AssetImage('assets/window_home/walnut-color.webp'),
              fit: BoxFit.cover,
              opacity: .23,
            ),
            border: Border.all(color: const Color(0xff281e16), width: 8),
          ),
          child: InkWell(
            onTap: onEnter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 166),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 12, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 27, color: brass),
                    const SizedBox(height: 12),
                    Text(
                      room.name,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xfff9ebd3),
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Align(
                      alignment: Alignment.centerRight,
                      child: Icon(Icons.horizontal_rule_rounded,
                          size: 27, color: brass),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
