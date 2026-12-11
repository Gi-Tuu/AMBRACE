import '../home/shelf_workbook.dart';
import 'dart:async';
import "package:flutter/material.dart";
import "package:ai_companion/l10n/app_localizations.dart";
import "package:provider/provider.dart";
import "../../theme/tokens.dart";
import "../../providers/pets_provider.dart";
import "../../services/api_client.dart";
import "../home/home_screen.dart";
import '../../features/character/pet_adopt_views.dart';
import '../../features/character/pet_home_view.dart';
import '../../features/character/pet_ai_visit.dart';
import '../../widgets/scene_dialog.dart';


class PetScreen extends StatefulWidget {
  const PetScreen({super.key, this.inHandset = false});
  final bool inHandset;

  @override
  State<PetScreen> createState() => _PetScreenState();
}

class _PetScreenState extends State<PetScreen> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) context.read<PetsProvider>().loadPets();
    });
  }

  /// 从契约纸领养：名字已在纸上写好，盖印即执行；成功后收纸，宠物落位进窝
  Future<void> _adopt(PetsProvider p, String species, String name) async {
    final l10n = AppLocalizations.of(context)!;
    final success = await p.adopt(species, name);
    if (!mounted) return;
    if (!success) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(p.error ?? l10n.adoptFailed)));
      return;
    }
    Navigator.of(context).pop();
  }

  /// 已养宠物界面的"领养"入口：弹物种+名字一步对话框（不再 push 新页面，修复叠加）
  Future<void> _showAdoptDialog(PetsProvider p) async {
    final l10n = AppLocalizations.of(context)!;
    if (p.pets.length >= 3) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.petLimit3)));
      }
      return;
    }
    var species = "cat";
    final nameCtrl = TextEditingController();
    final ok = await showSceneDialog<dynamic>(
      context: context,
      builder: (ctx) => SceneDialog(
        title: Text(l10n.adoptNewPet),
        content: StatefulBuilder(
          builder: (ctx2, setDlg) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.chooseSpecies, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final (sp, lb) in adoptableSpecies(l10n))
                    ChoiceChip(
                      label: Text(lb),
                      selected: species == sp,
                      onSelected: (_) => setDlg(() => species = sp),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                autofocus: true,
                maxLength: 5,
                decoration: InputDecoration(hintText: l10n.petNameHint, counterText: ""),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(
            onPressed: () {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(l10n.nameRequired)));
                return;
              }
              if (name.characters.length > 5) {
                ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(l10n.nameTooLong)));
                return;
              }
              Navigator.pop(ctx, name);
            },
            child: Text(l10n.adopt),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    if (ok is String && mounted) {
      final success = await p.adopt(species, ok);
      if (mounted && !success) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(p.error ?? l10n.adoptFailed)));
      }
    }
  }

  /// 通用起名/改名对话框；返回输入文本或 null（取消）
  Future<String?> _promptName(BuildContext context, String title, String hint) async {
    final l10n = AppLocalizations.of(context)!;
    final nameCtrl = TextEditingController();
    final ok = await showSceneDialog<bool>(
      context: context,
      builder: (ctx) => SceneDialog(
        title: Text(title),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          maxLength: 5,
          decoration: InputDecoration(hintText: hint, counterText: ""),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.save)),
        ],
      ),
    );
    if (ok != true) {
      nameCtrl.dispose();
      return null;
    }
    final name = nameCtrl.text.trim();
    nameCtrl.dispose();
    if (name.isEmpty) return null;
    if (name.characters.length > 5) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.nameTooLong)));
      }
      return null;
    }
    return name;
  }

  Future<void> _rename(PetsProvider p) async {
    final l10n = AppLocalizations.of(context)!;
    final pet = p.selectedPet;
    if (pet == null) return;
    final name = await _promptName(context, l10n.rename, l10n.renameHint);
    if (name == null || !mounted) return;
    final success = await p.rename(name);
    if (mounted && !success) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(p.error ?? l10n.renameFailed)));
    }
  }

  /// 拜访：查看角色们的宠物（互动 / 代为领养）
  Future<void> _visit(PetsProvider p) async {
    final l10n = AppLocalizations.of(context)!;
    if (!mounted) return;
    List<Map<String, dynamic>> chars;
    try {
      chars = await ApiClient().getAiPets();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.loadPetFailed)));
      }
      return;
    }
    if (!mounted) return;
    if (chars.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noCharacters)));
      return;
    }
    await showSceneSheet<void>(
      context: context,
      builder: (_) => AiPetPanel(characters: chars, onChanged: () => p.loadPets()),
    );
    if (mounted) p.loadPets();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context)!;
    final p = context.watch<PetsProvider>();
    // 还没宠物：整屏就是那张契约纸本身，不套 AppBar 外壳。
    return ShelfWorkbook(
      title: l10n.tabPets,
      showBack: !widget.inHandset,
      ruledGroups: true,
        leading: IconButton(
          icon: const Icon(Icons.menu),
          onPressed: () => AppDrawerController.toggle(),
          tooltip: l10n.menu,
        ),
      body: p.pets.isEmpty
          ? (p.loading
              ? const Center(child: CircularProgressIndicator())
              : AdoptView(p: p, onAdopt: _adopt, onVisit: () => _visit(p)))
          : RefreshIndicator(
        onRefresh: () => p.loadPets(),
        child: PetHome(p: p, onRename: _rename, onVisit: () => _visit(p), onAdopt: () => _showAdoptDialog(p)),
      ),
    );
  }
}
