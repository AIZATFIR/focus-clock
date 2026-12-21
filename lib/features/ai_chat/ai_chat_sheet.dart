import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../providers/providers.dart';
import '../../services/ai_service.dart';
import '../../services/voice_assistant_service.dart';

/// AI chat panel. Conversation stays in app memory and is cleared when reset
/// or when the app process ends.
class AiChatPanel extends ConsumerStatefulWidget {
  const AiChatPanel({
    super.key,
    this.scrollController,
    this.onExpandSheet,
    this.onClose,
  });
  final ScrollController? scrollController;
  final VoidCallback? onExpandSheet;
  final VoidCallback? onClose;

  @override
  ConsumerState<AiChatPanel> createState() => _AiChatPanelState();
}

class _AiChatPanelState extends ConsumerState<AiChatPanel> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  final _listCtrl = ScrollController();
  bool _sending = false;

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    _listCtrl.dispose();
    super.dispose();
  }

  void _append(ChatMessage m) {
    ref.read(aiTranscriptProvider.notifier).state = [
      ...ref.read(aiTranscriptProvider),
      m,
    ];
  }

  void _replaceLast(ChatMessage m) {
    final list = [...ref.read(aiTranscriptProvider)];
    if (list.isNotEmpty) list.removeLast();
    list.add(m);
    ref.read(aiTranscriptProvider.notifier).state = list;
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending) return;

    _ctrl.clear();
    final transcript = [...ref.read(aiTranscriptProvider)];
    ref.read(aiTranscriptProvider.notifier).state = [
      for (final message in transcript)
        message.isDeliveryFailure
            ? ChatMessage(
                role: message.role,
                text: message.text,
                modeLabel: message.modeLabel,
                isDeliveryFailure: true,
              )
            : message,
    ];
    _append(ChatMessage(role: 'user', text: text));
    _append(ChatMessage(role: 'model', text: '', isLoading: true));
    setState(() => _sending = true);
    _scrollToBottom();

    final ai = ref.read(aiServiceProvider);
    try {
      final reply = await ai.send(text);
      final modeLabel = ai.activeMode.label;

      _replaceLast(
        ChatMessage(
          role: 'model',
          text: reply,
          modeLabel: modeLabel,
          proposalIds: ai.lastTurnProposals
              .map((proposal) => proposal.id)
              .toList(),
          isDeliveryFailure: ai.hasRetryableTurn,
          isRetryAvailable: ai.hasRetryableTurn,
        ),
      );

      // Aura Voice Output (TTS)
      if (!ai.hasRetryableTurn) {
        ref.read(voiceAssistantServiceProvider).speak(reply);
      }
    } catch (e) {
      _replaceLast(
        ChatMessage(
          role: 'model',
          text: aiUserFacingError(e),
          isDeliveryFailure: ai.hasRetryableTurn,
          isRetryAvailable: ai.hasRetryableTurn,
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToBottom();
      _focus.requestFocus();
    }
  }

  Future<void> _retry(ChatMessage message) async {
    if (_sending || !message.isRetryAvailable) return;
    final messages = [...ref.read(aiTranscriptProvider)];
    final index = messages.indexOf(message);
    if (index < 0) return;

    messages[index] = ChatMessage(
      role: 'model',
      text: message.text,
      modeLabel: message.modeLabel,
      isDeliveryFailure: true,
      isRetryAvailable: true,
      isRetryLoading: true,
    );
    ref.read(aiTranscriptProvider.notifier).state = messages;
    setState(() => _sending = true);

    final ai = ref.read(aiServiceProvider);
    try {
      final reply = await ai.retry();
      messages[index] = ChatMessage(
        role: 'model',
        text: reply ?? message.text,
        modeLabel: ai.activeMode.label,
        proposalIds: ai.lastTurnProposals
            .map((proposal) => proposal.id)
            .toList(),
        isDeliveryFailure: ai.hasRetryableTurn,
        isRetryAvailable: ai.hasRetryableTurn,
      );
      ref.read(aiTranscriptProvider.notifier).state = [...messages];
      if (!ai.hasRetryableTurn && reply != null) {
        ref.read(voiceAssistantServiceProvider).speak(reply);
      }
    } catch (error) {
      messages[index] = ChatMessage(
        role: 'model',
        text: aiUserFacingError(error),
        isDeliveryFailure: ai.hasRetryableTurn,
        isRetryAvailable: ai.hasRetryableTurn,
      );
      ref.read(aiTranscriptProvider.notifier).state = [...messages];
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToBottom();
    }
  }

  void _triggerVoiceInput() {
    final voice = ref.read(voiceAssistantServiceProvider);
    if (voice.isListening.value) {
      voice.stopListening();
    } else {
      widget.onExpandSheet?.call();
      voice.startListening(
        onResult: (spokenText) {
          if (spokenText.trim().isNotEmpty) {
            _ctrl.text = spokenText;
          }
        },
      );
    }
  }

  void _newChat() {
    ref.read(voiceAssistantServiceProvider).stopSpeaking();
    ref.read(aiServiceProvider).reset();
    ref.read(aiTranscriptProvider.notifier).state = <ChatMessage>[];
  }

  Future<void> _confirmProposal(AiActionProposal proposal) async {
    final ai = ref.read(aiServiceProvider);
    final result = ai.confirmProposal(proposal.id);
    setState(() {});
    await result;
    if (mounted) setState(() {});
  }

  void _cancelProposal(AiActionProposal proposal) {
    if (ref.read(aiServiceProvider).cancelProposal(proposal.id)) {
      setState(() {});
    }
  }

  void _scrollToBottom() {
    widget.onExpandSheet?.call();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_listCtrl.hasClients) {
        _listCtrl.animateTo(
          _listCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.of(context).viewInsets.bottom;
    final messages = ref.watch(aiTranscriptProvider);
    final voice = ref.watch(voiceAssistantServiceProvider);
    final ai = ref.watch(aiServiceProvider);
    final activeMode = ai.activeMode;

    return Column(
      children: [
        // Panel header: title + mode badge + blueprint + mic + new session
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
          child: Row(
            children: [
              const Icon(
                Icons.auto_awesome,
                size: 18,
                color: AppPalette.accent,
              ),
              const SizedBox(width: 8),
              const Text(
                'Pendamping tujuan',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 6),
              // Mode badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppPalette.accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppPalette.accent.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  activeMode.label,
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppPalette.accent,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Hapus percakapan',
                onPressed: messages.isEmpty ? null : _newChat,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
              if (widget.onClose != null)
                IconButton(
                  tooltip: 'Tutup',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
            ],
          ),
        ),

        // Messages
        Expanded(
          child: messages.isEmpty
              ? _EmptyState()
              : ListView.builder(
                  controller: _listCtrl,
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  itemCount: messages.length,
                  itemBuilder: (_, i) => _Bubble(
                    msg: messages[i],
                    onRetry: () => _retry(messages[i]),
                    proposals: messages[i].proposalIds
                        .map(ai.proposalById)
                        .whereType<AiActionProposal>()
                        .toList(),
                    onConfirm: _confirmProposal,
                    onCancel: _cancelProposal,
                  ),
                ),
        ),

        // Input bar with Microphone Voice button
        Container(
          padding: EdgeInsets.fromLTRB(12, 8, 12, 12 + pad),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppPalette.stroke)),
          ),
          child: Row(
            children: [
              // Mic Voice Input Button
              ValueListenableBuilder<bool>(
                valueListenable: voice.isListening,
                builder: (context, listening, _) {
                  return ValueListenableBuilder<bool>(
                    valueListenable: voice.isSpeaking,
                    builder: (context, speaking, _) {
                      return IconButton(
                        style: IconButton.styleFrom(
                          backgroundColor: listening
                              ? Colors.redAccent
                              : (speaking ? AppPalette.accent : AppPalette.bg),
                          foregroundColor: listening || speaking
                              ? Colors.white
                              : AppPalette.accent,
                        ),
                        icon: Icon(
                          listening
                              ? Icons.mic
                              : (speaking ? Icons.volume_up : Icons.mic_none),
                          size: 20,
                        ),
                        onPressed: () {
                          if (speaking) {
                            voice.stopSpeaking();
                          } else {
                            _triggerVoiceInput();
                          }
                        },
                      );
                    },
                  );
                },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  focusNode: _focus,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  maxLines: null,
                  decoration: InputDecoration(
                    hintText: '',
                    hintStyle: const TextStyle(
                      color: AppPalette.textDim,
                      fontSize: 14,
                    ),
                    filled: true,
                    fillColor: AppPalette.bg,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                child: _sending
                    ? const SizedBox(
                        width: 44,
                        height: 44,
                        child: Padding(
                          padding: EdgeInsets.all(10),
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: AppPalette.accent,
                          ),
                        ),
                      )
                    : IconButton(
                        style: IconButton.styleFrom(
                          backgroundColor: AppPalette.accent,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.all(10),
                        ),
                        icon: const Icon(Icons.send_rounded, size: 20),
                        onPressed: () => _send(),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Bubble ─────────────────────────────────────────────────────────────────

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.msg,
    required this.onRetry,
    required this.proposals,
    required this.onConfirm,
    required this.onCancel,
  });
  final ChatMessage msg;
  final VoidCallback onRetry;
  final List<AiActionProposal> proposals;
  final ValueChanged<AiActionProposal> onConfirm;
  final ValueChanged<AiActionProposal> onCancel;

  @override
  Widget build(BuildContext context) {
    final isUser = msg.role == 'user';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: isUser
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[
            Container(
              width: 28,
              height: 28,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                color: AppPalette.accent.withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: Icon(
                  Icons.auto_awesome,
                  size: 14,
                  color: AppPalette.accent,
                ),
              ),
            ),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isUser
                    ? AppPalette.accent.withValues(alpha: 0.15)
                    : AppPalette.bg,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(16),
                  topRight: const Radius.circular(16),
                  bottomLeft: Radius.circular(isUser ? 16 : 4),
                  bottomRight: Radius.circular(isUser ? 4 : 16),
                ),
                border: Border.all(
                  color: isUser
                      ? AppPalette.accent.withValues(alpha: 0.3)
                      : AppPalette.stroke,
                  width: 1,
                ),
              ),
              child: msg.isLoading
                  ? const SizedBox(width: 40, height: 16, child: _ThreeDots())
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MarkdownBody(
                          data: msg.text,
                          styleSheet: MarkdownStyleSheet(
                            p: const TextStyle(
                              fontSize: 14,
                              color: AppPalette.text,
                            ),
                            strong: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: AppPalette.text,
                            ),
                            em: const TextStyle(
                              fontStyle: FontStyle.italic,
                              color: AppPalette.text,
                            ),
                            listBullet: const TextStyle(color: AppPalette.text),
                          ),
                        ),
                        if (msg.isDeliveryFailure) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            children: [
                              const Icon(
                                Icons.error_outline,
                                size: 16,
                                color: AppPalette.textDim,
                              ),
                              const Text(
                                'Pesan belum terkirim',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppPalette.textDim,
                                ),
                              ),
                              if (msg.isRetryAvailable)
                                TextButton.icon(
                                  onPressed: msg.isRetryLoading
                                      ? null
                                      : onRetry,
                                  icon: msg.isRetryLoading
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.refresh, size: 16),
                                  label: const Text('Coba lagi'),
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(44, 36),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        for (final proposal in proposals) ...[
                          const SizedBox(height: 10),
                          _ActionProposalCard(
                            proposal: proposal,
                            onConfirm: () => onConfirm(proposal),
                            onCancel: () => onCancel(proposal),
                          ),
                        ],
                      ],
                    ),
            ),
          ),
          if (isUser) const SizedBox(width: 34),
        ],
      ),
    );
  }
}

class _ActionProposalCard extends StatefulWidget {
  const _ActionProposalCard({
    required this.proposal,
    required this.onConfirm,
    required this.onCancel,
  });

  final AiActionProposal proposal;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  State<_ActionProposalCard> createState() => _ActionProposalCardState();
}

class _ActionProposalCardState extends State<_ActionProposalCard> {
  Future<void> _editAdaptiveGoal() async {
    final edited = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) =>
          _AdaptiveGoalEditDialog(arguments: widget.proposal.arguments),
    );
    if (edited == null || !mounted) return;
    widget.proposal.arguments
      ..clear()
      ..addAll(edited);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final proposal = widget.proposal;
    final pending = proposal.status == AiActionProposalStatus.pending;
    final statusText = switch (proposal.status) {
      AiActionProposalStatus.pending => 'Menunggu persetujuan',
      AiActionProposalStatus.applying => 'Menerapkan…',
      AiActionProposalStatus.applied => 'Diterapkan ke jadwal',
      AiActionProposalStatus.cancelled => 'Dibatalkan',
      AiActionProposalStatus.failed => 'Belum diterapkan',
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppPalette.card,
        border: Border.all(color: AppPalette.stroke),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            proposal.summary,
            style: const TextStyle(
              color: AppPalette.text,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            proposal.error ?? statusText,
            style: const TextStyle(color: AppPalette.textDim, fontSize: 12),
          ),
          if (pending) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (proposal.toolName == 'schedule_adaptive_goal')
                  TextButton(
                    onPressed: _editAdaptiveGoal,
                    child: const Text('Ubah'),
                  ),
                OutlinedButton(
                  onPressed: widget.onCancel,
                  child: const Text('Batal'),
                ),
                FilledButton(
                  onPressed: widget.onConfirm,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppPalette.accent,
                    foregroundColor: Colors.black,
                  ),
                  child: const Text('Terapkan'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _AdaptiveGoalEditDialog extends StatefulWidget {
  const _AdaptiveGoalEditDialog({required this.arguments});

  final Map<String, dynamic> arguments;

  @override
  State<_AdaptiveGoalEditDialog> createState() =>
      _AdaptiveGoalEditDialogState();
}

class _AdaptiveGoalEditDialogState extends State<_AdaptiveGoalEditDialog> {
  late final TextEditingController _goalController;
  late DateTime _targetDate;
  late TimeOfDay _startTime;
  late double _dailyHours;
  late int _daysPerWeek;

  @override
  void initState() {
    super.initState();
    final args = widget.arguments;
    _goalController = TextEditingController(
      text: args['goal_title'] as String? ?? '',
    );
    final today = DateUtils.dateOnly(DateTime.now());
    final targetDate = DateTime.tryParse(args['target_date'] as String? ?? '');
    _targetDate =
        targetDate != null && DateUtils.dateOnly(targetDate).isAfter(today)
        ? DateUtils.dateOnly(targetDate)
        : today.add(const Duration(days: 30));
    final timeParts = (args['start_time'] as String? ?? '16:00').split(':');
    final hour = int.tryParse(timeParts.first);
    final minute = timeParts.length > 1 ? int.tryParse(timeParts[1]) : null;
    _startTime = TimeOfDay(
      hour: hour != null && hour >= 0 && hour < 24 ? hour : 16,
      minute: minute != null && minute >= 0 && minute < 60 ? minute : 0,
    );
    final duration = (args['daily_hours'] as num?)?.toDouble() ?? 1;
    _dailyHours = const [0.5, 1, 1.5, 2, 3, 4].contains(duration)
        ? duration
        : 1;
    _daysPerWeek = (args['days_per_week'] as num?)?.toInt() == 7 ? 7 : 5;
  }

  @override
  void dispose() {
    _goalController.dispose();
    super.dispose();
  }

  Future<void> _chooseDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final selected = await showDatePicker(
      context: context,
      initialDate: _targetDate.isAfter(today)
          ? _targetDate
          : today.add(const Duration(days: 1)),
      firstDate: today.add(const Duration(days: 1)),
      lastDate: today.add(const Duration(days: 365 * 5)),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(
            primary: AppPalette.accent,
            surface: AppPalette.card,
          ),
        ),
        child: child!,
      ),
    );
    if (selected != null) setState(() => _targetDate = selected);
  }

  Future<void> _chooseTime() async {
    final selected = await showTimePicker(
      context: context,
      initialTime: _startTime,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(
            primary: AppPalette.accent,
            surface: AppPalette.card,
          ),
        ),
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        ),
      ),
    );
    if (selected != null) setState(() => _startTime = selected);
  }

  String _dateLabel(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

  String _timeLabel(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppPalette.card,
      title: const Text('Atur latihan'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _goalController,
              autofocus: true,
              maxLength: 120,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Tujuan',
                counterText: '',
              ),
            ),
            const SizedBox(height: 8),
            _PlanValueRow(
              label: 'Target',
              value: _dateLabel(_targetDate),
              onTap: _chooseDate,
            ),
            _PlanValueRow(
              label: 'Mulai',
              value: _timeLabel(_startTime),
              onTap: _chooseTime,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<double>(
              initialValue: _dailyHours,
              decoration: const InputDecoration(labelText: 'Durasi'),
              items: const <double>[0.5, 1, 1.5, 2, 3, 4]
                  .map(
                    (hours) => DropdownMenuItem(
                      value: hours,
                      child: Text(
                        hours == 0.5
                            ? '30 menit'
                            : '${hours % 1 == 0 ? hours.toInt() : hours} jam',
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) setState(() => _dailyHours = value);
              },
            ),
            const SizedBox(height: 12),
            const Text(
              'Hari latihan',
              style: TextStyle(color: AppPalette.textDim, fontSize: 13),
            ),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 5, label: Text('Hari kerja')),
                ButtonSegment(value: 7, label: Text('Setiap hari')),
              ],
              selected: {_daysPerWeek},
              onSelectionChanged: (value) =>
                  setState(() => _daysPerWeek = value.first),
            ),
          ],
        ),
      ),
      actions: [
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: _goalController.text.trim().isEmpty
                    ? null
                    : () {
                        Navigator.pop(context, {
                          ...widget.arguments,
                          'goal_title': _goalController.text.trim(),
                          'target_date':
                              '${_targetDate.year.toString().padLeft(4, '0')}-${_targetDate.month.toString().padLeft(2, '0')}-${_targetDate.day.toString().padLeft(2, '0')}',
                          'start_time': _timeLabel(_startTime),
                          'daily_hours': _dailyHours,
                          'days_per_week': _daysPerWeek,
                        });
                      },
                child: const Text('Simpan draf'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlanValueRow extends StatelessWidget {
  const _PlanValueRow({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(color: AppPalette.textDim),
              ),
            ),
            Text(value, style: const TextStyle(color: AppPalette.text)),
            const SizedBox(width: 4),
            const Icon(
              Icons.chevron_right,
              size: 18,
              color: AppPalette.textDim,
            ),
          ],
        ),
      ),
    );
  }
}

class _ThreeDots extends StatefulWidget {
  const _ThreeDots();

  @override
  State<_ThreeDots> createState() => _ThreeDotsState();
}

class _ThreeDotsState extends State<_ThreeDots>
    with SingleTickerProviderStateMixin {
  late AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final phase = (_c.value - i * 0.2).clamp(0.0, 1.0);
            final opacity = (phase < 0.5 ? phase * 2 : (1 - phase) * 2).clamp(
              0.3,
              1.0,
            );
            return Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: AppPalette.accent.withValues(alpha: opacity),
                shape: BoxShape.circle,
              ),
            );
          }),
        );
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.auto_awesome, size: 48, color: AppPalette.accent),
            const SizedBox(height: 12),
            const Text(
              'Apa tujuanmu?',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            const Text(
              'Ceritakan. Kita cari satu langkah untuk hari ini.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppPalette.textDim, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}
