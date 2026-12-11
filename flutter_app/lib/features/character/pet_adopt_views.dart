// F7-c-1（2026-08-31）自 features/character/pet_screen.dart 拆分迁入；逻辑逐字节保持。
// 2026-12-09：领养页改成契约纸——领养前只看照片，点照片换到顶上查看，盖火漆印才落位进窝。
import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import '../../theme/tokens.dart';
import '../../providers/pets_provider.dart';
import '../../widgets/message_bubble.dart';
import '../../widgets/photo_stack.dart';

List<(String, String)> adoptableSpecies(AppLocalizations l10n) => [
  ("cat", l10n.speciesCat),
  ("dog", l10n.speciesDog),
  ("parrot", l10n.speciesParrot),
  ("rabbit", l10n.speciesRabbit),
  ("hamster", l10n.speciesHamster),
  ("snake", l10n.speciesSnake),
  ("gecko", l10n.speciesGecko),
  ("chinchilla", l10n.speciesChinchilla),
  ("turtle", l10n.speciesTurtle),
  ("hedgehog", l10n.speciesHedgehog),
];

String _petPhoto(String species) => "assets/pets/$species.webp";

class AdoptView extends StatefulWidget {
  final PetsProvider p;
  final Future<void> Function(PetsProvider p, String species, String name) onAdopt;
  final VoidCallback? onVisit;
  const AdoptView({super.key, required this.p, required this.onAdopt, this.onVisit});

  @override
  State<AdoptView> createState() => _AdoptViewState();
}

class _AdoptViewState extends State<AdoptView> {
  final _nameCtrl = TextEditingController();
  final _nameReady = ValueNotifier<bool>(false);
  String? _species;
  bool _busy = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _nameReady.dispose();
    super.dispose();
  }

  void _onNameChanged(String _) => _nameReady.value = _nameCtrl.text.trim().isNotEmpty;

  Future<void> _stamp() async {
    final l10n = AppLocalizations.of(context)!;
    final species = _species;
    if (species == null || _busy) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.nameRequired)));
      return;
    }
    if (name.characters.length > 5) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.nameTooLong)));
      return;
    }
    setState(() => _busy = true);
    await widget.onAdopt(widget.p, species, name);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final picked = _species;
    return Material(
      type: MaterialType.transparency,
      child: Transform.rotate(
        angle: -0.012,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const Positioned.fill(
            child: CustomPaint(painter: TornPaperPainter(seed: 31, tint: PhotoBox.photoBack)),
          ),
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 22, 14, 12),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  Text(l10n.adoptHeading,
                      style: const TextStyle(
                        fontSize: AppTypography.titleSize,
                        fontWeight: AppTypography.titleWeight,
                        color: PhotoBox.ink,
                      )),
                  const SizedBox(height: 4),
                  Text(l10n.adoptSubtitle,
                      style: const TextStyle(fontSize: 13, color: PhotoBox.pencil)),
                  if (widget.onVisit != null)
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(onPressed: widget.onVisit, child: Text(l10n.visit)),
                    ),
                  const SizedBox(height: 16),
                  Center(child: _topPhoto(l10n, picked)),
                  const SizedBox(height: 18),
                  TextField(
                    controller: _nameCtrl,
                    maxLength: 5,
                    onChanged: _onNameChanged,
                    style: const TextStyle(fontSize: 15, color: PhotoBox.ink),
                    decoration: InputDecoration(
                      hintText: l10n.petNameHint,
                      counterText: "",
                      filled: true,
                      fillColor: PhotoBox.photo,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      enabledBorder: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(2)),
                        borderSide: BorderSide(color: PhotoBox.ruling),
                      ),
                      focusedBorder: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(2)),
                        borderSide: BorderSide(color: PhotoBox.pencil, width: 1.2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    runSpacing: 16,
                    children: [
                      for (var i = 0; i < adoptableSpecies(l10n).length; i++)
                        _smallPhoto(i, adoptableSpecies(l10n)[i], picked),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Center(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _nameReady,
                      builder: (context, named, _) {
                        final ready = named && picked != null;
                        return Opacity(
                          opacity: ready ? 1 : 0.4,
                          child: WaxSealButton(
                            label: l10n.adopt,
                            busy: _busy,
                            size: 64,
                            onStamped: ready ? _stamp : null,
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  /// 顶上的大相纸：点了下面哪张，这里就换成哪张。
  Widget _topPhoto(AppLocalizations l10n, String? species) {
    if (species == null) {
      return Polaroid(name: l10n.chooseSpecies, blank: true, taped: false, width: 176);
    }
    final label = adoptableSpecies(l10n).firstWhere((e) => e.$1 == species).$2;
    return Polaroid(name: label, assetPath: _petPhoto(species), taped: true, width: 176);
  }

  Widget _smallPhoto(int index, (String, String) entry, String? picked) {
    final (species, label) = entry;
    final chosen = species == picked;
    return Polaroid(
      name: label,
      assetPath: _petPhoto(species),
      taped: !chosen,
      angle: chosen ? 0 : (index % 3 - 1) * 0.045,
      width: 92,
      onTap: () => setState(() => _species = species),
    );
  }
}
