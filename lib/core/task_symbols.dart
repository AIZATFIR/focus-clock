import 'package:flutter/material.dart';

class TaskSymbol {
  const TaskSymbol(this.key, this.icon, this.label, {this.glyph});

  final String key;
  final IconData icon;
  final String label;
  final String? glyph;
}

abstract final class TaskSymbols {
  static const all = <TaskSymbol>[
    TaskSymbol('book', Icons.menu_book_outlined, 'Buku'),
    TaskSymbol('code', Icons.code_rounded, 'Kode'),
    TaskSymbol('computer', Icons.computer_outlined, 'Komputer'),
    TaskSymbol('work', Icons.work_outline_rounded, 'Kerja'),
    TaskSymbol('call', Icons.call_outlined, 'Telepon'),
    TaskSymbol('write', Icons.edit_note_rounded, 'Tulis'),
    TaskSymbol('learn', Icons.school_outlined, 'Belajar'),
    TaskSymbol('build', Icons.build_outlined, 'Buat'),
    TaskSymbol('meet', Icons.groups_outlined, 'Temu'),
    TaskSymbol('exercise', Icons.fitness_center_rounded, 'Latihan'),
    TaskSymbol('rest', Icons.bedtime_outlined, 'Istirahat'),
    TaskSymbol('family', Icons.favorite_border_rounded, 'Keluarga'),
    TaskSymbol('prayer', Icons.self_improvement_rounded, 'Ibadah'),
    TaskSymbol('money', Icons.account_balance_wallet_outlined, 'Keuangan'),
    TaskSymbol('home', Icons.home_outlined, 'Rumah'),
    TaskSymbol('travel', Icons.directions_walk_rounded, 'Pergi'),
    TaskSymbol('idea', Icons.lightbulb_outline_rounded, 'Ide'),
    TaskSymbol('email', Icons.mail_outline_rounded, 'Pesan'),
    TaskSymbol('shop', Icons.shopping_bag_outlined, 'Belanja'),
    TaskSymbol('health', Icons.health_and_safety_outlined, 'Kesehatan'),
    TaskSymbol('food', Icons.restaurant_outlined, 'Makan'),
    TaskSymbol('design', Icons.draw_outlined, 'Desain'),
    TaskSymbol('target', Icons.track_changes_rounded, 'Target'),
    TaskSymbol('task', Icons.check_circle_outline_rounded, 'Tindakan'),
  ];

  static TaskSymbol? fromKey(String? key) {
    if (key != null && key.startsWith('custom:')) {
      final glyph = key.substring('custom:'.length).trim();
      if (glyph.isNotEmpty) {
        return TaskSymbol(key, Icons.circle_outlined, glyph, glyph: glyph);
      }
    }
    for (final symbol in all) {
      if (symbol.key == key) return symbol;
    }
    return null;
  }

  static Widget display(String? key, {double size = 20, Color? color}) {
    final symbol = fromKey(key);
    if (symbol?.glyph case final glyph?) {
      return Text(
        glyph,
        style: TextStyle(fontSize: size, color: color),
      );
    }
    return Icon(
      symbol?.icon ?? Icons.add_circle_outline_rounded,
      size: size,
      color: color,
    );
  }
}

Future<String?> showTaskSymbolPicker(
  BuildContext context, {
  String? currentKey,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Theme.of(context).colorScheme.surface,
  showDragHandle: true,
  builder: (context) => _TaskSymbolPicker(currentKey: currentKey),
);

class _TaskSymbolPicker extends StatefulWidget {
  const _TaskSymbolPicker({required this.currentKey});

  final String? currentKey;

  @override
  State<_TaskSymbolPicker> createState() => _TaskSymbolPickerState();
}

class _TaskSymbolPickerState extends State<_TaskSymbolPicker> {
  late final TextEditingController _customSymbolController;

  @override
  void initState() {
    super.initState();
    final current = widget.currentKey;
    _customSymbolController = TextEditingController(
      text: current?.startsWith('custom:') == true
          ? current!.substring('custom:'.length)
          : '',
    );
  }

  @override
  void dispose() {
    _customSymbolController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.35;
    final columns = largeText
        ? 3
        : MediaQuery.sizeOf(context).width >= 700
        ? 6
        : 4;
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Simbol', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _customSymbolController,
                    maxLength: 100,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(
                      hintText: 'Emoji atau simbol bebas',
                      isDense: true,
                    ),
                    onSubmitted: _useCustomSymbol,
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Pakai simbol',
                  onPressed: () =>
                      _useCustomSymbol(_customSymbolController.text),
                  icon: const Icon(Icons.check_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: GridView.builder(
                shrinkWrap: true,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: columns >= 6 ? 1.15 : 0.95,
                ),
                itemCount: TaskSymbols.all.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    final selected = widget.currentKey == null;
                    return _SymbolChoice(
                      icon: Icons.remove_rounded,
                      label: 'Kosong',
                      selected: selected,
                      onTap: () => Navigator.pop(context, ''),
                    );
                  }
                  final symbol = TaskSymbols.all[index - 1];
                  return _SymbolChoice(
                    icon: symbol.icon,
                    label: symbol.label,
                    selected: widget.currentKey == symbol.key,
                    onTap: () => Navigator.pop(context, symbol.key),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Pilih ikon yang langsung mengingatkanmu pada tindakan.',
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  void _useCustomSymbol(String value) {
    final glyph = value.trim();
    if (glyph.isEmpty) return;
    Navigator.pop(context, 'custom:$glyph');
  }
}

class _SymbolChoice extends StatelessWidget {
  const _SymbolChoice({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected ? colors.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 24, color: selected ? colors.primary : null),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
