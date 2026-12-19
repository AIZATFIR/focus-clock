import 'dart:convert';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:focus_clock/data/repositories/activity_repository.dart';
import 'package:focus_clock/data/repositories/preset_repository.dart';
import 'package:focus_clock/core/time_math.dart';
import 'package:focus_clock/models/activity.dart';
import 'package:focus_clock/services/ai_service.dart';
import 'package:focus_clock/services/gemini_tool_adapter.dart';
import 'package:focus_clock/services/goal_schedule_planner.dart';
import 'package:focus_clock/services/notification_service.dart';
import 'package:focus_clock/services/secure_storage_service.dart';

class _FakeAiStorage implements AiServiceStorage {
  _FakeAiStorage({String? apiKey = 'sk-user-key'}) : _apiKey = apiKey;

  String? _apiKey;

  @override
  Future<String?> getGeminiApiKey() async => _apiKey;

  @override
  Future<void> setGeminiApiKey(String? key) async {
    _apiKey = key;
  }

  @override
  Future<String?> getOpenRouterKey() async => null;

  @override
  Future<String> getBackendServerUrl() async => 'https://backend.example';
}

void main() {
  test('migrates a legacy API key into secure storage', () async {
    final storage = _FakeAiStorage(apiKey: null);

    final key = await migrateLegacyApiKeyToSecureStorage(
      storage: storage,
      legacyApiKey: '  sk-legacy  ',
    );

    expect(key, 'sk-legacy');
    expect(await storage.getGeminiApiKey(), 'sk-legacy');
  });

  test('keeps an existing secure API key during legacy migration', () async {
    final storage = _FakeAiStorage(apiKey: 'sk-secure');

    final key = await migrateLegacyApiKeyToSecureStorage(
      storage: storage,
      legacyApiKey: 'sk-legacy',
    );

    expect(key, 'sk-secure');
    expect(await storage.getGeminiApiKey(), 'sk-secure');
  });

  test('ends a stalled provider request with a timeout', () async {
    final service = AiService(
      baseUrl: 'https://provider.example/v1',
      apiKey: 'sk-user-key',
      model: 'provider-model',
      activityRepo: ActivityRepository(null, NotificationService()),
      presetRepo: PresetRepository(null),
      secureStorage: _FakeAiStorage(),
      requestTimeout: const Duration(milliseconds: 10),
      httpClient: MockClient((_) => Completer<http.Response>().future),
    );

    await expectLater(
      service.send('Help me focus'),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('sends a configured non-Gemini key directly to its provider', () async {
    final requests = <http.Request>[];
    final service = AiService(
      baseUrl: 'https://provider.example/v1',
      apiKey: 'sk-user-key',
      model: 'provider-model',
      activityRepo: ActivityRepository(null, NotificationService()),
      presetRepo: PresetRepository(null),
      secureStorage: _FakeAiStorage(),
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'role': 'assistant', 'content': 'Got it.'},
              },
            ],
          }),
          200,
        );
      }),
    );

    expect(await service.send('I want to win LKS'), 'Got it.');
    expect(requests, hasLength(1));
    expect(
      requests.single.url,
      Uri.parse('https://provider.example/v1/chat/completions'),
    );
    expect(requests.single.headers['authorization'], 'Bearer sk-user-key');
    expect(jsonDecode(requests.single.body)['model'], 'provider-model');
    expect(service.activeMode, AiExecutionMode.byokOpenAiCompatibleDirect);
  });

  test(
    'keeps backend routing when no direct provider key is configured',
    () async {
      final requests = <http.Request>[];
      final service = AiService(
        baseUrl: 'https://provider.example/v1',
        apiKey: '',
        model: 'provider-model',
        activityRepo: ActivityRepository(null, NotificationService()),
        presetRepo: PresetRepository(null),
        secureStorage: _FakeAiStorage(apiKey: null),
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({'reply': 'Backend reply.'}), 200);
        }),
      );

      expect(await service.send('Help me plan today'), 'Backend reply.');
      expect(requests, hasLength(1));
      expect(
        requests.single.url,
        Uri.parse('https://backend.example/api/chat/secretary'),
      );
      expect(service.activeMode, AiExecutionMode.serverOpenRouter);
    },
  );

  test('connects to a loopback provider without an API key', () async {
    final requests = <http.Request>[];
    final service = AiService(
      baseUrl: 'http://localhost:11434/v1',
      apiKey: '',
      model: 'llama3.2:latest',
      activityRepo: ActivityRepository(null, NotificationService()),
      presetRepo: PresetRepository(null),
      secureStorage: _FakeAiStorage(apiKey: null),
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'role': 'assistant', 'content': 'Local reply.'},
              },
            ],
          }),
          200,
        );
      }),
    );

    expect(await service.send('Help me focus'), 'Local reply.');
    expect(
      requests.single.url,
      Uri.parse('http://localhost:11434/v1/chat/completions'),
    );
    expect(requests.single.headers, isNot(contains('authorization')));
    expect(service.activeMode, AiExecutionMode.byokOpenAiCompatibleDirect);
  });

  test(
    'supports several staged actions when provider has no tool calling',
    () async {
      var requestCount = 0;
      final repository = ActivityRepository(null, NotificationService());
      final service = AiService(
        baseUrl: 'https://provider.example/v1',
        apiKey: 'sk-user-key',
        model: 'provider-model',
        activityRepo: repository,
        presetRepo: PresetRepository(null),
        secureStorage: _FakeAiStorage(),
        httpClient: MockClient((_) async {
          requestCount++;
          if (requestCount == 1) {
            return http.Response(
              '{"error":{"message":"tool calling is not supported"}}',
              400,
            );
          }
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'role': 'assistant',
                    'content': jsonEncode({
                      'reply': 'Aku siapkan dua kegiatan.',
                      'actions': [
                        {
                          'name': 'create_activity',
                          'arguments': {
                            'title': 'Latihan UI',
                            'date': '2026-12-20',
                            'start_hour': 9,
                          },
                        },
                        {
                          'name': 'create_activity',
                          'arguments': {
                            'title': 'Review kode',
                            'date': '2026-12-20',
                            'start_hour': 11,
                          },
                        },
                      ],
                    }),
                  },
                },
              ],
            }),
            200,
          );
        }),
      );

      final reply = await service.send('Bantu jadwalkan dua kegiatan besok.');

      expect(reply, contains('Draf tindakan siap ditinjau'));
      expect(service.lastTurnProposals, hasLength(2));
      expect(
        service.lastTurnProposals.map(
          (proposal) => proposal.arguments['title'],
        ),
        containsAll(['Latihan UI', 'Review kode']),
      );
      expect(await repository.getByDate(DateTime(2026, 12, 20)), isEmpty);
    },
  );

  test(
    'executes read-only schedule lookup without provider tool calling',
    () async {
      final repository = ActivityRepository(null, NotificationService());
      final date = DateTime(2026, 12, 20);
      await repository.upsert(
        Activity()
          ..title = 'Latihan LKS'
          ..startMinute = 9 * 60
          ..endMinute = 10 * 60
          ..ampmHalf = AmPmHalf.am
          ..date = date
          ..colorValue = 0xFFC7A86B
          ..createdAt = date
          ..updatedAt = date,
      );
      var requestCount = 0;
      final service = AiService(
        baseUrl: 'https://provider.example/v1',
        apiKey: 'sk-user-key',
        model: 'provider-model',
        activityRepo: repository,
        presetRepo: PresetRepository(null),
        secureStorage: _FakeAiStorage(),
        httpClient: MockClient((_) async {
          requestCount++;
          if (requestCount == 1) {
            return http.Response(
              '{"error":{"message":"tool calling is not supported"}}',
              400,
            );
          }
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'role': 'assistant',
                    'content': jsonEncode({
                      'reply': 'Aku cek jadwalmu.',
                      'actions': [
                        {
                          'name': 'list_activities',
                          'arguments': {'date': '2026-12-20'},
                        },
                      ],
                    }),
                  },
                },
              ],
            }),
            200,
          );
        }),
      );

      final reply = await service.send('Ada apa di jadwal 20 Desember?');

      expect(reply, contains('Latihan LKS'));
      expect(reply, contains('09:00'));
      expect(service.pendingProposals, isEmpty);
    },
  );

  test(
    'reports rejected text-only actions instead of implying success',
    () async {
      var requestCount = 0;
      final service = AiService(
        baseUrl: 'https://provider.example/v1',
        apiKey: 'sk-user-key',
        model: 'provider-model',
        activityRepo: ActivityRepository(null, NotificationService()),
        presetRepo: PresetRepository(null),
        secureStorage: _FakeAiStorage(),
        httpClient: MockClient((_) async {
          requestCount++;
          if (requestCount == 1) {
            return http.Response(
              '{"error":{"message":"tool calling is not supported"}}',
              400,
            );
          }
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'role': 'assistant',
                    'content': jsonEncode({
                      'reply': 'Rencana berhasil dibuat.',
                      'actions': [
                        {
                          'name': 'generate_blueprint',
                          'arguments': {'date': '2026-12-20', 'blocks': []},
                        },
                      ],
                    }),
                  },
                },
              ],
            }),
            200,
          );
        }),
      );

      final reply = await service.send('Buat rencana untuk besok.');

      expect(reply, contains('belum bisa menyiapkan'));
      expect(reply, contains('rentang jam yang benar-benar tersedia'));
      expect(service.pendingProposals, isEmpty);
    },
  );

  test('requires approval before creating a goal-linked activity', () async {
    final repository = ActivityRepository(null, NotificationService());
    var requestCount = 0;
    final service = AiService(
      baseUrl: 'https://provider.example/v1',
      apiKey: 'sk-user-key',
      model: 'provider-model',
      focusGoal: 'Menang LKS nasional',
      activityRepo: repository,
      presetRepo: PresetRepository(null),
      secureStorage: _FakeAiStorage(),
      httpClient: MockClient((request) async {
        requestCount++;
        if (requestCount == 1) {
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'role': 'assistant',
                    'tool_calls': [
                      {
                        'id': 'call-create',
                        'type': 'function',
                        'function': {
                          'name': 'create_activity',
                          'arguments': jsonEncode({
                            'title': 'Latihan LKS',
                            'date': '2026-11-12',
                            'start_hour': 10,
                            'duration_minutes': 60,
                            'focus_goal_link': 'Menang LKS nasional',
                          }),
                        },
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'role': 'assistant',
                  'content': 'Sudah dijadwalkan.',
                },
              },
            ],
          }),
          200,
        );
      }),
    );

    final reply = await service.send('Jadwalkan latihan LKS besok');
    expect(reply, contains('Draf tindakan siap ditinjau'));
    expect(reply, isNot(contains('Sudah dijadwalkan')));
    final proposal = service.pendingProposals.single;
    expect(proposal.toolName, 'create_activity');
    expect(proposal.summary, contains('Latihan LKS'));
    expect(await repository.getByDate(DateTime(2026, 11, 12)), isEmpty);

    expect(
      await service.confirmProposal(proposal.id),
      containsPair('success', true),
    );
    expect(proposal.status, AiActionProposalStatus.applied);
    expect(
      await service.confirmProposal(proposal.id),
      containsPair('error', isA<String>()),
    );
    final activities = await repository.getByDate(DateTime(2026, 11, 12));
    expect(activities, hasLength(1));
    expect(activities.single.focusGoalLink, 'Menang LKS nasional');
  });

  test(
    'does not partially apply a blueprint when a later block conflicts',
    () async {
      final repository = ActivityRepository(null, NotificationService());
      final occupied = Activity()
        ..title = 'Class'
        ..startMinute = 7 * 60
        ..endMinute = 8 * 60
        ..ampmHalf = AmPmHalf.am
        ..date = DateTime(2026, 12, 20)
        ..colorValue = 0xFF000000
        ..createdAt = DateTime(2026, 12, 19)
        ..updatedAt = DateTime(2026, 12, 19);
      await repository.upsert(occupied);

      var requestCount = 0;
      final service = AiService(
        baseUrl: 'https://provider.example/v1',
        apiKey: 'sk-user-key',
        model: 'provider-model',
        activityRepo: repository,
        presetRepo: PresetRepository(null),
        secureStorage: _FakeAiStorage(),
        httpClient: MockClient((request) async {
          requestCount++;
          if (requestCount == 1) {
            return http.Response(
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'role': 'assistant',
                      'tool_calls': [
                        {
                          'id': 'call-blueprint',
                          'type': 'function',
                          'function': {
                            'name': 'generate_blueprint',
                            'arguments': jsonEncode({
                              'date': '2026-12-20',
                              'blocks': [
                                {
                                  'title': 'Review materi',
                                  'energy_type': 'deep_work',
                                  'start_hour': 8,
                                  'start_minute': 0,
                                  'duration_minutes': 60,
                                },
                                {
                                  'title': 'Latihan LKS',
                                  'energy_type': 'deep_work',
                                  'start_hour': 7,
                                  'start_minute': 0,
                                  'duration_minutes': 60,
                                },
                              ],
                            }),
                          },
                        },
                      ],
                    },
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'role': 'assistant', 'content': 'Tinjau draf.'},
                },
              ],
            }),
            200,
          );
        }),
      );

      await service.send('Buat blueprint untuk besok.');
      final proposal = service.pendingProposals.single;
      expect(proposal.toolName, 'generate_blueprint');
      await service.confirmProposal(proposal.id);

      final activities = await repository.getByDate(DateTime(2026, 12, 20));
      expect(activities, hasLength(1));
      expect(activities.single.title, 'Class');
    },
  );

  test('adaptive goal schedule stays a draft until user confirmation', () async {
    final repository = ActivityRepository(null, NotificationService());
    var requestCount = 0;
    final targetDate = dateOnly(DateTime.now()).add(const Duration(days: 40));
    final targetDateString =
        '${targetDate.year}-${targetDate.month.toString().padLeft(2, '0')}-${targetDate.day.toString().padLeft(2, '0')}';
    Map<String, dynamic>? firstRequestBody;
    final service = AiService(
      baseUrl: 'https://provider.example/v1',
      apiKey: 'sk-user-key',
      model: 'provider-model',
      focusGoal: 'Menang LKS nasional',
      activityRepo: repository,
      presetRepo: PresetRepository(null),
      secureStorage: _FakeAiStorage(),
      httpClient: MockClient((request) async {
        requestCount++;
        if (requestCount == 1) {
          firstRequestBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'role': 'assistant',
                    'tool_calls': [
                      {
                        'id': 'call-plan',
                        'type': 'function',
                        'function': {
                          'name': 'schedule_adaptive_goal',
                          'arguments': jsonEncode({
                            'goal_title': 'Menang LKS nasional',
                            'target_date': targetDateString,
                            'daily_hours': 1,
                            'start_time': '16:30',
                            'days_per_week': 5,
                          }),
                        },
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'role': 'assistant',
                  'content': 'Tinjau dulu drafnya.',
                },
              },
            ],
          }),
          200,
        );
      }),
    );

    await service.send('Buatkan jadwal latihan untuk LKS.');
    final proposal = service.pendingProposals.single;
    expect(proposal.toolName, 'schedule_adaptive_goal');
    expect(proposal.summary, contains('Menang LKS nasional'));
    expect(proposal.summary, contains('16:30'));
    final tools = firstRequestBody!['tools'] as List<dynamic>;
    final scheduleTool = tools.cast<Map<String, dynamic>>().singleWhere(
      (tool) =>
          (tool['function'] as Map<String, dynamic>)['name'] ==
          'schedule_adaptive_goal',
    );
    final function = scheduleTool['function'] as Map<String, dynamic>;
    final parameters = function['parameters'] as Map<String, dynamic>;
    final properties = parameters['properties'] as Map<String, dynamic>;
    expect(properties['start_time'], isNotNull);
    final firstPracticeDate = GoalSchedulePlanner.practiceDates(
      now: DateTime.now(),
      targetDate: targetDate,
      daysPerWeek: 5,
      startHour: 16,
      startMinuteOfHour: 30,
    ).first;
    expect(await repository.getByDate(firstPracticeDate), isEmpty);

    await service.confirmProposal(proposal.id);
    final activities = await repository.getByDate(firstPracticeDate);
    expect(activities, hasLength(1));
    expect(activities.single.recurrence, 'weekday');
    expect(activities.single.ampmHalf, AmPmHalf.pm);
    expect(activities.single.startMinute, 270);
  });

  test(
    'keeps a draft visible if the provider fails after proposing it',
    () async {
      final repository = ActivityRepository(null, NotificationService());
      var requestCount = 0;
      final service = AiService(
        baseUrl: 'https://provider.example/v1',
        apiKey: 'sk-user-key',
        model: 'provider-model',
        activityRepo: repository,
        presetRepo: PresetRepository(null),
        secureStorage: _FakeAiStorage(),
        httpClient: MockClient((request) async {
          requestCount++;
          if (requestCount > 1) return http.Response('provider down', 503);
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'role': 'assistant',
                    'tool_calls': [
                      {
                        'id': 'call-create',
                        'type': 'function',
                        'function': {
                          'name': 'create_activity',
                          'arguments': jsonEncode({
                            'title': 'Latihan LKS',
                            'date': '2026-11-13',
                            'start_hour': 10,
                          }),
                        },
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }),
      );

      final reply = await service.send('Tolong jadwalkan latihan LKS.');

      expect(reply, contains('Draf tindakan siap ditinjau'));
      expect(service.lastTurnProposals, hasLength(1));
      expect(await repository.getByDate(DateTime(2026, 11, 13)), isEmpty);
    },
  );

  test('rejects malformed and overnight recurring goal times', () async {
    Future<void> expectRejectedTime(
      String startTime,
      String expectedError,
    ) async {
      final repository = ActivityRepository(null, NotificationService());
      final targetDate = DateTime.now().add(const Duration(days: 8));
      final targetDateString =
          '${targetDate.year}-${targetDate.month.toString().padLeft(2, '0')}-${targetDate.day.toString().padLeft(2, '0')}';
      var requestCount = 0;
      final service = AiService(
        baseUrl: 'https://provider.example/v1',
        apiKey: 'sk-user-key',
        model: 'provider-model',
        activityRepo: repository,
        presetRepo: PresetRepository(null),
        secureStorage: _FakeAiStorage(),
        httpClient: MockClient((_) async {
          requestCount++;
          if (requestCount == 1) {
            return http.Response(
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'role': 'assistant',
                      'tool_calls': [
                        {
                          'id': 'call-late-plan',
                          'type': 'function',
                          'function': {
                            'name': 'schedule_adaptive_goal',
                            'arguments': jsonEncode({
                              'goal_title': 'Menang LKS nasional',
                              'target_date': targetDateString,
                              'daily_hours': 1,
                              'start_time': startTime,
                              'days_per_week': 5,
                            }),
                          },
                        },
                      ],
                    },
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'role': 'assistant', 'content': 'Tinjau draf.'},
                },
              ],
            }),
            200,
          );
        }),
      );

      await service.send('Buat jadwal latihan');
      final proposal = service.pendingProposals.single;
      final result = await service.confirmProposal(proposal.id);

      expect(result['error'], contains(expectedError));
      expect(proposal.status, AiActionProposalStatus.failed);
      expect(await repository.getByDate(dateOnly(DateTime.now())), isEmpty);
    }

    await expectRejectedTime('25:99', 'HH:mm');
    await expectRejectedTime('23:30', 'sebelum tengah malam');
  });

  test('converts earlier plain chat turns into Gemini roles', () {
    final history = openAiMessagesToGeminiHistory([
      {'role': 'system', 'content': 'system prompt'},
      {'role': 'user', 'content': 'I want to win the national LKS'},
      {'role': 'assistant', 'content': 'When is the competition?'},
    ]);

    expect(history.map((message) => message.toJson()).toList(), [
      {
        'role': 'user',
        'parts': [
          {'text': 'I want to win the national LKS'},
        ],
      },
      {
        'role': 'model',
        'parts': [
          {'text': 'When is the competition?'},
        ],
      },
    ]);
  });

  test('skips tool messages and entries without text', () {
    final history = openAiMessagesToGeminiHistory([
      {'role': 'assistant', 'tool_calls': []},
      {'role': 'tool', 'content': '{"success":true}'},
      {'role': 'user', 'content': null},
    ]);

    expect(history, isEmpty);
  });

  test('converts OpenAI function declarations to Gemini schemas', () {
    final tools = convertOpenAiToolsToGemini([
      {
        'type': 'function',
        'function': {
          'name': 'schedule_adaptive_goal',
          'description': 'Plan repeated practice.',
          'parameters': {
            'type': 'object',
            'required': ['goal_title', 'start_time'],
            'properties': {
              'goal_title': {'type': 'string'},
              'start_time': {'type': 'string'},
            },
          },
        },
      },
    ]);

    expect(tools, hasLength(1));
    expect(tools.single.functionDeclarations, hasLength(1));
    expect(tools.single.functionDeclarations!.single.toJson(), {
      'name': 'schedule_adaptive_goal',
      'description': 'Plan repeated practice.',
      'parameters': {
        'type': 'OBJECT',
        'required': ['goal_title', 'start_time'],
        'properties': {
          'goal_title': {'type': 'STRING'},
          'start_time': {'type': 'STRING'},
        },
      },
    });
  });
}
