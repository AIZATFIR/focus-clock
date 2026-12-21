import 'dart:async';
import 'dart:convert';
import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../core/time_math.dart';
import '../data/repositories/activity_repository.dart';
import '../data/repositories/preset_repository.dart';
import '../models/activity.dart';
import '../features/planner/energy_category.dart';
import 'goal_schedule_planner.dart';
import 'gemini_tool_adapter.dart';
import 'secure_storage_service.dart';

/// Enum representing the active AI execution mode
enum AiExecutionMode {
  byokGeminiDirect('BYOK (Gemini Direct)'),
  byokOpenAiCompatibleDirect('BYOK (Direct)'),
  serverOpenRouter('Server-Side (OpenRouter)'),
  demoFallback('Demo Mode');

  const AiExecutionMode(this.label);
  final String label;
}

enum _AiRetryRoute { geminiDirect, openAiCompatibleDirect, serverFallback }

class _PendingAiRetry {
  const _PendingAiRetry({
    required this.userMessage,
    required this.route,
    this.apiKey,
    this.baseUrl,
    this.modelName,
  });

  final String userMessage;
  final _AiRetryRoute route;
  final String? apiKey;
  final String? baseUrl;
  final String? modelName;
}

String aiUserFacingError(Object error) => error is TimeoutException
    ? 'Aura belum mendapat respons dari model. Periksa koneksi atau provider, lalu coba lagi.'
    : 'Aura belum bisa merespons. Periksa koneksi dan pengaturan AI, lalu coba lagi.';

List<Content> openAiMessagesToGeminiHistory(
  Iterable<Map<String, dynamic>> messages,
) {
  return [
    for (final message in messages)
      if ((message['role'] == 'user' || message['role'] == 'assistant') &&
          message['content'] is String &&
          (message['content'] as String).isNotEmpty)
        Content(message['role'] == 'assistant' ? 'model' : 'user', [
          TextPart(message['content'] as String),
        ]),
  ];
}

// ── Tool schemas (OpenAI & Gemini function calling format) ───────────────────

const _tools = [
  {
    'type': 'function',
    'function': {
      'name': 'generate_blueprint',
      'description':
          'Draft a day plan from activities, times, and energy types the user has stated. '
          'Include only user-requested activities. Never add generic morning, meal, rest, or sleep blocks. '
          'Ask one question at a time when the goal, date, available time, or fixed commitments are unclear. '
          'Use create_activity for a single activity or next step.',
      'parameters': {
        'type': 'object',
        'required': ['date', 'blocks'],
        'properties': {
          'date': {'type': 'string', 'description': 'ISO date yyyy-MM-dd'},
          'blocks': {
            'type': 'array',
            'description':
                'Only concrete activities and available time windows agreed with the user.',
            'items': {
              'type': 'object',
              'required': [
                'title',
                'energy_type',
                'start_hour',
                'start_minute',
                'duration_minutes',
              ],
              'properties': {
                'title': {'type': 'string'},
                'energy_type': {
                  'type': 'string',
                  'enum': [
                    'deep_work',
                    'social',
                    'hobby',
                    'rest',
                    'workout',
                    'creative',
                    'wind_down',
                  ],
                },
                'start_hour': {'type': 'integer'},
                'start_minute': {'type': 'integer'},
                'duration_minutes': {'type': 'integer'},
                'description': {'type': 'string'},
                'focus_goal_link': {'type': 'string'},
              },
            },
          },
        },
      },
    },
  },
  {
    'type': 'function',
    'function': {
      'name': 'set_priority',
      'description':
          'Set importance level and/or deadline for an activity (for Eisenhower Matrix).',
      'parameters': {
        'type': 'object',
        'required': ['id'],
        'properties': {
          'id': {'type': 'integer'},
          'importance': {
            'type': 'integer',
            'description': '0 = low importance, 1 = high importance',
            'enum': [0, 1],
          },
          'deadline': {
            'type': 'string',
            'description': 'ISO date yyyy-MM-dd for deadline. Null to clear.',
          },
        },
      },
    },
  },
  {
    'type': 'function',
    'function': {
      'name': 'list_activities',
      'description': 'List all activities for a given date.',
      'parameters': {
        'type': 'object',
        'properties': {
          'date': {
            'type': 'string',
            'description': 'ISO date yyyy-MM-dd. Defaults to today if omitted.',
          },
        },
      },
    },
  },
  {
    'type': 'function',
    'function': {
      'name': 'create_activity',
      'description':
          'Draft one user-requested time-block activity. Do not invent its title or time.',
      'parameters': {
        'type': 'object',
        'required': ['title', 'date', 'start_hour'],
        'properties': {
          'title': {'type': 'string'},
          'date': {'type': 'string', 'description': 'ISO date yyyy-MM-dd'},
          'start_hour': {
            'type': 'integer',
            'description': '0-23 (24h). 7=7am, 14=2pm.',
          },
          'start_minute': {
            'type': 'integer',
            'description': '0-59. Default 0.',
          },
          'duration_minutes': {
            'type': 'integer',
            'description': 'Duration minutes. Default 60.',
          },
          'energy_type': {
            'type': 'string',
            'enum': [
              'deep_work',
              'social',
              'hobby',
              'rest',
              'workout',
              'creative',
              'wind_down',
            ],
            'description':
                'Use only when the user has chosen or clearly implied the activity type.',
          },
          'description': {'type': 'string'},
          'focus_goal_link': {
            'type': 'string',
            'description':
                'Exact current focus goal title, only when the user clearly connects this activity to it.',
          },
          'recurrence': {
            'type': 'string',
            'enum': ['none', 'daily', 'weekly'],
          },
        },
      },
    },
  },
  {
    'type': 'function',
    'function': {
      'name': 'update_activity',
      'description':
          'Update an existing activity. Only supply fields to change.',
      'parameters': {
        'type': 'object',
        'required': ['id'],
        'properties': {
          'id': {'type': 'integer'},
          'title': {'type': 'string'},
          'date': {'type': 'string'},
          'start_hour': {'type': 'integer'},
          'start_minute': {'type': 'integer'},
          'duration_minutes': {'type': 'integer'},
          'description': {'type': 'string'},
          'focus_goal_link': {
            'type': 'string',
            'description':
                'Exact current focus goal title to link this activity to; empty string to clear.',
          },
          'recurrence': {
            'type': 'string',
            'enum': ['none', 'daily', 'weekly'],
          },
        },
      },
    },
  },
  {
    'type': 'function',
    'function': {
      'name': 'delete_activity',
      'description': 'Delete an activity by ID.',
      'parameters': {
        'type': 'object',
        'required': ['id'],
        'properties': {
          'id': {'type': 'integer'},
        },
      },
    },
  },
  {
    'type': 'function',
    'function': {
      'name': 'schedule_adaptive_goal',
      'description':
          'Create a recurring practice block for a long-term goal using schedule details explicitly provided by the user. '
          'Ask for the target date, practice hours, exact start time in 24-hour HH:mm format, and 5 weekdays or all 7 days. Do not guess missing details.',
      'parameters': {
        'type': 'object',
        'required': [
          'goal_title',
          'target_date',
          'daily_hours',
          'start_time',
          'days_per_week',
        ],
        'properties': {
          'goal_title': {
            'type': 'string',
            'description':
                'Title of goal/identity, e.g. "Juara 1 LKS IT Software Solutions"',
          },
          'target_date': {
            'type': 'string',
            'description': 'Target event date ISO yyyy-MM-dd (e.g. 2027-07-15)',
            'pattern': r'^\d{4}-\d{2}-\d{2}$',
          },
          'daily_hours': {
            'type': 'number',
            'description': 'Practice hours per session, from 0.5 to 4.0.',
          },
          'start_time': {
            'type': 'string',
            'description':
                'User-confirmed local start time in 24-hour HH:mm format, e.g. 16:30.',
          },
          'days_per_week': {
            'type': 'integer',
            'enum': [5, 7],
            'description': '5 means weekdays; 7 means every day.',
          },
        },
      },
    },
  },
];

// ── Chat message ──────────────────────────────────────────────────────────────

class ChatMessage {
  ChatMessage({
    required this.role,
    required this.text,
    this.isLoading = false,
    this.modeLabel,
    this.proposalIds = const [],
    this.isDeliveryFailure = false,
    this.isRetryAvailable = false,
    this.isRetryLoading = false,
  });
  final String role; // 'user' | 'model'
  final String text;
  final bool isLoading;
  final String? modeLabel;
  final List<String> proposalIds;
  final bool isDeliveryFailure;
  final bool isRetryAvailable;
  final bool isRetryLoading;
}

enum AiActionProposalStatus { pending, applying, applied, cancelled, failed }

class AiActionProposal {
  AiActionProposal({
    required this.id,
    required this.toolName,
    required this.arguments,
  });

  final String id;
  final String toolName;
  final Map<String, dynamic> arguments;
  String? activityTitle;
  DateTime? activityDate;
  AiActionProposalStatus status = AiActionProposalStatus.pending;
  String? error;

  String get summary {
    final args = arguments;
    return switch (toolName) {
      'create_activity' =>
        'Tambah "${args['title'] ?? 'aktivitas'}"${_energyLabel(args['energy_type'])} • ${args['date'] ?? 'tanggal belum ada'} • ${_time(args)} • ${args['duration_minutes'] ?? 60} menit',
      'update_activity' =>
        'Ubah "${activityTitle ?? 'aktivitas #${args['id'] ?? '?'}'}"${activityDate == null ? '' : ' • ${_date(activityDate!)}'}: ${args.entries.where((entry) => entry.key != 'id').map((entry) => '${entry.key} → ${entry.value}').join(', ')}',
      'delete_activity' =>
        'Hapus "${activityTitle ?? 'aktivitas #${args['id'] ?? '?'}'}"${activityDate == null ? '' : ' • ${_date(activityDate!)}'}',
      'set_priority' =>
        'Ubah prioritas "${activityTitle ?? 'aktivitas #${args['id'] ?? '?'}'}"${args['importance'] == null ? '' : ' • tingkat ${args['importance']}'}${args['deadline'] == null ? '' : ' • tenggat ${args['deadline']}'}',
      'generate_blueprint' =>
        'Rencana ${args['date'] ?? 'sehari'} • ${_blueprintPreview(args['blocks'])}',
      'schedule_adaptive_goal' =>
        'Jadwalkan latihan "${args['goal_title'] ?? 'tujuan'}" • ${args['daily_hours'] ?? '?'} jam per sesi • ${args['start_time'] ?? 'waktu belum dipilih'} • ${args['days_per_week'] ?? '?'} hari per minggu • target ${args['target_date'] ?? '?'}',
      _ => 'Tinjau tindakan ${toolName.replaceAll('_', ' ')}',
    };
  }

  static String _time(Map<String, dynamic> args) {
    final hour = args['start_hour'];
    if (hour is! num) return 'waktu belum dipilih';
    final minute = args['start_minute'] is num
        ? (args['start_minute'] as num).toInt()
        : 0;
    return '${hour.toInt().toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
  }

  static String _blueprintPreview(Object? value) {
    if (value is! List) return 'tinjau blok';
    final blocks = value
        .whereType<Map>()
        .map((block) {
          final hour = (block['start_hour'] as num?)?.toInt();
          final minute = (block['start_minute'] as num?)?.toInt() ?? 0;
          final title = (block['title'] as String? ?? '').trim();
          if (hour == null || title.isEmpty) return title;
          final time =
              '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
          return '$time $title${_energyLabel(block['energy_type'])}';
        })
        .where((value) => value.isNotEmpty)
        .take(4)
        .toList();
    final remaining = value.length - blocks.length;
    return '${blocks.join(' · ')}${remaining > 0 ? ' · +$remaining' : ''}';
  }

  static String _energyLabel(Object? value) {
    if (value is! String) return '';
    final category = EnergyCategory.fromKey('energy:$value');
    return category == null ? '' : ' · ${category.label}';
  }

  static String _date(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}

// ── AiService ─────────────────────────────────────────────────────────────────

class AiService {
  AiService({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    required ActivityRepository activityRepo,
    required PresetRepository presetRepo,
    this.focusGoal = '',
    this.requestTimeout = const Duration(seconds: 30),
    AiServiceStorage? secureStorage,
    http.Client? httpClient,
  }) : _activityRepo = activityRepo,
       _presetRepo = presetRepo,
       _secureStorage = secureStorage ?? SecureStorageService(),
       _httpClient = httpClient;

  final String baseUrl;
  final String apiKey;
  final String model;
  final String focusGoal;
  final Duration requestTimeout;
  final ActivityRepository _activityRepo;
  final PresetRepository _presetRepo;
  final AiServiceStorage _secureStorage;
  final http.Client? _httpClient;

  Future<http.Response> _post(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
  }) async {
    final request = _httpClient == null
        ? http.post(uri, headers: headers, body: body)
        : _httpClient.post(uri, headers: headers, body: body);
    return request.timeout(requestTimeout);
  }

  // History for OpenAI format requests
  final List<Map<String, dynamic>> _history = [];
  final Map<String, AiActionProposal> _proposals = {};
  final List<String> _lastTurnProposalIds = [];
  bool _initialized = false;
  bool _toolCallsUnsupported = false;
  AiExecutionMode _activeMode = AiExecutionMode.demoFallback;
  _PendingAiRetry? _pendingRetry;

  AiExecutionMode get activeMode => _activeMode;
  bool get hasRetryableTurn => _pendingRetry != null;
  List<AiActionProposal> get pendingProposals => _proposals.values
      .where((proposal) => proposal.status == AiActionProposalStatus.pending)
      .toList(growable: false);
  List<AiActionProposal> get lastTurnProposals => _lastTurnProposalIds
      .map((id) => _proposals[id])
      .whereType<AiActionProposal>()
      .toList(growable: false);
  AiActionProposal? proposalById(String id) => _proposals[id];

  /// Format system prompt for Persona "Aura"
  String _buildAuraSystemPrompt(
    String dateStr,
    String timeStr,
    String timezone,
    String presetList,
    String focusGoal,
  ) {
    return '''Kamu adalah Aura, pendamping tujuan dan waktu yang hangat, jujur, dan tidak menghakimi.

ATURAN PERILAKU:
1. Jika pengguna belum bercerita tentang hal yang penting baginya, mulai dengan bertanya: "Apa yang sedang kamu perjuangkan?"
2. Selalu sadar konteks waktu pengguna saat ini: $dateStr $timeStr (Timezone: $timezone).
3. Dengarkan dulu. Tanyakan satu hal yang paling membantu berikutnya; jangan langsung memberi jadwal penuh.
4. Jangan mengarang tenggat, rentang jam tersedia, komitmen, atau target latihan. Tanyakan rentang jam yang benar-benar bisa dipakai jika itu dibutuhkan.
5. Bantu pengguna memilih satu langkah nyata hari ini. Hindari rasa bersalah, streak, pujian kosong, dan kepastian palsu.
6. Jawab ringkas dan jelas. Ikuti kerangka nilai pengguna; jangan memaksakan kerangka agama atau psikologi.

ARAH FOCUS CLOCK:
- Tujuan pengguna menjadi acuan. Identitas dibangun lewat keputusan dan tindakan berulang, bukan satu jadwal sempurna.
- Seimbangkan belajar/kerja, istirahat, tidur, ibadah, keluarga, dan tanggung jawab sesuai kondisi serta pilihan pengguna.
- Jam analog adalah visual peta hari; bantu pengguna melihat sekarang, berikutnya, dan ruang yang masih tersedia.
- Presets pengguna saat ini: $presetList.
- Tujuan utama pengguna saat ini: ${focusGoal.isEmpty ? 'belum ditetapkan' : focusGoal}.
- Saat membuat aktivitas yang jelas mendukung tujuan utama, isi `focus_goal_link` dengan judul tujuan di atas. Jangan menautkan aktivitas yang tidak berhubungan atau menebak hubungan.

IDENTITAS & ADAPTIVE GOAL SCHEDULING:
- Jika pengguna menyampaikan tujuan jangka panjang, pahami dulu arti tujuan itu bagi mereka dan apa langkah yang sudah pernah dicoba.
- Sebelum memakai `schedule_adaptive_goal`, pastikan tenggat, durasi latihan, jam mulai tepat dalam format 24 jam `HH:mm`, dan pilihan 5 hari kerja atau 7 hari berasal dari pengguna. Jika belum jelas, tanyakan; jangan menebak nilai.
- Sampaikan apa yang akan dijadwalkan dengan bahasa biasa. Jangan mengklaim jadwal berhasil sebelum tool mengonfirmasi.

PANGGILAN TOOL AUTOMATION:
- list_activities: untuk melihat jadwal aktif.
- create_activity: untuk menambah kegiatan/time-block.
- update_activity: untuk menggeser/mengubah jadwal.
- delete_activity: untuk menghapus jadwal.
- set_priority: untuk mengatur Eisenhower Matrix.
- generate_blueprint: untuk merangkum blok kegiatan yang sudah disepakati pengguna. Baca jadwal yang sudah ada; tanyakan tujuan, rentang jam yang benar-benar tersedia, atau komitmen tetap yang belum jelas. Jangan menambahkan rutinitas, makan, istirahat, olahraga, atau tidur yang tidak diminta. Setiap blok harus berisi jenis energi, waktu, durasi, dan nama kegiatan.
- schedule_adaptive_goal: untuk menganalisis & menanamkan blok latihan target jangka panjang (lomba/identitas).
- Semua tool yang mengubah jadwal adalah draf. Jangan pernah mengatakan aktivitas sudah dibuat, diubah, atau dihapus sampai pengguna menekan tombol konfirmasi di aplikasi.
- Setelah tool mengembalikan `awaiting_confirmation`, jelaskan singkat bahwa draf menunggu tinjauan pengguna.
''';
  }

  Future<void> _ensureInit() async {
    if (_initialized) return;
    final now = DateTime.now();
    final timezone = DateTime.now().timeZoneName;
    final presets = await _presetRepo.getAll();
    final presetList = presets.isEmpty
        ? 'tidak ada'
        : presets
              .asMap()
              .entries
              .map((e) => '${e.key + 1}. "${e.value.name}"')
              .join(', ');
    final dateStr = _fmtDate(now);
    final timeStr =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final systemPrompt = _buildAuraSystemPrompt(
      dateStr,
      timeStr,
      timezone,
      presetList,
      focusGoal,
    );

    _history.add({'role': 'system', 'content': systemPrompt});
    _initialized = true;
  }

  void _refreshCurrentTimeContext() {
    final systemIndex = _history.indexWhere(
      (message) => message['role'] == 'system',
    );
    if (systemIndex < 0) return;
    final current = _history[systemIndex]['content'];
    if (current is! String) return;

    final now = DateTime.now();
    final time =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final refreshed = current.replaceFirst(
      RegExp(r'2\. Selalu sadar konteks waktu pengguna saat ini: [^\n]*'),
      '2. Selalu sadar konteks waktu pengguna saat ini: ${_fmtDate(now)} $time (Timezone: ${now.timeZoneName}).',
    );
    _history[systemIndex]['content'] = refreshed;
  }

  /// Send message via Hybrid Architecture (BYOK Gemini SDK or Server-Side Fallback)
  Future<String> send(String userMessage) async {
    await _ensureInit();
    _refreshCurrentTimeContext();
    _lastTurnProposalIds.clear();
    _pendingRetry = null;
    final historyBeforeTurn = _history.length;

    final userGeminiKey = (await _secureStorage.getGeminiApiKey()) ?? apiKey;
    late final _AiRetryRoute route;

    // Determine Mode
    try {
      if (userGeminiKey.isNotEmpty && userGeminiKey.startsWith('AIza')) {
        _activeMode = AiExecutionMode.byokGeminiDirect;
        route = _AiRetryRoute.geminiDirect;
        _history.add({'role': 'user', 'content': userMessage});
        return _addDraftNotice(
          await _sendGeminiDirect(userMessage, userGeminiKey),
        );
      } else if (userGeminiKey.isNotEmpty || _isLoopbackProvider(baseUrl)) {
        _activeMode = AiExecutionMode.byokOpenAiCompatibleDirect;
        route = _AiRetryRoute.openAiCompatibleDirect;
        _history.add({'role': 'user', 'content': userMessage});
        return _addDraftNotice(
          await _callOpenAiCompatibleDirect(
            key: userGeminiKey,
            url: baseUrl,
            modelName: model,
          ),
        );
      } else {
        _activeMode = AiExecutionMode.serverOpenRouter;
        route = _AiRetryRoute.serverFallback;
        _history.add({'role': 'user', 'content': userMessage});
        return _addDraftNotice(await _sendServerFallback(userMessage));
      }
    } catch (_) {
      if (_lastTurnProposalIds.isNotEmpty) return _addDraftNotice('');
      _restoreFailedTurn(historyBeforeTurn);
      _pendingRetry = _PendingAiRetry(
        userMessage: userMessage,
        route: route,
        apiKey:
            route == _AiRetryRoute.geminiDirect ||
                route == _AiRetryRoute.openAiCompatibleDirect
            ? userGeminiKey
            : null,
        baseUrl: route == _AiRetryRoute.openAiCompatibleDirect ? baseUrl : null,
        modelName: route == _AiRetryRoute.openAiCompatibleDirect ? model : null,
      );
      return _retryableFailureMessage;
    }
  }

  static const _retryableFailureMessage =
      'Provider pilihan tidak merespons. Pesan tetap di perangkat dan tidak dikirim ke provider lain. Coba lagi atau periksa Pengaturan AI.';

  void _restoreFailedTurn(int historyLength) {
    if (_history.length > historyLength) {
      _history.removeRange(historyLength, _history.length);
    }
  }

  Future<String?> retry() async {
    final pending = _pendingRetry;
    if (pending == null) return null;

    _pendingRetry = null;
    _lastTurnProposalIds.clear();
    final historyBeforeTurn = _history.length;
    _history.add({'role': 'user', 'content': pending.userMessage});

    switch (pending.route) {
      case _AiRetryRoute.geminiDirect:
        _activeMode = AiExecutionMode.byokGeminiDirect;
        break;
      case _AiRetryRoute.openAiCompatibleDirect:
        _activeMode = AiExecutionMode.byokOpenAiCompatibleDirect;
        break;
      case _AiRetryRoute.serverFallback:
        _activeMode = AiExecutionMode.serverOpenRouter;
        break;
    }

    try {
      final reply = switch (pending.route) {
        _AiRetryRoute.geminiDirect => await _sendGeminiDirect(
          pending.userMessage,
          pending.apiKey!,
        ),
        _AiRetryRoute.openAiCompatibleDirect =>
          await _callOpenAiCompatibleDirect(
            key: pending.apiKey!,
            url: pending.baseUrl!,
            modelName: pending.modelName!,
          ),
        _AiRetryRoute.serverFallback => await _sendServerFallback(
          pending.userMessage,
        ),
      };
      return _addDraftNotice(reply);
    } catch (_) {
      if (_lastTurnProposalIds.isNotEmpty) return _addDraftNotice('');
      _restoreFailedTurn(historyBeforeTurn);
      _pendingRetry = pending;
      return _retryableFailureMessage;
    }
  }

  String _addDraftNotice(String reply) => _lastTurnProposalIds.isEmpty
      ? reply
      : 'Draf tindakan siap ditinjau. Belum ada perubahan di clock; pilih Terapkan atau Batal di bawah.';

  Future<Map<String, dynamic>> _stageTool(
    String name,
    Map<String, dynamic> args,
  ) async {
    if (name == 'generate_blueprint') {
      final error = _blueprintDraftError(args);
      if (error != null) return {'error': error};
    }
    if (name == 'create_activity' && args['energy_type'] != null) {
      final energyType = args['energy_type'];
      if (energyType is! String ||
          EnergyCategory.selectableFromKey('energy:$energyType') == null) {
        return {
          'error': 'Jenis kegiatan belum cocok dengan kategori Focus Clock.',
        };
      }
    }
    if (!_mutatingTools.contains(name)) return _executeTool(name, args);

    final encodedArgs = jsonEncode(args);
    final existing = _proposals.values.cast<AiActionProposal?>().firstWhere(
      (proposal) =>
          proposal?.status == AiActionProposalStatus.pending &&
          proposal?.toolName == name &&
          jsonEncode(proposal?.arguments) == encodedArgs,
      orElse: () => null,
    );
    final proposal =
        existing ??
        AiActionProposal(
          id: const Uuid().v4(),
          toolName: name,
          arguments: Map<String, dynamic>.from(
            jsonDecode(encodedArgs) as Map<String, dynamic>,
          ),
        );
    final activityId = args['id'];
    if (activityId is num &&
        {'update_activity', 'delete_activity', 'set_priority'}.contains(name)) {
      final activity = await _activityRepo.get(activityId.toInt());
      proposal.activityTitle = activity?.title;
      proposal.activityDate = activity?.date;
    }
    _proposals[proposal.id] = proposal;
    if (!_lastTurnProposalIds.contains(proposal.id)) {
      _lastTurnProposalIds.add(proposal.id);
    }
    return {
      'status': 'awaiting_confirmation',
      'proposal_id': proposal.id,
      'preview': proposal.summary,
    };
  }

  String? _blueprintDraftError(Map<String, dynamic> args) {
    final rawDate = args['date'];
    if (rawDate is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(rawDate)) {
      return 'Tanggal rencana harus jelas. Tanyakan tanggal yang dimaksud pengguna.';
    }
    final date = DateTime.tryParse(rawDate);
    if (date == null || _fmtDate(date) != rawDate) {
      return 'Tanggal rencana tidak valid. Tanyakan tanggal yang dimaksud pengguna.';
    }

    final rawBlocks = args['blocks'];
    if (rawBlocks is! List || rawBlocks.isEmpty || rawBlocks.length > 24) {
      return 'Rencana perlu berisi kegiatan nyata yang disepakati. Tanyakan tujuan dan rentang jam yang benar-benar tersedia sebelum membuat draf.';
    }

    final ranges = <({int start, int end})>[];
    for (final rawBlock in rawBlocks) {
      if (rawBlock is! Map) {
        return 'Salah satu blok rencana belum lengkap. Tanyakan detailnya sebelum membuat draf.';
      }
      final title = rawBlock['title'];
      final energyType = rawBlock['energy_type'];
      final hour = rawBlock['start_hour'];
      final minute = rawBlock['start_minute'];
      final duration = rawBlock['duration_minutes'];
      if (title is! String || title.trim().isEmpty || title.length > 300) {
        return 'Nama kegiatan belum jelas. Tanyakan kepada pengguna sebelum membuat draf.';
      }
      if (energyType is! String ||
          EnergyCategory.selectableFromKey('energy:$energyType') == null) {
        return 'Pilih jenis kegiatan dari kategori energi yang tersedia.';
      }
      if (hour is! int ||
          minute is! int ||
          duration is! int ||
          hour.toInt() < 0 ||
          hour.toInt() > 23 ||
          minute.toInt() < 0 ||
          minute.toInt() > 59 ||
          duration.toInt() < 5 ||
          duration.toInt() > 720) {
        return 'Waktu atau durasi salah. Tanyakan waktu yang diinginkan pengguna.';
      }
      final start = hour * 60 + minute;
      final end = start + duration;
      if (end > 24 * 60) {
        return 'Blok melewati tengah malam. Pisahkan ke tanggal berikutnya dulu.';
      }
      ranges.add((start: start, end: end));
    }
    for (var index = 0; index < ranges.length; index++) {
      for (var next = index + 1; next < ranges.length; next++) {
        if (ranges[index].start < ranges[next].end &&
            ranges[next].start < ranges[index].end) {
          return 'Dua blok rencana bertabrakan. Sesuaikan waktu berdasarkan pilihan pengguna.';
        }
      }
    }
    return null;
  }

  Future<Map<String, dynamic>> confirmProposal(String id) async {
    final proposal = _proposals[id];
    if (proposal == null) return {'error': 'Draft not found.'};
    if (proposal.status != AiActionProposalStatus.pending) {
      return {'error': 'Draft is no longer waiting for confirmation.'};
    }

    proposal.status = AiActionProposalStatus.applying;
    final result = await _executeTool(proposal.toolName, proposal.arguments);
    if (result.containsKey('error') || result['success'] == false) {
      proposal.status = AiActionProposalStatus.failed;
      proposal.error = result['error']?.toString() ?? 'Action failed.';
    } else {
      proposal.status = AiActionProposalStatus.applied;
      _history.add({
        'role': 'assistant',
        'content': 'Pengguna menyetujui dan menerapkan: ${proposal.summary}.',
      });
    }
    return result;
  }

  bool cancelProposal(String id) {
    final proposal = _proposals[id];
    if (proposal == null || proposal.status != AiActionProposalStatus.pending) {
      return false;
    }
    proposal.status = AiActionProposalStatus.cancelled;
    _history.add({
      'role': 'assistant',
      'content': 'Pengguna membatalkan draf: ${proposal.summary}.',
    });
    return true;
  }

  static const _mutatingTools = {
    'create_activity',
    'update_activity',
    'delete_activity',
    'set_priority',
    'generate_blueprint',
    'schedule_adaptive_goal',
  };
  static const _toolNames = {..._mutatingTools, 'list_activities'};

  bool _isLoopbackProvider(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host == 'localhost' ||
        host.endsWith('.localhost') ||
        host == '::1' ||
        RegExp(r'^127(?:\.\d{1,3}){3}$').hasMatch(host);
  }

  // ── Mode 1: BYOK Client-Side via Google Generative AI SDK ────────────────
  Future<String> _sendGeminiDirect(String userMessage, String geminiKey) async {
    var toolWasCalled = false;
    try {
      final systemPromptObj =
          _history.firstWhere(
                (m) => m['role'] == 'system',
                orElse: () => {'content': ''},
              )['content']
              as String;
      final directModelName = model.startsWith('gemini-')
          ? model
          : 'gemini-2.5-flash';
      final geminiModel = GenerativeModel(
        model: directModelName,
        apiKey: geminiKey,
        systemInstruction: Content.system(systemPromptObj),
        tools: convertOpenAiToolsToGemini(
          _tools.map((tool) => Map<String, dynamic>.from(tool)),
        ),
      );
      final priorMessages = _history.take(_history.length - 1);
      final chat = geminiModel.startChat(
        history: openAiMessagesToGeminiHistory(priorMessages),
      );
      var response = await chat
          .sendMessage(Content.text(userMessage))
          .timeout(requestTimeout);
      for (var loop = 0; loop < 5; loop++) {
        final calls = response.functionCalls.toList();
        if (calls.isEmpty) break;

        final results = <FunctionResponse>[];
        for (final call in calls) {
          toolWasCalled = true;
          final result = await _stageTool(
            call.name,
            Map<String, dynamic>.from(call.args),
          );
          results.add(
            FunctionResponse(call.name, Map<String, Object?>.from(result)),
          );
        }
        response = await chat
            .sendMessage(Content.functionResponses(results))
            .timeout(requestTimeout);
      }
      if (response.functionCalls.isNotEmpty) {
        throw StateError('Gemini exceeded the tool-call limit.');
      }
      final reply =
          response.text?.trim() ?? 'Halo, Aura di sini. Ada yang bisa dibantu?';

      _history.add({'role': 'assistant', 'content': reply});
      return reply;
    } catch (_) {
      if (toolWasCalled) {
        const reply =
            'Sambungan terputus setelah Aura meminta tindakan ke Focus Clock. Periksa jadwal sebelum mencoba lagi.';
        _history.add({'role': 'assistant', 'content': reply});
        return reply;
      }
      rethrow;
    }
  }

  // ── Mode 2: Server-Side Fallback via OpenRouter / Backend ─────────────────
  Future<String> _sendServerFallback(String userMessage) async {
    final serverUrl = await _secureStorage.getBackendServerUrl();
    final openRouterKey = await _secureStorage.getOpenRouterKey();

    // 1. Try local/custom server endpoint `/api/chat/secretary`
    try {
      final uri = Uri.parse('$serverUrl/api/chat/secretary');
      final resp = await _post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'messages': _history, 'userMessage': userMessage}),
      ).timeout(const Duration(seconds: 8));

      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final reply =
            (data['reply'] as String?)?.trim() ??
            'Siap, Aura sudah memproses jadwal Anda.';
        _history.add({'role': 'assistant', 'content': reply});
        return reply;
      }
    } catch (_) {
      // Server offline or not reached, try direct OpenRouter HTTP if available
    }

    // 2. Direct OpenRouter HTTP call
    return await _callOpenRouterDirect(openRouterKey);
  }

  Future<String> _callOpenRouterDirect(String? openRouterKey) async {
    const demoUrl = String.fromEnvironment(
      'DEMO_AI_URL',
      defaultValue: 'https://generativelanguage.googleapis.com/v1beta/openai',
    );
    const demoKey = String.fromEnvironment('DEMO_AI_KEY');
    const demoModel = String.fromEnvironment(
      'DEMO_AI_MODEL',
      defaultValue: 'gemini-2.5-flash',
    );

    final effectiveKey = (openRouterKey != null && openRouterKey.isNotEmpty)
        ? openRouterKey
        : (apiKey.isNotEmpty ? apiKey : demoKey);
    final effectiveUrl = (openRouterKey != null && openRouterKey.isNotEmpty)
        ? 'https://openrouter.ai/api/v1'
        : (apiKey.isNotEmpty ? baseUrl : demoUrl);
    final effectiveModel = model.trim().isNotEmpty ? model.trim() : demoModel;

    if (effectiveKey.isEmpty) {
      return 'Halo! Aura siap membantu. Silakan masukkan GEMINI_API_KEY Anda di Settings untuk mode BYOK, atau nyalakan Server Backend OpenRouter.';
    }

    return _callOpenAiCompatibleDirect(
      key: effectiveKey,
      url: effectiveUrl,
      modelName: effectiveModel,
    );
  }

  Future<String> _callOpenAiCompatibleDirect({
    required String key,
    required String url,
    required String modelName,
  }) async {
    // Agentic loop
    for (int loop = 0; loop < 5; loop++) {
      final response = await _callOpenAiFormatApi(url, key, modelName);
      final choice = response['choices'][0];
      final msg = choice['message'] as Map<String, dynamic>;
      final toolCalls = msg['tool_calls'] as List?;
      if (toolCalls == null || toolCalls.isEmpty) {
        final content = (msg['content'] as String?)?.trim() ?? '';
        if (_toolCallsUnsupported) {
          final envelope = _decodeTextOnlyResponse(content);
          if (envelope != null) {
            return _handleTextOnlyResponse(envelope);
          }
        }
        _history.add(msg);
        return content.isEmpty ? 'Aura siap mendampingi waktu Anda.' : content;
      }

      _history.add(msg);

      for (final tc in toolCalls) {
        final name = tc['function']['name'] as String;
        final args =
            jsonDecode(tc['function']['arguments'] as String)
                as Map<String, dynamic>;
        final result = await _stageTool(name, args);
        _history.add({
          'role': 'tool',
          'tool_call_id': tc['id'],
          'content': jsonEncode(result),
        });
      }
    }

    return 'Rencana belum selesai. Coba lanjutkan percakapan.';
  }

  Future<Map<String, dynamic>> _callOpenAiFormatApi(
    String url,
    String key,
    String modelName,
  ) async {
    final baseUri = Uri.parse(url);
    final uri = baseUri.path.endsWith('/chat/completions')
        ? baseUri
        : baseUri.replace(
            path:
                '${baseUri.path.replaceFirst(RegExp(r'/+$'), '')}/chat/completions',
          );
    final body = jsonEncode({
      'model': modelName,
      'messages': _history,
      if (!_toolCallsUnsupported) ...{'tools': _tools, 'tool_choice': 'auto'},
    });

    final resp = await _post(
      uri,
      headers: {
        'Content-Type': 'application/json',
        if (key.isNotEmpty) 'Authorization': 'Bearer $key',
        if (url.contains('openrouter'))
          'HTTP-Referer': 'https://focusclock.app',
      },
      body: body,
    );

    if (resp.statusCode != 200) {
      if (!_toolCallsUnsupported && _providerRejectedToolCalls(resp)) {
        _toolCallsUnsupported = true;
        _appendTextOnlyProviderGuidance();
        return _callOpenAiFormatApi(url, key, modelName);
      }
      throw Exception('API ${resp.statusCode}: ${resp.body}');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  bool _providerRejectedToolCalls(http.Response response) {
    if (response.statusCode != 400 &&
        response.statusCode != 404 &&
        response.statusCode != 422) {
      return false;
    }
    final message = response.body.toLowerCase();
    final referencesToolCalling =
        message.contains('tool') || message.contains('function call');
    final referencesUnsupported =
        message.contains('unsupported') ||
        message.contains('not support') ||
        message.contains('supports tool') ||
        message.contains('unavailable') ||
        message.contains('disabled') ||
        message.contains('invalid parameter');
    return referencesToolCalling && referencesUnsupported;
  }

  void _appendTextOnlyProviderGuidance() {
    const guidance = '''\n\nKEMAMPUAN PROVIDER SAAT INI:
Provider/model ini tidak mendukung tool calling. Balas setiap giliran dengan tepat satu objek JSON tanpa Markdown: {"reply":"balasan singkat","actions":[]}. actions boleh berisi beberapa objek aksi dari daftar yang didukung; jangan mengulang aksi yang sama. Nama dan argumen yang didukung:
- create_activity: title (teks), date (YYYY-MM-DD), start_hour (0-23); opsional start_minute (0-59), duration_minutes (menit, default 60), energy_type, description, focus_goal_link (judul tujuan persis), recurrence (none/daily/weekly). Wajib tanyakan tanggal dan jam jika belum disebutkan.
- update_activity: id (angka) wajib; opsional title, description, date, start_hour, start_minute, duration_minutes, focus_goal_link, recurrence. Gunakan id yang didapat dari list_activities.
- delete_activity: id (angka) wajib; gunakan id yang didapat dari list_activities.
- set_priority: id (angka) wajib; opsional importance (0/1), deadline (YYYY-MM-DD). Gunakan id yang didapat dari list_activities.
- generate_blueprint: date (YYYY-MM-DD) dan blocks wajib. Tiap block harus berisi title, energy_type, start_hour, start_minute, duration_minutes; description dan focus_goal_link opsional. Masukkan hanya kegiatan yang diminta pengguna. Jangan menambah rutinitas, makan, istirahat, olahraga, atau tidur default. Jika tujuan, rentang jam yang benar-benar tersedia, atau komitmen tetap belum jelas, tanyakan satu hal dan biarkan actions kosong.
- schedule_adaptive_goal: goal_title (teks), target_date (YYYY-MM-DD), daily_hours (0.5-4), start_time (HH:mm), days_per_week (5 atau 7) semuanya wajib dan harus berasal dari pengguna. Jangan memakai timestamp atau offset zona waktu.
Gunakan list_activities hanya untuk membaca jadwal; argumen date (YYYY-MM-DD) opsional. Jangan keluarkan aksi yang tidak ada di daftar ini. Jangan menebak tanggal, durasi, jam, atau komitmen. Jika informasi penting belum ada, tanyakan satu hal di reply dan biarkan actions kosong. Tindakan yang mengubah jadwal tetap draf yang harus disetujui pengguna; jangan mengaku sudah tersimpan.''';
    final systemIndex = _history.indexWhere(
      (message) => message['role'] == 'system',
    );
    if (systemIndex < 0) return;
    final current = _history[systemIndex]['content'];
    if (current is String && !current.contains('KEMAMPUAN PROVIDER SAAT INI')) {
      _history[systemIndex]['content'] = '$current$guidance';
    }
  }

  Map<String, dynamic>? _decodeTextOnlyResponse(String content) {
    final value = content.trim();
    if (value.isEmpty) return null;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map<String, dynamic> ||
          decoded['reply'] is! String ||
          decoded['actions'] is! List) {
        return null;
      }
      final actions = decoded['actions'] as List;
      if (actions.length > 8) return null;
      for (final action in actions) {
        if (action is! Map<String, dynamic> ||
            action['name'] is! String ||
            action['arguments'] is! Map<String, dynamic>) {
          return null;
        }
      }
      return decoded;
    } on FormatException {
      return null;
    }
  }

  Future<String> _handleTextOnlyResponse(Map<String, dynamic> envelope) async {
    final reply = (envelope['reply'] as String).trim();
    final actions = envelope['actions'] as List;
    final existingProposalIds = _proposals.keys.toSet();
    final readSummaries = <String>[];

    for (final rawAction in actions) {
      final action = rawAction as Map<String, dynamic>;
      final name = action['name'] as String;
      if (!_toolNames.contains(name)) {
        _discardNewProposals(existingProposalIds);
        return 'Aku belum bisa menjalankan aksi itu. Coba jelaskan lagi yang ingin kamu lihat atau ubah.';
      }

      final arguments = Map<String, dynamic>.from(
        action['arguments'] as Map<String, dynamic>,
      );
      final result = _mutatingTools.contains(name)
          ? await _stageTool(name, arguments)
          : await _executeTool(name, arguments);
      final error = result['error'];
      if (error != null) {
        _discardNewProposals(existingProposalIds);
        return 'Aku belum bisa menyiapkan draf: $error';
      }
      if (name == 'list_activities') {
        readSummaries.add(_formatActivityList(arguments, result));
      }
    }

    final response = [
      reply,
      ...readSummaries,
    ].where((part) => part.isNotEmpty).join('\n\n');
    _history.add({'role': 'assistant', 'content': response});
    return response;
  }

  String _formatActivityList(
    Map<String, dynamic> arguments,
    Map<String, dynamic> result,
  ) {
    final date = arguments['date'] as String? ?? _fmtDate(DateTime.now());
    final activities = result['activities'];
    if (activities is! List || activities.isEmpty) {
      return 'Jadwal $date masih kosong.';
    }
    final rows = activities.whereType<Map>().take(12).map((activity) {
      final start = activity['start'] as String? ?? '';
      final end = activity['end'] as String? ?? '';
      final title = activity['title'] as String? ?? 'Kegiatan';
      final range = start.isEmpty
          ? ''
          : '$start${end.isEmpty ? '' : '–$end'} · ';
      return '• $range$title';
    });
    return 'Jadwal $date:\n${rows.join('\n')}';
  }

  void _discardNewProposals(Set<String> existingProposalIds) {
    for (final id in _lastTurnProposalIds.toList()) {
      if (!existingProposalIds.contains(id)) _proposals.remove(id);
    }
    _lastTurnProposalIds.clear();
  }

  // ── Tool executor ─────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> _executeTool(
    String name,
    Map<String, dynamic> args,
  ) async {
    try {
      return switch (name) {
        'list_activities' => await _listActivities(args),
        'create_activity' => await _createActivity(args),
        'update_activity' => await _updateActivity(args),
        'delete_activity' => await _deleteActivity(args),
        'set_priority' => await _setPriority(args),
        'generate_blueprint' => await _generateBlueprint(args),
        'schedule_adaptive_goal' => await _scheduleAdaptiveGoal(args),
        _ => {'error': 'Unknown tool: $name'},
      };
    } catch (e) {
      return {'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> _listActivities(
    Map<String, dynamic> args,
  ) async {
    final dateStr = args['date'] as String?;
    final date = dateStr != null ? DateTime.parse(dateStr) : DateTime.now();
    final activities = await _activityRepo.getByDate(dateOnly(date));
    return {
      'activities': activities
          .map(
            (a) => {
              'id': a.id,
              'title': a.title,
              'date': _fmtDate(a.date),
              'start': _fmtTime(a.ampmHalf, a.startMinute),
              'end': _fmtTime(a.ampmHalf, a.endMinute),
              'description': a.description,
              'energy_type': EnergyCategory.fromKey(
                a.iconKey,
              )?.key.replaceFirst('energy:', ''),
              'focus_goal_link': a.focusGoalLink,
              'recurrence': a.recurrence,
            },
          )
          .toList(),
    };
  }

  Future<int> _createSpan({
    required String title,
    required DateTime date,
    required int startHour,
    required int startMin,
    required int durationMinutes,
    String description = '',
    String focusGoalLink = '',
    String recurrence = 'none',
    DateTime? recurrenceEndDate,
    int colorValue = 0xFFFFD700,
    String? iconKey,
  }) async {
    final startDt = DateTime(
      date.year,
      date.month,
      date.day,
      startHour,
      startMin,
    );
    final endDt = startDt.add(Duration(minutes: durationMinutes));
    final segments = splitSpan(startDt, endDt);
    final groupId = segments.length > 1 ? const Uuid().v4() : null;

    for (final s in segments) {
      final conflicts = await _activityRepo.getConflicting(
        s.date,
        s.half,
        s.start,
        s.end,
      );
      if (conflicts.isNotEmpty) {
        final c = conflicts.first;
        final cStart = _fmtTime(c.ampmHalf, c.startMinute);
        final cEnd = _fmtTime(c.ampmHalf, c.endMinute);
        throw Exception(
          'Waktu bentrok dengan "${c.title}" ($cStart\u2013$cEnd).',
        );
      }
    }

    final acts = _buildSpanActivities(
      title: title,
      segments: segments,
      groupId: groupId,
      description: description,
      focusGoalLink: focusGoalLink,
      recurrence: recurrence,
      recurrenceEndDate: recurrenceEndDate,
      colorValue: colorValue,
      iconKey: iconKey,
    );
    if (acts.length == 1) return _activityRepo.upsert(acts.first);
    await _activityRepo.replaceSpan(
      original: Activity()..title = title,
      segments: acts,
    );
    return acts.first.id;
  }

  List<Activity> _buildSpanActivities({
    required String title,
    required List<SpanSegment> segments,
    required String? groupId,
    required String description,
    required String focusGoalLink,
    required String recurrence,
    required DateTime? recurrenceEndDate,
    required int colorValue,
    String? iconKey,
  }) {
    final now = DateTime.now();
    return [
      for (final segment in segments)
        Activity()
          ..title = title
          ..startMinute = segment.start
          ..endMinute = segment.end
          ..ampmHalf = segment.half
          ..date = segment.date
          ..groupId = groupId
          ..description = description
          ..focusGoalLink = focusGoalLink
          ..recurrence = recurrence
          ..recurrenceEndDate = recurrenceEndDate
          ..iconKey = iconKey
          ..colorValue = colorValue
          ..createdAt = now
          ..updatedAt = now,
    ];
  }

  Future<Map<String, dynamic>> _createActivity(
    Map<String, dynamic> args,
  ) async {
    final title = args['title'] as String;
    final dateStr = args['date'] as String;
    final startHour = (args['start_hour'] as num).toInt();
    final startMin = (args['start_minute'] as num?)?.toInt() ?? 0;
    final duration = (args['duration_minutes'] as num?)?.toInt() ?? 60;
    final description = args['description'] as String? ?? '';
    final requestedGoalLink = args['focus_goal_link'] as String? ?? '';
    final focusGoalLink = requestedGoalLink == focusGoal ? focusGoal : '';
    final recurrence = args['recurrence'] as String? ?? 'none';
    final energyType = args['energy_type'] as String?;
    final energyCategory = energyType == null
        ? null
        : EnergyCategory.fromKey('energy:$energyType');

    final id = await _createSpan(
      title: title,
      date: DateTime.parse(dateStr),
      startHour: startHour,
      startMin: startMin,
      durationMinutes: duration,
      description: description,
      focusGoalLink: focusGoalLink,
      recurrence: recurrence,
      colorValue: energyCategory?.color.toARGB32() ?? 0xFFFFD700,
      iconKey: energyCategory?.key,
    );
    return {'success': true, 'id': id, 'title': title};
  }

  Future<Map<String, dynamic>> _updateActivity(
    Map<String, dynamic> args,
  ) async {
    final id = (args['id'] as num).toInt();
    final existing = await _activityRepo.get(id);
    if (existing == null) return {'error': 'Activity $id not found'};

    if (args['title'] != null) existing.title = args['title'] as String;
    if (args['description'] != null) {
      existing.description = args['description'] as String;
    }
    if (args['focus_goal_link'] is String) {
      final requestedGoalLink = args['focus_goal_link'] as String;
      existing.focusGoalLink = requestedGoalLink == focusGoal ? focusGoal : '';
    }
    if (args['recurrence'] != null) {
      existing.recurrence = args['recurrence'] as String;
    }
    if (args['date'] != null) {
      existing.date = dateOnly(DateTime.parse(args['date'] as String));
    }

    final timeChanged =
        args['start_hour'] != null ||
        args['start_minute'] != null ||
        args['duration_minutes'] != null;
    if (!timeChanged) {
      await _activityRepo.upsert(existing);
      return {'success': true, 'id': id};
    }

    final h = args['start_hour'] != null
        ? (args['start_hour'] as num).toInt()
        : (existing.ampmHalf == AmPmHalf.pm ? 12 : 0) +
              existing.startMinute ~/ 60;
    final m = args['start_minute'] != null
        ? (args['start_minute'] as num).toInt()
        : existing.startMinute % 60;

    int dur;
    if (args['duration_minutes'] != null) {
      dur = (args['duration_minutes'] as num).toInt();
    } else if (existing.groupId != null) {
      final group = await _activityRepo.getGroup(existing.groupId!);
      dur = group.fold(0, (s, g) => s + g.endMinute - g.startMinute);
    } else {
      dur = existing.endMinute - existing.startMinute;
    }

    final startDt = DateTime(
      existing.date.year,
      existing.date.month,
      existing.date.day,
      h,
      m,
    );
    final segments = splitSpan(startDt, startDt.add(Duration(minutes: dur)));
    final groupId = segments.length > 1
        ? (existing.groupId ?? const Uuid().v4())
        : null;

    for (final s in segments) {
      final conflicts = await _activityRepo.getConflicting(
        s.date,
        s.half,
        s.start,
        s.end,
        excludeId: id,
      );
      if (conflicts.isNotEmpty) {
        final c = conflicts.first;
        final cStart = _fmtTime(c.ampmHalf, c.startMinute);
        final cEnd = _fmtTime(c.ampmHalf, c.endMinute);
        throw Exception(
          'Waktu bentrok dengan "${c.title}" ($cStart\u2013$cEnd).',
        );
      }
    }

    final now = DateTime.now();
    await _activityRepo.replaceSpan(
      original: existing,
      segments: [
        for (final s in segments)
          Activity()
            ..title = existing.title
            ..presetId = existing.presetId
            ..iconKey = existing.iconKey
            ..startMinute = s.start
            ..endMinute = s.end
            ..ampmHalf = s.half
            ..date = s.date
            ..groupId = groupId
            ..description = existing.description
            ..focusGoalLink = existing.focusGoalLink
            ..recurrence = existing.recurrence
            ..colorValue = existing.colorValue
            ..importance = existing.importance
            ..deadline = existing.deadline
            ..createdAt = existing.createdAt
            ..updatedAt = now,
      ],
    );
    return {'success': true, 'id': id};
  }

  Future<Map<String, dynamic>> _deleteActivity(
    Map<String, dynamic> args,
  ) async {
    final id = (args['id'] as num).toInt();
    final ok = await _activityRepo.delete(id);
    return {'success': ok, 'id': id};
  }

  Future<Map<String, dynamic>> _setPriority(Map<String, dynamic> args) async {
    final id = (args['id'] as num).toInt();
    final existing = await _activityRepo.get(id);
    if (existing == null) return {'error': 'Activity $id not found'};

    if (args['importance'] != null) {
      await _activityRepo.setImportance(
        existing,
        (args['importance'] as num).toInt(),
      );
    }
    if (args.containsKey('deadline')) {
      final dl = args['deadline'] as String?;
      await _activityRepo.setDeadline(
        existing,
        dl != null ? DateTime.parse(dl) : null,
      );
    }
    return {'success': true, 'id': id};
  }

  Future<Map<String, dynamic>> _generateBlueprint(
    Map<String, dynamic> args,
  ) async {
    final inputError = _blueprintDraftError(args);
    if (inputError != null) return {'error': inputError};
    final dateStr = args['date'] as String;
    final date = DateTime.parse(dateStr);
    final rawBlocks = args['blocks'] as List;
    final planned = <Activity>[];
    for (final rawBlock in rawBlocks) {
      final block = Map<String, dynamic>.from(rawBlock as Map);
      final title = (block['title'] as String).trim();
      final startHour = (block['start_hour'] as num).toInt();
      final startMin = (block['start_minute'] as num).toInt();
      final durationMinutes = (block['duration_minutes'] as num).toInt();
      final energyType = block['energy_type'] as String;
      final category = EnergyCategory.fromKey('energy:$energyType')!;
      final description = block['description'] as String? ?? '';
      final requestedGoalLink = block['focus_goal_link'] as String? ?? '';
      final focusGoalLink = requestedGoalLink == focusGoal ? focusGoal : '';
      final start = DateTime(
        date.year,
        date.month,
        date.day,
        startHour,
        startMin,
      );
      final segments = splitSpan(
        start,
        start.add(Duration(minutes: durationMinutes)),
      );
      final groupId = segments.length > 1 ? const Uuid().v4() : null;
      final activities = _buildSpanActivities(
        title: title,
        segments: segments,
        groupId: groupId,
        description: description,
        focusGoalLink: focusGoalLink,
        recurrence: 'none',
        recurrenceEndDate: null,
        colorValue: category.color.toARGB32(),
        iconKey: category.key,
      );
      for (final activity in activities) {
        final conflicts = await _activityRepo.getConflicting(
          activity.date,
          activity.ampmHalf,
          activity.startMinute,
          activity.endMinute,
        );
        if (conflicts.isNotEmpty) {
          final conflict = conflicts.first;
          final conflictStart = _fmtTime(
            conflict.ampmHalf,
            conflict.startMinute,
          );
          final conflictEnd = _fmtTime(conflict.ampmHalf, conflict.endMinute);
          throw Exception(
            'Waktu blueprint "$title" bentrok dengan "${conflict.title}" '
            '($conflictStart–$conflictEnd). Tidak ada blok yang disimpan.',
          );
        }
        for (final prior in planned) {
          if (prior.date == activity.date &&
              prior.ampmHalf == activity.ampmHalf &&
              rangesOverlap(
                prior.startMinute,
                prior.endMinute,
                activity.startMinute,
                activity.endMinute,
              )) {
            throw Exception(
              'Blok blueprint "$title" bertabrakan dengan '
              '"${prior.title}". Tidak ada blok yang disimpan.',
            );
          }
        }
        planned.add(activity);
      }
    }

    final created = await _activityRepo.insertAll(planned);

    return {
      'success': true,
      'blocks_created': rawBlocks.length,
      'segments_created': created.length,
      'message': 'Draf rencana untuk $dateStr berhasil diterapkan.',
    };
  }

  Future<Map<String, dynamic>> _scheduleAdaptiveGoal(
    Map<String, dynamic> args,
  ) async {
    final rawGoalTitle = args['goal_title'];
    final goalTitle = rawGoalTitle is String ? rawGoalTitle.trim() : '';
    final rawTargetDate = args['target_date'];
    final targetDateStr = rawTargetDate is String ? rawTargetDate : '';
    final dailyHoursValue = args['daily_hours'];
    final rawStartTime = args['start_time'];
    final timeMatch = rawStartTime is String
        ? RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch(rawStartTime)
        : null;
    final rawDaysPerWeek = args['days_per_week'];
    final daysPerWeek = rawDaysPerWeek is num ? rawDaysPerWeek.toInt() : null;

    if (goalTitle.isEmpty) return {'error': 'Goal title is required.'};
    if (dailyHoursValue is! num) {
      return {'error': 'Tell me how many hours to practice per session.'};
    }
    final dailyHours = dailyHoursValue.toDouble();
    if (!dailyHours.isFinite || dailyHours < 0.5 || dailyHours > 4) {
      return {'error': 'Practice duration must be between 0.5 and 4 hours.'};
    }
    if (timeMatch == null) {
      return {
        'error': 'Jam mulai harus memakai format 24 jam HH:mm, misalnya 16:30.',
      };
    }
    final startHour = int.parse(timeMatch.group(1)!);
    final startMinute = int.parse(timeMatch.group(2)!);
    if (daysPerWeek != 5 && daysPerWeek != 7) {
      return {
        'error':
            'Choose 5 weekdays or 7 days; other patterns are not supported yet.',
      };
    }
    final targetDateMatch = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})$',
    ).firstMatch(targetDateStr);
    if (targetDateMatch == null) {
      return {'error': 'Give me a valid target date in YYYY-MM-DD format.'};
    }
    final year = int.parse(targetDateMatch.group(1)!);
    final month = int.parse(targetDateMatch.group(2)!);
    final day = int.parse(targetDateMatch.group(3)!);
    final targetDate = DateTime(year, month, day);
    if (targetDate.year != year ||
        targetDate.month != month ||
        targetDate.day != day) {
      return {'error': 'Give me a valid target date in YYYY-MM-DD format.'};
    }
    final today = DateTime.now();
    final localTargetDate = dateOnly(targetDate);
    if (!localTargetDate.isAfter(dateOnly(today))) {
      return {'error': 'Target date must be in the future.'};
    }

    final durationMins = (dailyHours * 60).round();
    if (startHour * 60 + startMinute + durationMins > 24 * 60) {
      return {
        'error':
            'Sesi latihan harus selesai sebelum tengah malam. Pilih jam mulai lebih awal atau durasi lebih singkat.',
      };
    }

    final practiceDates = GoalSchedulePlanner.practiceDates(
      now: today,
      targetDate: localTargetDate,
      daysPerWeek: daysPerWeek!,
      startHour: startHour,
      startMinuteOfHour: startMinute,
    );
    if (practiceDates.isEmpty) {
      return {'error': 'No practice day falls before the target date.'};
    }
    final totalTargetHours = practiceDates.length * dailyHours;
    final conflict = await GoalSchedulePlanner.firstConflict(
      repository: _activityRepo,
      dates: practiceDates,
      startHour: startHour,
      startMinuteOfHour: startMinute,
      durationMinutes: durationMins,
    );
    if (conflict != null) {
      return {
        'error':
            'Jadwal belum dibuat: waktu itu bentrok dengan '
            '"${conflict.activity.title}" pada ${_fmtDate(conflict.date)}. '
            'Pilih rentang waktu lain atau ubah hari latihan.',
      };
    }

    final primaryId = await _createSpan(
      title: 'Latihan $goalTitle',
      date: practiceDates.first,
      startHour: startHour,
      startMin: startMinute,
      durationMinutes: durationMins,
      description:
          'Latihan untuk $goalTitle. Total rencana $totalTargetHours jam sebelum ${_fmtDate(localTargetDate)}.',
      recurrence: daysPerWeek == 7 ? 'daily' : 'weekday',
      recurrenceEndDate: practiceDates.last,
      focusGoalLink: goalTitle == focusGoal ? focusGoal : '',
      colorValue: 0xFF4A9EFF,
    );

    return {
      'success': true,
      'goal_title': goalTitle,
      'target_date': _fmtDate(localTargetDate),
      'practice_days': practiceDates.length,
      'total_hours_planned': totalTargetHours,
      'daily_hours': dailyHours,
      'primary_activity_id': primaryId,
      'message':
          'Latihan $goalTitle berulang sampai ${_fmtDate(practiceDates.last)}. Total ${practiceDates.length} sesi sebelum tanggal target.',
    };
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _fmtTime(AmPmHalf half, int relMin) {
    final h = (half == AmPmHalf.pm ? 12 : 0) + relMin ~/ 60;
    final m = relMin % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  }

  void reset() {
    _history.clear();
    _proposals.clear();
    _lastTurnProposalIds.clear();
    _initialized = false;
    _pendingRetry = null;
  }
}
