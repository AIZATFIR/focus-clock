import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../core/task_symbols.dart';
import '../../core/time_math.dart';
import '../../models/activity.dart';
import '../../models/task.dart';
import '../../providers/providers.dart';
import '../shell/task_detail_sheet.dart';
import '../shell/task_color_picker.dart';
import 'day_plan_range.dart';
import 'energy_category.dart';
import 'task_audit_sheet.dart';
import 'package:uuid/uuid.dart';

class DayPlannerView extends ConsumerStatefulWidget {
  const DayPlannerView({super.key});

  @override
  ConsumerState<DayPlannerView> createState() => _DayPlannerViewState();
}

class _DayPlannerViewState extends ConsumerState<DayPlannerView> {
  final _titleController = TextEditingController();
  final _locationController = TextEditingController();
  final _noteController = TextEditingController();
  final _taskCategoryController = TextEditingController();
  String? _taskCategory;
  int? _taskColor;
  String? _taskSymbolKey;
  EnergyCategory? _category;
  String? _parentGroupId;
  Map<AmPmHalf, int> _parentActivityIds = const {};
  int? _parentStart;
  int? _parentEnd;
  int? _start;
  int? _end;
  double? _dragAnchor;
  int? _lastHapticMinute;
  bool _isDragging = false;
  bool _dragStartedWithRange = false;
  bool _showTaskDetails = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _category = EnergyCategory.fromKey('energy:deep_work');
    final task = ref.read(schedulingTaskProvider);
    if (task != null) {
      _titleController.text = task.title;
      _taskCategory = task.category;
      _taskColor = task.colorValue;
      _taskSymbolKey = task.symbolKey;
    }
  }

  bool get _showRangeControls =>
      _start != null && _end != null && (!_isDragging || _dragStartedWithRange);

  @override
  void dispose() {
    _titleController.dispose();
    _locationController.dispose();
    _noteController.dispose();
    _taskCategoryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<Task?>(schedulingTaskProvider, (previous, task) {
      if (task == null) return;
      setState(() {
        _titleController.text = task.title;
        _taskCategory = task.category;
        _taskColor = task.colorValue;
        _taskSymbolKey = task.symbolKey;
        if (_parentGroupId == null) {
          _category = EnergyCategory.fromKey('energy:deep_work');
        }
      });
    });
    final date = ref.watch(currentDateProvider);
    final schedulingTask = ref.watch(schedulingTaskProvider);
    final activities =
        ref.watch(activitiesByDateProvider).valueOrNull ?? const <Activity>[];
    final tasks =
        ref.watch(eisenhowerTasksProvider).valueOrNull ?? const <Task>[];
    final parentIds = _parentActivityIds.values.toSet();
    final blockTasks =
        tasks.where((task) => parentIds.contains(task.activityId)).toList()
          ..sort((a, b) {
            final aStart = a.startMinute == null
                ? 0
                : toUiMinute(a.startMinute!, a.ampmHalf);
            final bStart = b.startMinute == null
                ? 0
                : toUiMinute(b.startMinute!, b.ampmHalf);
            return aStart.compareTo(bStart);
          });
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final vertical = constraints.maxWidth < 700;
          final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.35;
          final scrollEditing = vertical && largeText && _showRangeControls;
          final shortWideEditor =
              !vertical && constraints.maxHeight < 800 && _showRangeControls;
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: vertical ? 20 : 32,
              vertical: vertical ? 12 : 20,
            ),
            child: _ScrollIfNeeded(
              scroll: keyboardOpen || scrollEditing || shortWideEditor,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _PlannerHeader(
                    date: date,
                    onClose: _close,
                    onShift: (days) => _shiftDay(date, days),
                    onAudit: _openTaskAudit,
                  ),
                  if (schedulingTask != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(
                          Icons.schedule_rounded,
                          color: AppPalette.accent,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            schedulingTask.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppPalette.accent,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Batalkan penjadwalan',
                          onPressed: () {
                            ref.read(schedulingTaskProvider.notifier).state =
                                null;
                            setState(() {
                              _titleController.clear();
                              _taskCategory = null;
                              _taskColor = null;
                              _taskSymbolKey = null;
                            });
                          },
                          icon: const Icon(Icons.close_rounded, size: 20),
                        ),
                      ],
                    ),
                  ],
                  if (activities.isEmpty &&
                      _parentGroupId == null &&
                      _start == null) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'Rencanakan malam atau pagi sebelumnya. Pilih jenis waktu, tentukan jam, lalu isi tindakan.',
                      style: TextStyle(color: AppPalette.textDim, fontSize: 15),
                    ),
                  ],
                  SizedBox(height: vertical ? 16 : 24),
                  if (!keyboardOpen) ...[
                    Text(
                      _parentGroupId == null
                          ? _category?.label ?? 'Jenis kegiatan'
                          : _category?.label ?? 'Rencana',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            fontSize: vertical ? 24 : 30,
                            fontWeight: FontWeight.w600,
                            color: AppPalette.text,
                          ),
                    ),
                    if (_parentGroupId == null) ...[
                      const SizedBox(height: 12),
                      _EnergyChoices(
                        selected: _category,
                        onSelect: (value) {
                          HapticFeedback.selectionClick();
                          setState(() => _category = value);
                        },
                      ),
                    ] else ...[
                      const SizedBox(height: 6),
                      Text(
                        '${_formatMinute(_parentStart ?? 0)}–${_formatMinute(_parentEnd ?? 0)}',
                        style: const TextStyle(
                          color: AppPalette.textDim,
                          fontSize: 18,
                        ),
                      ),
                      if (blockTasks.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _BlockTaskList(tasks: blockTasks),
                      ],
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _startAnotherBlock,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Tambah blok'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            foregroundColor: AppPalette.textDim,
                          ),
                        ),
                      ),
                    ],
                    SizedBox(height: vertical ? 16 : 20),
                    if (vertical && scrollEditing)
                      SizedBox(
                        height: 220,
                        child: _buildRail(
                          activities,
                          tasks: tasks,
                          vertical: true,
                          expandVertical: false,
                        ),
                      )
                    else if (vertical)
                      Expanded(
                        child: _buildRail(
                          activities,
                          tasks: tasks,
                          vertical: true,
                        ),
                      )
                    else
                      _buildRail(activities, tasks: tasks, vertical: false),
                  ] else if (_showRangeControls)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        '${_formatMinute(_start!)}  →  ${_formatMinute(_end!)}',
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              fontSize: 24,
                              fontWeight: FontWeight.w600,
                              color: AppPalette.text,
                            ),
                      ),
                    ),
                  if (_showRangeControls) ...[
                    const SizedBox(height: 12),
                    _RangeEditor(
                      start: _start!,
                      end: _end!,
                      vertical: vertical,
                      onStartChanged: (delta) => _adjustStart(delta),
                      onEndChanged: (delta) => _adjustEnd(delta),
                    ),
                    const SizedBox(height: 4),
                    _DurationChoices(
                      selected: _end! - _start!,
                      maxDuration: _maxDurationFrom(_start!),
                      longBlock: _parentGroupId == null,
                      onSelect: _setDuration,
                    ),
                    const SizedBox(height: 8),
                    if (_parentGroupId != null)
                      TextField(
                        controller: _titleController,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.next,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontSize: 22,
                          color: AppPalette.text,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Tindakan',
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          contentPadding: EdgeInsets.symmetric(vertical: 8),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    if (_parentGroupId != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => setState(
                            () => _showTaskDetails = !_showTaskDetails,
                          ),
                          icon: Icon(
                            _showTaskDetails
                                ? Icons.remove_rounded
                                : Icons.add_rounded,
                            size: 18,
                          ),
                          label: Text(
                            _showTaskDetails ? 'Tutup detail' : 'Detail',
                          ),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            foregroundColor: AppPalette.textDim,
                          ),
                        ),
                      ),
                    if (_parentGroupId != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _chooseTaskCategory,
                          icon: TaskSymbols.fromKey(_taskSymbolKey) == null
                              ? const Icon(Icons.sell_outlined, size: 18)
                              : TaskSymbols.display(
                                  _taskSymbolKey,
                                  size: 18,
                                  color: _taskColor == null
                                      ? AppPalette.textDim
                                      : Color(_taskColor!),
                                ),
                          label: Text(_taskCategory ?? 'Kategori · opsional'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            foregroundColor: _taskCategory == null
                                ? AppPalette.textDim
                                : AppPalette.text,
                          ),
                        ),
                      ),
                    if (_parentGroupId != null && _showTaskDetails) ...[
                      TextField(
                        controller: _locationController,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        style: const TextStyle(
                          fontSize: 17,
                          color: AppPalette.text,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Tempat',
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          contentPadding: EdgeInsets.symmetric(vertical: 8),
                        ),
                      ),
                      TextField(
                        controller: _noteController,
                        textCapitalization: TextCapitalization.sentences,
                        maxLines: 1,
                        style: const TextStyle(
                          fontSize: 17,
                          color: AppPalette.text,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Catatan',
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          contentPadding: EdgeInsets.symmetric(vertical: 8),
                        ),
                      ),
                    ],
                  ] else if (_category != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Ketuk 1 jam · geser rentang',
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: AppPalette.textDim,
                        fontSize: 16,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  if (_showRangeControls)
                    _SaveRow(
                      saving: _saving,
                      canSave:
                          (_parentGroupId == null ||
                              _titleController.text.trim().isNotEmpty) &&
                          !_hasConflict(activities, tasks),
                      conflict: _hasConflict(activities, tasks),
                      onCancel: _clearRange,
                      label: _parentGroupId == null ? 'Buat blok' : 'Tambah',
                      onSave: () => _parentGroupId == null
                          ? _saveBlock(date)
                          : _saveTask(date),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRail(
    List<Activity> activities, {
    required List<Task> tasks,
    required bool vertical,
    bool expandVertical = true,
  }) {
    final ready = _category != null;
    final canSelectExistingBlock = activities.isNotEmpty;
    final conflict = _hasConflict(activities, tasks);
    final startFraction = _start == null ? null : _start! / 1440;
    final endFraction = _end == null ? null : _end! / 1440;
    return LayoutBuilder(
      builder: (context, constraints) {
        final railWidth = vertical
            ? constraints.maxWidth
            : constraints.maxWidth;
        final previewHeight = !_showRangeControls
            ? 0.0
            : (MediaQuery.textScalerOf(context).scale(1) > 1.35 ? 80.0 : 48.0);
        final railHeight = vertical
            ? (constraints.maxHeight - previewHeight).clamp(
                0.0,
                constraints.maxHeight,
              )
            : 152.0;
        return Column(
          mainAxisSize: vertical && expandVertical
              ? MainAxisSize.max
              : MainAxisSize.min,
          children: [
            if (_showRangeControls)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        '${_formatMinute(_start!)}  →  ${_formatMinute(_end!)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              fontSize: 24,
                              fontWeight: FontWeight.w600,
                              color: AppPalette.text,
                            ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '${_end! - _start!} mnt',
                      style: const TextStyle(
                        fontSize: 16,
                        color: AppPalette.textDim,
                      ),
                    ),
                  ],
                ),
              ),
            ExpandedIfVertical(
              vertical: vertical && expandVertical,
              child: SizedBox(
                width: vertical ? railWidth : double.infinity,
                height: railHeight,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanDown: ready
                      ? (details) {
                          final local = vertical
                              ? details.localPosition.dy
                              : details.localPosition.dx;
                          final extent = vertical ? railHeight : railWidth;
                          _dragAnchor = (local / extent).clamp(0.0, 1.0);
                        }
                      : null,
                  onTapUp: ready || canSelectExistingBlock
                      ? (details) {
                          final local = vertical
                              ? details.localPosition.dy
                              : details.localPosition.dx;
                          final extent = vertical ? railHeight : railWidth;
                          final minute = minuteAtPosition(
                            position: local,
                            extent: extent,
                          );
                          Activity? existingBlock;
                          for (final candidate in activities) {
                            final blockStart = toUiMinute(
                              candidate.startMinute,
                              candidate.ampmHalf,
                            );
                            final blockEnd = toUiMinute(
                              candidate.endMinute,
                              candidate.ampmHalf,
                            );
                            if (minute >= blockStart && minute < blockEnd) {
                              existingBlock = candidate;
                              break;
                            }
                          }
                          if (existingBlock != null) {
                            _selectExistingBlock(existingBlock, activities);
                            _dragAnchor = null;
                            HapticFeedback.selectionClick();
                            return;
                          }
                          if (!ready) return;
                          final range = dayPlanRangeFromPositions(
                            first: minute / 1440,
                            second: minute / 1440,
                          );
                          final selectableRange = _constrainToParentSegment(
                            range,
                            minute,
                          );
                          setState(() {
                            _start = selectableRange.start;
                            _end = selectableRange.end;
                          });
                          _dragAnchor = null;
                          HapticFeedback.selectionClick();
                        }
                      : null,
                  onPanStart: ready
                      ? (details) {
                          final local = vertical
                              ? details.localPosition.dy
                              : details.localPosition.dx;
                          final extent = vertical ? railHeight : railWidth;
                          _lastHapticMinute = minuteAtPosition(
                            position: local,
                            extent: extent,
                          );
                          setState(() {
                            _isDragging = true;
                            _dragStartedWithRange =
                                _start != null && _end != null;
                          });
                          HapticFeedback.selectionClick();
                        }
                      : null,
                  onPanUpdate: ready
                      ? (details) {
                          final anchor = _dragAnchor;
                          if (anchor == null) return;
                          final local = vertical
                              ? details.localPosition.dy
                              : details.localPosition.dx;
                          final extent = vertical ? railHeight : railWidth;
                          final fraction = (local / extent).clamp(0.0, 1.0);
                          final range = dayPlanRangeFromPositions(
                            first: anchor,
                            second: fraction,
                          );
                          final anchorMinute = (anchor * 1440).round();
                          final selectableRange = _constrainToParentSegment(
                            range,
                            anchorMinute,
                          );
                          setState(() {
                            _start = selectableRange.start;
                            _end = selectableRange.end;
                          });
                          final pointerMinute = minuteAtPosition(
                            position: local,
                            extent: extent,
                          );
                          final crossedSnap =
                              _lastHapticMinute != pointerMinute;
                          _lastHapticMinute = pointerMinute;
                          if (crossedSnap) {
                            HapticFeedback.selectionClick();
                          }
                        }
                      : null,
                  onPanEnd: ready
                      ? (_) {
                          setState(() {
                            _isDragging = false;
                            _dragStartedWithRange = false;
                            _dragAnchor = null;
                          });
                        }
                      : null,
                  onPanCancel: ready
                      ? () {
                          setState(() {
                            _isDragging = false;
                            _dragStartedWithRange = false;
                            _dragAnchor = null;
                          });
                        }
                      : null,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: ready
                                ? AppPalette.card
                                : AppPalette.card.withValues(alpha: 0.55),
                          ),
                        ),
                        ..._hourMarkers(
                          vertical: vertical,
                          width: railWidth,
                          height: railHeight,
                        ),
                        ..._scheduledBlocks(
                          activities,
                          vertical: vertical,
                          width: railWidth,
                          height: railHeight,
                        ),
                        if (startFraction != null && endFraction != null)
                          Positioned(
                            left: vertical ? 0 : railWidth * startFraction,
                            right: vertical ? 0 : railWidth * (1 - endFraction),
                            top: vertical ? railHeight * startFraction : 0,
                            bottom: vertical
                                ? railHeight * (1 - endFraction)
                                : 0,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color:
                                    (conflict
                                            ? AppPalette.danger
                                            : (_category?.color ??
                                                  AppPalette.accent))
                                        .withValues(alpha: 0.36),
                                borderRadius: BorderRadius.circular(20),
                              ),
                            ),
                          ),
                        if (_isDragging && _start != null && _end != null)
                          Positioned(
                            left: 12,
                            right: 12,
                            bottom: 10,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: AppPalette.card,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          '${_formatMinute(_start!)} – ${_formatMinute(_end!)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: AppPalette.text,
                                            fontSize: 18,
                                            fontWeight: FontWeight.w600,
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        '${_end! - _start!} mnt',
                                        style: const TextStyle(
                                          color: AppPalette.textDim,
                                          fontSize: 15,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (!ready)
                          Center(
                            child: Text(
                              activities.isEmpty
                                  ? 'Pilih jenis kegiatan'
                                  : 'Pilih blok atau jenis kegiatan',
                              style: TextStyle(
                                color: AppPalette.textDim,
                                fontSize: 18,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _hourMarkers({
    required bool vertical,
    required double width,
    required double height,
  }) {
    return [
      for (final hour in [0, 6, 12, 18, 24])
        Positioned(
          left: vertical ? 12 : (width * hour / 24 - (hour == 24 ? 34 : 0)),
          top: vertical ? (height * hour / 24 - (hour == 24 ? 22 : 0)) : 8,
          child: Text(
            hour.toString().padLeft(2, '0'),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: AppPalette.textDim.withValues(alpha: 0.9),
            ),
          ),
        ),
    ];
  }

  List<Widget> _scheduledBlocks(
    List<Activity> activities, {
    required bool vertical,
    required double width,
    required double height,
  }) {
    return [
      for (final activity in activities)
        _scheduledBlock(
          activity,
          vertical: vertical,
          width: width,
          height: height,
        ),
    ];
  }

  Widget _scheduledBlock(
    Activity activity, {
    required bool vertical,
    required double width,
    required double height,
  }) {
    final start = toUiMinute(activity.startMinute, activity.ampmHalf);
    final end = toUiMinute(activity.endMinute, activity.ampmHalf);
    final startFraction = start / 1440;
    final endFraction = end / 1440;
    final color = Color(activity.colorValue);
    final category = EnergyCategory.fromKey(activity.iconKey);
    final label = category == null || category.label == activity.title
        ? activity.title
        : '${category.label} · ${activity.title}';
    return Positioned(
      left: vertical ? 0 : width * startFraction,
      right: vertical ? 0 : width * (1 - endFraction),
      top: vertical ? height * startFraction : 0,
      bottom: vertical ? height * (1 - endFraction) : 0,
      child: IgnorePointer(
        child: Container(
          constraints: vertical
              ? const BoxConstraints(minHeight: 4)
              : const BoxConstraints(minWidth: 4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(16),
          ),
          alignment: vertical ? Alignment.centerLeft : Alignment.center,
          child: vertical
              ? SizedBox(
                  height: (height * (endFraction - startFraction)).clamp(
                    0.0,
                    height,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _blockLabel(label, color, show: (end - start) >= 45),
                  ),
                )
              : SizedBox(
                  width: (width * (endFraction - startFraction)).clamp(
                    0.0,
                    width,
                  ),
                  child: Center(
                    child: _blockLabel(
                      label,
                      color,
                      show: (width * (endFraction - startFraction)) >= 72,
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _blockLabel(String label, Color background, {required bool show}) {
    if (!show) return const SizedBox.shrink();
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: AppPalette.contentOn(background),
      ),
    );
  }

  void _adjustStart(int delta) {
    final start = _start;
    final end = _end;
    if (start == null || end == null) return;
    final halfStart = start < 720 ? 0 : 720;
    final parentStart = _parentStart ?? halfStart;
    final minStart = _parentGroupId == null
        ? 0
        : parentStart > halfStart
        ? parentStart
        : halfStart;
    if (minStart > end - 15) return;
    final next = (start + delta).clamp(minStart, end - 15);
    setState(() => _start = next);
    HapticFeedback.selectionClick();
  }

  void _adjustEnd(int delta) {
    final start = _start;
    final end = _end;
    if (start == null || end == null) return;
    final maxEnd = _segmentEndFor(start);
    if (maxEnd < start + 15) return;
    final next = (end + delta).clamp(start + 15, maxEnd);
    setState(() => _end = next);
    HapticFeedback.selectionClick();
  }

  void _setDuration(int minutes) {
    final start = _start;
    if (start == null) return;
    final maxEnd = _segmentEndFor(start);
    if (maxEnd < start + 15) return;
    setState(() => _end = (start + minutes).clamp(start + 15, maxEnd));
    HapticFeedback.selectionClick();
  }

  ({int start, int end}) _constrainToParentSegment(
    ({int start, int end}) range,
    int anchorMinute,
  ) {
    if (_parentGroupId == null) return range;
    final morning = anchorMinute < 720;
    final halfStart = morning ? 0 : 720;
    final halfEnd = morning ? 720 : 1440;
    final parentStart = _parentStart ?? halfStart;
    final parentEnd = _parentEnd ?? halfEnd;
    final segmentStart = parentStart > halfStart ? parentStart : halfStart;
    final segmentEnd = parentEnd < halfEnd ? parentEnd : halfEnd;
    if (segmentEnd - segmentStart < 15) return range;
    final start = range.start.clamp(segmentStart, segmentEnd - 15);
    final end = range.end.clamp(start + 15, segmentEnd);
    return (start: start, end: end);
  }

  int _segmentEndFor(int start) {
    if (_parentGroupId == null) return 1440;
    final halfEnd = start < 720 ? 720 : 1440;
    final parentEnd = _parentEnd ?? halfEnd;
    return parentEnd < halfEnd ? parentEnd : halfEnd;
  }

  int _maxDurationFrom(int start) {
    final remaining = _segmentEndFor(start) - start;
    return remaining > 0 ? remaining : 0;
  }

  bool _hasConflict(List<Activity> activities, [List<Task> tasks = const []]) {
    final start = _start;
    final end = _end;
    if (start == null || end == null) return false;
    if (_parentGroupId != null &&
        (start < (_parentStart ?? 0) || end > (_parentEnd ?? 1440))) {
      return true;
    }
    if (_parentGroupId != null && toDbHalf(start) != toDbHalf(end - 1)) {
      return true;
    }
    final activityConflict = activities.any((activity) {
      if (_parentActivityIds.values.contains(activity.id) ||
          (_parentGroupId != null && activity.groupId == _parentGroupId)) {
        return false;
      }
      final activityStart = toUiMinute(
        activity.startMinute,
        activity.ampmHalf,
        is24h: true,
      );
      final activityEnd = toUiMinute(
        activity.endMinute,
        activity.ampmHalf,
        is24h: true,
      );
      return start < activityEnd && activityStart < end;
    });
    if (activityConflict) return true;
    if (_parentGroupId == null || _parentActivityIds.isEmpty) return false;
    return tasks.any((task) {
      if (!_parentActivityIds.values.contains(task.activityId) ||
          task.startMinute == null ||
          task.endMinute == null) {
        return false;
      }
      final taskStart = toUiMinute(
        task.startMinute!,
        task.ampmHalf,
        is24h: true,
      );
      final taskEnd = toUiMinute(task.endMinute!, task.ampmHalf, is24h: true);
      return start < taskEnd && taskStart < end;
    });
  }

  Future<void> _saveBlock(DateTime date) async {
    final category = _category;
    final start = _start;
    final end = _end;
    if (category == null || start == null || end == null) {
      return;
    }
    setState(() => _saving = true);
    final ids = <AmPmHalf, int>{};
    try {
      final repository = ref.read(activityRepoProvider);
      if (_hasConflict(await repository.getByDate(date))) {
        _showConflictFeedback();
        return;
      }
      final lead =
          ref.read(settingsProvider).valueOrNull?.notifLeadMinutes ?? 1;
      final groupId = const Uuid().v4();
      for (final segment in splitDayRangeByHalf(start, end)) {
        final activity = Activity()
          ..title = category.label
          ..iconKey = category.key
          ..startMinute = segment.start
          ..endMinute = segment.end
          ..ampmHalf = segment.half
          ..date = dateOnly(date)
          ..colorValue = category.color.toARGB32()
          ..description = ''
          ..groupId = groupId
          ..recurrence = 'none'
          ..createdAt = DateTime.now()
          ..updatedAt = DateTime.now();
        ids[segment.half] = await repository.upsert(
          activity,
          notifLeadMinutes: lead,
        );
      }
      if (!mounted) return;
      HapticFeedback.lightImpact();
      setState(() {
        _parentGroupId = groupId;
        _parentActivityIds = ids;
        _parentStart = start;
        _parentEnd = end;
        _start = null;
        _end = null;
        final taskToSchedule = ref.read(schedulingTaskProvider);
        _titleController.text = taskToSchedule?.title ?? '';
        _locationController.clear();
        _noteController.clear();
        _taskCategory = taskToSchedule?.category;
        _taskColor = taskToSchedule?.colorValue;
        _taskSymbolKey = taskToSchedule?.symbolKey;
        _showTaskDetails = false;
      });
    } catch (error) {
      final repository = ref.read(activityRepoProvider);
      for (final id in ids.values) {
        await repository.delete(id);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Belum tersimpan. Coba lagi.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveTask(DateTime date) async {
    final start = _start;
    final end = _end;
    final title = _titleController.text.trim();
    if (start == null || end == null || title.isEmpty) return;
    setState(() => _saving = true);
    try {
      final activityRepo = ref.read(activityRepoProvider);
      final taskRepo = ref.read(taskRepoProvider);
      final latestActivities = await activityRepo.getByDate(date);
      final latestTasks = await taskRepo.getAll();
      if (_hasConflict(latestActivities, latestTasks)) {
        _showConflictFeedback();
        return;
      }
      final half = toDbHalf(start);
      final existingTask = ref.read(schedulingTaskProvider);
      final editedDescription = [
        if (_locationController.text.trim().isNotEmpty)
          'Tempat: ${_locationController.text.trim()}',
        if (_noteController.text.trim().isNotEmpty) _noteController.text.trim(),
      ].join('\n');
      final task = existingTask ?? Task()
        ..title = title
        ..description = editedDescription.isEmpty
            ? existingTask?.description
            : editedDescription
        ..category = _taskCategory
        ..colorValue = _taskColor
        ..symbolKey = _taskSymbolKey
        ..activityId = _parentActivityIds[half]
        ..date = dateOnly(date)
        ..ampmHalf = half
        ..startMinute = toDbMinute(start)
        ..endMinute = toDbEndMinute(end, half)
        ..updatedAt = DateTime.now();
      if (existingTask == null) {
        task.createdAt = DateTime.now();
        await taskRepo.add(task);
      } else {
        await taskRepo.update(task);
      }
      ref.read(schedulingTaskProvider.notifier).state = null;
      if (!mounted) return;
      HapticFeedback.lightImpact();
      _clearRange();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Belum tersimpan. Coba lagi.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _clearRange() {
    setState(() {
      _start = null;
      _end = null;
      _isDragging = false;
      _dragStartedWithRange = false;
      _dragAnchor = null;
      _titleController.clear();
      _locationController.clear();
      _noteController.clear();
      _taskCategory = null;
      _taskColor = null;
      _taskSymbolKey = null;
      _showTaskDetails = false;
    });
  }

  void _startAnotherBlock() {
    setState(() {
      _parentGroupId = null;
      _parentActivityIds = const {};
      _parentStart = null;
      _parentEnd = null;
      _start = null;
      _end = null;
      _isDragging = false;
      _dragStartedWithRange = false;
      _dragAnchor = null;
      _titleController.clear();
      _locationController.clear();
      _noteController.clear();
      _taskCategory = null;
      _taskColor = null;
      _taskSymbolKey = null;
      _showTaskDetails = false;
    });
  }

  void _showConflictFeedback() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Waktu bentrok dengan jadwal lain')),
    );
  }

  void _selectExistingBlock(Activity selected, List<Activity> activities) {
    final group = selected.groupId;
    final blocks = activities.where((activity) {
      return group == null
          ? activity.id == selected.id
          : activity.groupId == group;
    }).toList();
    final ids = <AmPmHalf, int>{};
    var start = 1440;
    var end = 0;
    for (final block in blocks) {
      ids[block.ampmHalf] = block.id;
      final blockStart = toUiMinute(block.startMinute, block.ampmHalf);
      final blockEnd = toUiMinute(block.endMinute, block.ampmHalf);
      if (blockStart < start) start = blockStart;
      if (blockEnd > end) end = blockEnd;
    }
    final category =
        EnergyCategory.fromKey(selected.iconKey) ??
        EnergyCategory(
          key: selected.iconKey ?? 'activity:${selected.id}',
          label: selected.title,
          icon: Icons.circle_outlined,
          color: Color(selected.colorValue),
        );
    final pendingTask = ref.read(schedulingTaskProvider);
    setState(() {
      _category = category;
      _parentGroupId = group ?? 'activity-${selected.id}';
      _parentActivityIds = ids;
      _parentStart = start;
      _parentEnd = end;
      _start = null;
      _end = null;
      _titleController.text = pendingTask?.title ?? '';
      _taskCategory = pendingTask?.category;
      _taskColor = pendingTask?.colorValue;
      _taskSymbolKey = pendingTask?.symbolKey;
      _locationController.clear();
      _noteController.clear();
      _showTaskDetails = false;
    });
  }

  void _close() => ref.read(dayPlannerOpenProvider.notifier).state = false;

  Future<void> _openTaskAudit() async {
    if (_start != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Simpan atau batalkan pilihan waktu dulu.'),
        ),
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppPalette.card,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const TaskAuditSheet(),
    );
  }

  Future<void> _chooseTaskCategory() async {
    _taskCategoryController.text = _taskCategory ?? '';
    final existingTasks = await ref.read(taskRepoProvider).getAll();
    if (!mounted) return;
    final projectColors = <String, int?>{};
    final projectSymbols = <String, String?>{};
    for (final task in existingTasks) {
      final project = task.category?.trim();
      if (project != null && project.isNotEmpty) {
        projectColors.putIfAbsent(project, () => task.colorValue);
        projectSymbols.putIfAbsent(project, () => task.symbolKey);
      }
    }
    final projects = projectColors.keys.toList()..sort();
    var color = _taskColor;
    var symbolKey = _taskSymbolKey;
    final result = await showDialog<(String?, int?, String?)?>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Kategori'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _taskCategoryController,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  hintText: 'Nama kategori',
                ),
              ),
              if (projects.isNotEmpty) ...[
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 96),
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final project in projects)
                          ChoiceChip(
                            label: Text(project),
                            selected: _taskCategoryController.text == project,
                            onSelected: (_) => setDialogState(() {
                              _taskCategoryController.text = project;
                              color = projectColors[project];
                              symbolKey = projectSymbols[project];
                            }),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: color == null ? AppPalette.stroke : Color(color!),
                      shape: BoxShape.circle,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      final picked = await showTaskColorPicker(
                        context,
                        currentColor: color,
                      );
                      if (picked != null) {
                        setDialogState(() => color = picked);
                      }
                    },
                    icon: const Icon(Icons.palette_outlined, size: 18),
                    label: const Text('Warna'),
                  ),
                  if (color != null)
                    IconButton(
                      tooltip: 'Hapus warna',
                      onPressed: () => setDialogState(() => color = null),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                ],
              ),
              TextButton.icon(
                onPressed: () async {
                  final picked = await showTaskSymbolPicker(
                    context,
                    currentKey: symbolKey,
                  );
                  if (picked != null) {
                    setDialogState(
                      () => symbolKey = picked.isEmpty ? null : picked,
                    );
                  }
                },
                icon: TaskSymbols.display(symbolKey),
                label: Text(TaskSymbols.fromKey(symbolKey)?.label ?? 'Simbol'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, ('', null, null)),
              child: const Text('Tanpa kategori'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, (
                _taskCategoryController.text.trim(),
                color,
                symbolKey,
              )),
              child: const Text('Pakai'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _taskCategory = result.$1?.isEmpty == true ? null : result.$1;
      _taskColor = result.$2;
      _taskSymbolKey = result.$3;
    });
  }

  void _shiftDay(DateTime date, int days) {
    ref.read(currentDateProvider.notifier).state = dateOnly(
      date.add(Duration(days: days)),
    );
    _clearRange();
    setState(() {
      _category = null;
      _parentGroupId = null;
      _parentActivityIds = const {};
      _parentStart = null;
      _parentEnd = null;
      _showTaskDetails = false;
    });
    HapticFeedback.selectionClick();
  }
}

class _BlockTaskList extends ConsumerStatefulWidget {
  const _BlockTaskList({required this.tasks});

  final List<Task> tasks;

  @override
  ConsumerState<_BlockTaskList> createState() => _BlockTaskListState();
}

class _BlockTaskListState extends ConsumerState<_BlockTaskList> {
  String? _categoryFilter;
  int? _colorFilter;

  @override
  Widget build(BuildContext context) {
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.35;
    final categories =
        widget.tasks
            .map((task) => task.category?.trim())
            .whereType<String>()
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final colors =
        widget.tasks
            .map((task) => task.colorValue)
            .whereType<int>()
            .toSet()
            .toList()
          ..sort();
    final visibleTasks = widget.tasks.where((task) {
      return (_categoryFilter == null ||
              task.category?.trim() == _categoryFilter) &&
          (_colorFilter == null || task.colorValue == _colorFilter);
    }).toList();
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 220),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (categories.isNotEmpty || colors.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (categories.isNotEmpty) ...[
                    for (final category in [null, ...categories])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(category ?? 'Semua'),
                          selected: _categoryFilter == category,
                          onSelected: (_) =>
                              setState(() => _categoryFilter = category),
                          visualDensity: VisualDensity.compact,
                          labelStyle: const TextStyle(fontSize: 13),
                        ),
                      ),
                  ],
                  for (final color in colors)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => setState(() {
                          _colorFilter = _colorFilter == color ? null : color;
                        }),
                        child: Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          child: Container(
                            width: 22,
                            height: 22,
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
                ],
              ),
            ),
          Expanded(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: visibleTasks.length,
              separatorBuilder: (_, _) => const SizedBox(height: 3),
              itemBuilder: (context, index) {
                final task = visibleTasks[index];
                final start = task.startMinute == null
                    ? null
                    : toUiMinute(task.startMinute!, task.ampmHalf);
                final end = task.endMinute == null
                    ? null
                    : toUiMinute(task.endMinute!, task.ampmHalf);
                final time = start == null || end == null
                    ? null
                    : '${_formatMinute(start)}–${_formatMinute(end)}';
                final content = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: largeText ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        color: AppPalette.text,
                        decoration: task.isCompleted
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    if (task.category?.isNotEmpty == true)
                      Text(
                        task.category!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: task.colorValue == null
                              ? AppPalette.textDim
                              : Color(task.colorValue!),
                        ),
                      ),
                    if (task.description?.isNotEmpty == true)
                      Text(
                        task.description!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          color: AppPalette.textDim,
                        ),
                      ),
                  ],
                );
                return InkWell(
                  onTap: () =>
                      ref.read(taskRepoProvider).toggleCompletion(task.id),
                  onLongPress: () => showTaskDetailSheet(context, task),
                  borderRadius: BorderRadius.circular(8),
                  child: Row(
                    children: largeText
                        ? [
                            if (time != null)
                              Text(
                                time,
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: AppPalette.textDim,
                                ),
                              ),
                            Row(
                              children: [
                                Expanded(child: content),
                                IconButton(
                                  tooltip: 'Opsi task',
                                  onPressed: () =>
                                      showTaskDetailSheet(context, task),
                                  icon: const Icon(Icons.more_horiz_rounded),
                                ),
                              ],
                            ),
                          ]
                        : [
                            if (task.colorValue != null)
                              Container(
                                width: 5,
                                height: 34,
                                margin: const EdgeInsets.only(right: 9),
                                decoration: BoxDecoration(
                                  color: Color(task.colorValue!),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            if (time != null)
                              SizedBox(
                                width: 116,
                                child: Text(
                                  time,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    color: AppPalette.textDim,
                                  ),
                                ),
                              ),
                            Expanded(child: content),
                            IconButton(
                              tooltip: 'Opsi task',
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  showTaskDetailSheet(context, task),
                              icon: const Icon(Icons.more_horiz_rounded),
                            ),
                          ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PlannerHeader extends StatelessWidget {
  const _PlannerHeader({
    required this.date,
    required this.onClose,
    required this.onShift,
    required this.onAudit,
  });
  final DateTime date;
  final VoidCallback onClose;
  final ValueChanged<int> onShift;
  final VoidCallback onAudit;

  @override
  Widget build(BuildContext context) {
    final today = dateOnly(DateTime.now()) == dateOnly(date);
    return Row(
      children: [
        IconButton(
          onPressed: onClose,
          tooltip: 'Kembali ke jam',
          iconSize: 28,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            today ? 'Hari ini' : '${date.day} ${_monthName(date.month)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontSize: 22,
              fontWeight: FontWeight.w600,
              color: AppPalette.text,
            ),
          ),
        ),
        const Spacer(),
        IconButton(
          tooltip: 'Audit tugas',
          onPressed: onAudit,
          icon: const Icon(Icons.checklist_rounded),
        ),
        IconButton(
          tooltip: 'Hari sebelumnya',
          onPressed: () => onShift(-1),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        IconButton(
          tooltip: 'Hari berikutnya',
          onPressed: () => onShift(1),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }
}

class _ScrollIfNeeded extends StatelessWidget {
  const _ScrollIfNeeded({required this.scroll, required this.child});

  final bool scroll;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      scroll ? SingleChildScrollView(child: child) : child;
}

class _EnergyChoices extends StatelessWidget {
  const _EnergyChoices({required this.selected, required this.onSelect});

  final EnergyCategory? selected;
  final ValueChanged<EnergyCategory> onSelect;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 1120
            ? EnergyCategory.all.length
            : 4;
        const spacing = 8.0;
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.35;
        final stacked = constraints.maxWidth < 520;
        final height = largeText ? 84.0 : (stacked ? 76.0 : 56.0);
        final choices = [
          for (final category in EnergyCategory.all)
            SizedBox(
              width: width,
              child: _EnergyChoice(
                category: category,
                selected: category == selected,
                compact: columns == EnergyCategory.all.length,
                stacked: stacked,
                height: height,
                onTap: () => onSelect(category),
              ),
            ),
        ];

        if (columns == EnergyCategory.all.length) {
          return Row(
            children: [
              for (var index = 0; index < choices.length; index++) ...[
                if (index > 0) const SizedBox(width: 8),
                Expanded(child: choices[index].child!),
              ],
            ],
          );
        }
        return Wrap(spacing: spacing, runSpacing: 8, children: choices);
      },
    );
  }
}

class _EnergyChoice extends StatelessWidget {
  const _EnergyChoice({
    required this.category,
    required this.selected,
    required this.onTap,
    this.compact = false,
    this.stacked = false,
    this.height = 52,
  });

  final EnergyCategory category;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;
  final bool stacked;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? category.color.withValues(alpha: 0.28)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(
          height: height,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: stacked ? 4 : compact ? 8 : 12,
            ),
            child: stacked
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(category.icon, size: 20, color: category.color),
                      const SizedBox(height: 3),
                      Text(
                        category.label,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.05,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                          color: AppPalette.text,
                        ),
                      ),
                    ],
                  )
                : Row(
                    mainAxisAlignment: compact
                        ? MainAxisAlignment.center
                        : MainAxisAlignment.start,
                    children: [
                      Icon(category.icon, size: 20, color: category.color),
                      SizedBox(width: compact ? 5 : 8),
                      Flexible(
                        child: Text(
                          category.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: AppPalette.text,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class ExpandedIfVertical extends StatelessWidget {
  const ExpandedIfVertical({
    super.key,
    required this.vertical,
    required this.child,
  });
  final bool vertical;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      vertical ? Expanded(child: child) : child;
}

class _RangeEditor extends StatelessWidget {
  const _RangeEditor({
    required this.start,
    required this.end,
    required this.vertical,
    required this.onStartChanged,
    required this.onEndChanged,
  });

  final int start;
  final int end;
  final bool vertical;
  final ValueChanged<int> onStartChanged;
  final ValueChanged<int> onEndChanged;

  @override
  Widget build(BuildContext context) {
    final startControl = _TimeStepper(
      label: 'Mulai',
      minute: start,
      onChanged: onStartChanged,
    );
    final endControl = _TimeStepper(
      label: 'Selesai',
      minute: end,
      onChanged: onEndChanged,
    );
    if (vertical) {
      return Column(children: [startControl, endControl]);
    }
    return Row(
      children: [
        Expanded(child: startControl),
        const SizedBox(width: 12),
        Expanded(child: endControl),
      ],
    );
  }
}

class _DurationChoices extends StatelessWidget {
  const _DurationChoices({
    required this.selected,
    required this.maxDuration,
    required this.onSelect,
    this.longBlock = false,
  });

  final int selected;
  final int maxDuration;
  final ValueChanged<int> onSelect;
  final bool longBlock;

  static const _taskDurations = [15, 30, 45, 60, 90, 120];
  static const _blockDurations = [30, 60, 120, 180, 240, 360];

  @override
  Widget build(BuildContext context) {
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.35;
    final durations = longBlock ? _blockDurations : _taskDurations;
    if (largeText) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Durasi',
            style: TextStyle(fontSize: 14, color: AppPalette.textDim),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final minutes in durations)
                _choice(minutes, largeText: true),
            ],
          ),
        ],
      );
    }
    return Row(
      children: [
        const Text(
          'Durasi',
          style: TextStyle(fontSize: 14, color: AppPalette.textDim),
        ),
        const SizedBox(width: 12),
        for (final minutes in durations) ...[
          if (minutes != durations.first) const SizedBox(width: 4),
          Expanded(child: _choice(minutes)),
        ],
      ],
    );
  }

  Widget _choice(int minutes, {bool largeText = false}) {
    final enabled = minutes <= maxDuration;
    final label = Text(
      '${minutes}m',
      style: TextStyle(
        fontSize: 15,
        fontWeight: selected == minutes ? FontWeight.w600 : FontWeight.w500,
        color: enabled
            ? AppPalette.text
            : AppPalette.textDim.withValues(alpha: 0.45),
      ),
    );
    return Material(
      color: selected == minutes
          ? AppPalette.accent.withValues(alpha: 0.2)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: enabled ? () => onSelect(minutes) : null,
        borderRadius: BorderRadius.circular(12),
        child: largeText
            ? ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    child: label,
                  ),
                ),
              )
            : SizedBox(height: 48, child: Center(child: label)),
      ),
    );
  }
}

class _TimeStepper extends StatelessWidget {
  const _TimeStepper({
    required this.label,
    required this.minute,
    required this.onChanged,
  });

  final String label;
  final int minute;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, color: AppPalette.textDim),
              ),
              Text(
                _formatMinute(minute),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                  color: AppPalette.text,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: '$label 15 menit lebih awal',
          onPressed: () => onChanged(-15),
          icon: const Icon(Icons.remove_rounded),
          iconSize: 24,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        ),
        IconButton(
          tooltip: '$label 15 menit lebih akhir',
          onPressed: () => onChanged(15),
          icon: const Icon(Icons.add_rounded),
          iconSize: 24,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        ),
      ],
    );
  }
}

class _SaveRow extends StatelessWidget {
  const _SaveRow({
    required this.saving,
    required this.canSave,
    required this.conflict,
    required this.label,
    required this.onCancel,
    required this.onSave,
  });

  final bool saving;
  final bool canSave;
  final bool conflict;
  final String label;
  final VoidCallback onCancel;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (conflict)
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Di luar blok atau bentrok',
              style: TextStyle(color: AppPalette.danger, fontSize: 15),
            ),
          ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: TextButton(
                onPressed: onCancel,
                style: TextButton.styleFrom(minimumSize: const Size(0, 52)),
                child: const Text('Batal'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                onPressed: canSave && !saving ? onSave : null,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 52),
                  backgroundColor: AppPalette.accent,
                  foregroundColor: AppPalette.contentOn(AppPalette.accent),
                ),
                child: saving
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(label),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

String _formatMinute(int minute) {
  final normalized = minute.clamp(0, 1440);
  final hour = normalized == 1440 ? 24 : normalized ~/ 60;
  final mins = normalized == 1440 ? 0 : normalized % 60;
  return '${hour.toString().padLeft(2, '0')}:${mins.toString().padLeft(2, '0')}';
}

String _monthName(int month) => const [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'Mei',
  'Jun',
  'Jul',
  'Agu',
  'Sep',
  'Okt',
  'Nov',
  'Des',
][month - 1];
