import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../core/task_symbols.dart';
import '../../models/task.dart';
import '../../providers/providers.dart';
import '../shell/task_color_picker.dart';
import '../shell/task_detail_sheet.dart';

class TaskAuditSheet extends ConsumerStatefulWidget {
  const TaskAuditSheet({super.key});

  @override
  ConsumerState<TaskAuditSheet> createState() => _TaskAuditSheetState();
}

class _TaskAuditSheetState extends ConsumerState<TaskAuditSheet> {
  final _titleController = TextEditingController();
  final _projectController = TextEditingController();
  int? _newColor;
  String? _newSymbolKey;
  bool _newTaskIsMain = false;
  bool _mainOnly = false;
  String? _projectFilter;
  int? _colorFilter;
  bool _saving = false;
  late DateTime _targetDate;

  @override
  void initState() {
    super.initState();
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    _targetDate = DateTime(tomorrow.year, tomorrow.month, tomorrow.day);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _projectController.dispose();
    super.dispose();
  }

  Future<void> _addTask() async {
    final title = _titleController.text.trim();
    if (title.isEmpty || _saving) return;
    setState(() => _saving = true);
    final task = Task()
      ..title = title
      ..category = _projectController.text.trim().isEmpty
          ? null
          : _projectController.text.trim()
      ..colorValue = _newColor
      ..symbolKey = _newSymbolKey
      ..importance = _newTaskIsMain ? 1 : 0
      ..date = DateTime(_targetDate.year, _targetDate.month, _targetDate.day)
      ..createdAt = DateTime.now();
    try {
      await ref.read(taskRepoProvider).add(task);
      _titleController.clear();
      _projectController.clear();
      setState(() {
        _newTaskIsMain = false;
        _newColor = null;
        _newSymbolKey = null;
      });
      HapticFeedback.lightImpact();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Task belum tersimpan. Coba lagi.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _schedule(Task task) async {
    try {
      task.date = _targetDate;
      task.updatedAt = DateTime.now();
      await ref.read(taskRepoProvider).update(task);
      if (!mounted) return;
      ref.read(currentDateProvider.notifier).state = _targetDate;
      ref.read(schedulingTaskProvider.notifier).state = task;
      HapticFeedback.selectionClick();
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Belum bisa dijadwalkan. Coba lagi.')),
        );
      }
    }
  }

  Future<void> _chooseDate() async {
    final today = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _targetDate,
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: DateTime(today.year + 3),
      helpText: 'Pilih hari rencana',
    );
    if (picked == null || !mounted) return;
    setState(
      () => _targetDate = DateTime(picked.year, picked.month, picked.day),
    );
  }

  Future<void> _edit(Task task) async {
    await showTaskDetailSheet(context, task);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final allTasks = ref.watch(eisenhowerTasksProvider).valueOrNull ?? const [];
    final tasks = allTasks.where((task) => !task.isCompleted).toList()
      ..sort((a, b) {
        final mainFirst = b.importance.compareTo(a.importance);
        return mainFirst != 0 ? mainFirst : a.createdAt.compareTo(b.createdAt);
      });
    final projects =
        tasks
            .map((task) => task.category?.trim())
            .whereType<String>()
            .where((project) => project.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final colors =
        tasks.map((task) => task.colorValue).whereType<int>().toSet().toList()
          ..sort();
    final visible = tasks.where((task) {
      return (!_mainOnly || task.importance == 1) &&
          (_projectFilter == null || task.category?.trim() == _projectFilter) &&
          (_colorFilter == null || task.colorValue == _colorFilter);
    }).toList();
    final bottom = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 18, 20, 16 + bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .82,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Audit tugas',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            color: AppPalette.text,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Tutup',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const Text(
                'Rencanakan malam atau pagi: fokus → proyek → tindakan → jam. Besok, langsung mulai dari Deep Work.',
                style: TextStyle(color: AppPalette.textDim, fontSize: 15),
              ),
              const SizedBox(height: 18),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _AuditFilterChip(
                    label: 'Hari ini',
                    selected: _isToday(_targetDate),
                    onTap: () => setState(() {
                      final now = DateTime.now();
                      _targetDate = DateTime(now.year, now.month, now.day);
                    }),
                  ),
                  _AuditFilterChip(
                    label: 'Besok',
                    selected: _isTomorrow(_targetDate),
                    onTap: () {
                      final tomorrow = DateTime.now().add(
                        const Duration(days: 1),
                      );
                      setState(
                        () => _targetDate = DateTime(
                          tomorrow.year,
                          tomorrow.month,
                          tomorrow.day,
                        ),
                      );
                    },
                  ),
                  TextButton.icon(
                    onPressed: _chooseDate,
                    icon: const Icon(Icons.calendar_today_rounded, size: 17),
                    label: Text(
                      _isToday(_targetDate) || _isTomorrow(_targetDate)
                          ? 'Tanggal'
                          : '${_targetDate.day}/${_targetDate.month}/${_targetDate.year}',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _titleController,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.next,
                onSubmitted: (_) => FocusScope.of(context).nextFocus(),
                style: const TextStyle(fontSize: 19, color: AppPalette.text),
                decoration: const InputDecoration(
                  hintText: 'Tindakan',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: EdgeInsets.symmetric(vertical: 8),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _projectController,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _addTask(),
                      style: const TextStyle(
                        fontSize: 16,
                        color: AppPalette.text,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Kategori · opsional',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: _newTaskIsMain
                        ? 'Hapus dari utama'
                        : 'Tandai utama',
                    onPressed: () =>
                        setState(() => _newTaskIsMain = !_newTaskIsMain),
                    icon: Icon(
                      _newTaskIsMain
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      color: _newTaskIsMain
                          ? AppPalette.accent
                          : AppPalette.textDim,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Simbol task',
                    onPressed: () async {
                      final picked = await showTaskSymbolPicker(
                        context,
                        currentKey: _newSymbolKey,
                      );
                      if (picked != null && mounted) {
                        setState(
                          () => _newSymbolKey = picked.isEmpty ? null : picked,
                        );
                      }
                    },
                    icon: TaskSymbols.display(
                      _newSymbolKey,
                      color: _newSymbolKey == null
                          ? AppPalette.textDim
                          : AppPalette.accent,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Warna task',
                    onPressed: () async {
                      final picked = await showTaskColorPicker(
                        context,
                        currentColor: _newColor,
                      );
                      if (picked != null && mounted) {
                        setState(() => _newColor = picked);
                      }
                    },
                    icon: Icon(
                      Icons.circle,
                      color: _newColor == null
                          ? AppPalette.textDim
                          : Color(_newColor!),
                    ),
                  ),
                  if (_newColor != null)
                    IconButton(
                      tooltip: 'Hapus warna',
                      onPressed: () => setState(() => _newColor = null),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  IconButton.filledTonal(
                    tooltip: 'Tambah task',
                    onPressed: _saving ? null : _addTask,
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (tasks.isNotEmpty)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _AuditFilterChip(
                        label: 'Utama',
                        selected: _mainOnly,
                        onTap: () => setState(() => _mainOnly = !_mainOnly),
                      ),
                      if (projects.isNotEmpty) ...[
                        _AuditFilterChip(
                          label: 'Semua kategori',
                          selected: _projectFilter == null,
                          onTap: () => setState(() => _projectFilter = null),
                        ),
                        for (final project in projects)
                          _AuditFilterChip(
                            label: project,
                            selected: _projectFilter == project,
                            onTap: () =>
                                setState(() => _projectFilter = project),
                          ),
                      ],
                      for (final color in colors)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Semantics(
                            button: true,
                            label: 'Filter warna task',
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () => setState(() {
                                _colorFilter = _colorFilter == color
                                    ? null
                                    : color;
                              }),
                              child: Container(
                                width: 44,
                                height: 44,
                                alignment: Alignment.center,
                                child: Container(
                                  width: 23,
                                  height: 23,
                                  decoration: BoxDecoration(
                                    color: Color(color),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: _colorFilter == color
                                          ? AppPalette.text
                                          : AppPalette.stroke,
                                      width: _colorFilter == color ? 3 : 1,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Expanded(
                child: visible.isEmpty
                    ? Center(
                        child: Text(
                          tasks.isEmpty
                              ? 'Belum ada tindakan'
                              : 'Tidak ada hasil',
                          style: const TextStyle(
                            color: AppPalette.textDim,
                            fontSize: 18,
                          ),
                        ),
                      )
                    : ListView.separated(
                        itemCount: visible.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 4),
                        itemBuilder: (context, index) {
                          final task = visible[index];
                          final symbol = TaskSymbols.fromKey(task.symbolKey);
                          final unscheduled =
                              task.startMinute == null ||
                              task.endMinute == null;
                          return Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _edit(task),
                              onLongPress: () => _edit(task),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 5,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: task.colorValue == null
                                            ? AppPalette.stroke
                                            : Color(task.colorValue!),
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                    ),
                                    if (symbol != null) ...[
                                      const SizedBox(width: 8),
                                      TaskSymbols.display(
                                        task.symbolKey,
                                        color: task.colorValue == null
                                            ? AppPalette.textDim
                                            : Color(task.colorValue!),
                                        size: 20,
                                      ),
                                    ],
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            task.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: AppPalette.text,
                                              fontSize: 18,
                                            ),
                                          ),
                                          if (unscheduled)
                                            const Text(
                                              'Belum dijadwalkan',
                                              style: TextStyle(
                                                color: AppPalette.textDim,
                                                fontSize: 13,
                                              ),
                                            ),
                                          if (task.category?.isNotEmpty == true)
                                            Text(
                                              task.category!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: AppPalette.textDim,
                                                fontSize: 14,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: task.importance == 1
                                          ? 'Hapus dari utama'
                                          : 'Tandai utama',
                                      onPressed: () async {
                                        task.importance = task.importance == 1
                                            ? 0
                                            : 1;
                                        await ref
                                            .read(taskRepoProvider)
                                            .update(task);
                                        if (mounted) setState(() {});
                                      },
                                      icon: Icon(
                                        task.importance == 1
                                            ? Icons.star_rounded
                                            : Icons.star_outline_rounded,
                                        color: task.importance == 1
                                            ? AppPalette.accent
                                            : AppPalette.textDim,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Opsi task',
                                      onPressed: () => _edit(task),
                                      icon: const Icon(
                                        Icons.more_horiz_rounded,
                                      ),
                                    ),
                                    if (unscheduled)
                                      IconButton.filledTonal(
                                        tooltip: 'Jadwalkan',
                                        onPressed: () => _schedule(task),
                                        icon: const Icon(
                                          Icons.schedule_rounded,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _isToday(DateTime date) {
    final now = DateTime.now();
    return date.year == now.year &&
        date.month == now.month &&
        date.day == now.day;
  }

  bool _isTomorrow(DateTime date) {
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    return date.year == tomorrow.year &&
        date.month == tomorrow.month &&
        date.day == tomorrow.day;
  }
}

class _AuditFilterChip extends StatelessWidget {
  const _AuditFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
    ),
  );
}
