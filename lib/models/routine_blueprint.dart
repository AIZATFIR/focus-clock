import '../core/time_math.dart';

class BlueprintBlock {
  final String title;
  final int startMinute;
  final int endMinute;
  final AmPmHalf ampmHalf;
  final String iconKey;
  final int colorValue;
  final String philosophy;
  final String category;

  const BlueprintBlock({
    required this.title,
    required this.startMinute,
    required this.endMinute,
    required this.ampmHalf,
    required this.iconKey,
    required this.colorValue,
    required this.philosophy,
    required this.category,
  });

  Map<String, dynamic> toJson() => {
    'title': title,
    'startMinute': startMinute,
    'endMinute': endMinute,
    'ampmHalf': ampmHalf.name,
    'iconKey': iconKey,
    'colorValue': colorValue,
    'philosophy': philosophy,
    'category': category,
  };

  factory BlueprintBlock.fromJson(Map<String, dynamic> json) => BlueprintBlock(
    title: json['title'] as String? ?? 'Activity',
    startMinute: json['startMinute'] as int? ?? 0,
    endMinute: json['endMinute'] as int? ?? 60,
    ampmHalf: json['ampmHalf'] == 'pm' ? AmPmHalf.pm : AmPmHalf.am,
    iconKey: json['iconKey'] as String? ?? 'bolt',
    colorValue: json['colorValue'] as int? ?? 0xFF3B82F6,
    philosophy: json['philosophy'] as String? ?? '',
    category: json['category'] as String? ?? 'General',
  );

  BlueprintBlock copyWith({
    String? title,
    int? startMinute,
    int? endMinute,
    AmPmHalf? ampmHalf,
    String? iconKey,
    int? colorValue,
    String? philosophy,
    String? category,
  }) => BlueprintBlock(
    title: title ?? this.title,
    startMinute: startMinute ?? this.startMinute,
    endMinute: endMinute ?? this.endMinute,
    ampmHalf: ampmHalf ?? this.ampmHalf,
    iconKey: iconKey ?? this.iconKey,
    colorValue: colorValue ?? this.colorValue,
    philosophy: philosophy ?? this.philosophy,
    category: category ?? this.category,
  );
}

class RoutineBlueprint {
  int id;
  String name;
  String tagline;
  String description;
  String author;
  String category;
  String iconKey;
  List<BlueprintBlock> blocks;
  DateTime createdAt;
  DateTime updatedAt;

  RoutineBlueprint({
    required this.id,
    required this.name,
    required this.tagline,
    required this.description,
    required this.author,
    required this.category,
    required this.iconKey,
    required this.blocks,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'tagline': tagline,
    'description': description,
    'author': author,
    'category': category,
    'iconKey': iconKey,
    'blocks': blocks.map((b) => b.toJson()).toList(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory RoutineBlueprint.fromJson(Map<String, dynamic> json) =>
      RoutineBlueprint(
        id: json['id'] as int? ?? 0,
        name: json['name'] as String? ?? 'Custom Blueprint',
        tagline: json['tagline'] as String? ?? '',
        description: json['description'] as String? ?? '',
        author: json['author'] as String? ?? 'Custom',
        category: json['category'] as String? ?? 'General',
        iconKey: json['iconKey'] as String? ?? 'plan',
        blocks:
            (json['blocks'] as List<dynamic>?)
                ?.map((b) => BlueprintBlock.fromJson(b as Map<String, dynamic>))
                .toList() ??
            [],
        createdAt: json['createdAt'] != null
            ? DateTime.tryParse(json['createdAt'] as String) ?? DateTime.now()
            : DateTime.now(),
        updatedAt: json['updatedAt'] != null
            ? DateTime.tryParse(json['updatedAt'] as String) ?? DateTime.now()
            : DateTime.now(),
      );

  RoutineBlueprint copyWith({
    int? id,
    String? name,
    String? tagline,
    String? description,
    String? author,
    String? category,
    String? iconKey,
    List<BlueprintBlock>? blocks,
  }) => RoutineBlueprint(
    id: id ?? this.id,
    name: name ?? this.name,
    tagline: tagline ?? this.tagline,
    description: description ?? this.description,
    author: author ?? this.author,
    category: category ?? this.category,
    iconKey: iconKey ?? this.iconKey,
    blocks: blocks != null ? List.from(blocks) : List.from(this.blocks),
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  static List<RoutineBlueprint> officialTemplates() => [
    _template(
      101,
      'Fokus Belajar',
      'Belajar dengan jeda dan ruang bernapas.',
      'Mulai dari satu sesi, sisakan waktu untuk istirahat dan mengulang hal penting.',
      'Belajar',
      [
        (480, 570, 'Belajar fokus'),
        (570, 600, 'Istirahat'),
        (600, 660, 'Latihan soal'),
        (660, 690, 'Makan siang'),
        (720, 780, 'Mengulang catatan'),
      ],
    ),
    _template(
      102,
      'Fokus Kerja',
      'Kerjakan hal penting saat energi masih penuh.',
      'Kelompokkan pekerjaan, komunikasi, dan jeda supaya hari terasa tertata.',
      'Kerja',
      [
        (480, 600, 'Pekerjaan utama'),
        (600, 630, 'Jeda'),
        (630, 720, 'Lanjut pekerjaan'),
        (780, 840, 'Pesan dan administrasi'),
        (840, 870, 'Rencana besok'),
      ],
    ),
    _template(
      103,
      '5 Pilar Muslim',
      'Susun hari di sekitar waktu salat, kerja, keluarga, dan istirahat.',
      'Beri ruang untuk ibadah, tanggung jawab, keluarga, dan istirahat. Sesuaikan jam dengan waktu setempat.',
      'Ibadah',
      [
        (300, 330, 'Subuh dan persiapan'),
        (360, 510, 'Belajar atau bekerja'),
        (720, 750, 'Zuhur dan makan'),
        (930, 960, 'Asar dan jeda'),
        (1080, 1110, 'Maghrib dan keluarga'),
        (1170, 1200, 'Isya dan penutup hari'),
      ],
    ),
    _template(
      104,
      'Hari Seimbang',
      'Gabungkan tanggung jawab, gerak, dan waktu untuk diri sendiri.',
      'Susun blok utama, lalu atur sisa harimu sendiri.',
      'Seimbang',
      [
        (420, 480, 'Mulai hari perlahan'),
        (480, 600, 'Fokus utama'),
        (600, 630, 'Jeda dan makan'),
        (630, 720, 'Tanggung jawab'),
        (780, 840, 'Gerak atau keluar rumah'),
      ],
    ),
    _template(
      105,
      'Energi & Pemulihan',
      'Beri ruang untuk kebutuhan dasar dan pulih tanpa rasa bersalah.',
      'Pilih satu hal penting dan jaga jeda tetap nyata.',
      'Pemulihan',
      [
        (420, 480, 'Bangun dan bersiap'),
        (480, 540, 'Satu hal penting'),
        (540, 570, 'Istirahat'),
        (570, 630, 'Urusan ringan'),
        (720, 780, 'Makan dan rehat'),
        (840, 900, 'Waktu tenang'),
      ],
    ),
    _template(
      106,
      'Persiapan Ujian',
      'Bagi belajar menjadi sesi kecil yang mudah dimulai.',
      'Selang-selingkan pemahaman, latihan, dan jeda. Tidak perlu mengisi semua waktu.',
      'Ujian',
      [
        (480, 540, 'Pahami materi'),
        (540, 555, 'Jeda'),
        (555, 615, 'Latihan soal'),
        (615, 660, 'Makan dan rehat'),
        (660, 720, 'Periksa jawaban'),
        (780, 810, 'Ulang bagian sulit'),
      ],
    ),
    _template(
      107,
      'Rutinitas Rumah',
      'Atur urusan rumah tanpa memenuhi seluruh hari.',
      'Gabungkan pekerjaan rumah dalam beberapa blok, lalu atur sisanya sesuai kebutuhan.',
      'Rumah',
      [
        (420, 480, 'Mulai hari dan sarapan'),
        (480, 540, 'Rapikan rumah'),
        (540, 600, 'Belanja atau urusan luar'),
        (600, 660, 'Makan dan rehat'),
        (720, 780, 'Masak atau persiapan'),
        (780, 840, 'Waktu keluarga'),
      ],
    ),
  ];

  static RoutineBlueprint muslimFivePillars() => officialTemplates()[2];
  static RoutineBlueprint balancedHighPerformer() => officialTemplates()[3];

  static RoutineBlueprint _template(
    int id,
    String name,
    String tagline,
    String description,
    String category,
    List<(int, int, String)> schedule,
  ) {
    const colors = [
      0xFFC19A6B,
      0xFF8D9A7B,
      0xFF8296A5,
      0xFFB98168,
      0xFF9A8BA6,
      0xFFB5A16F,
    ];
    return RoutineBlueprint(
      id: id,
      name: name,
      tagline: tagline,
      description: description,
      author: 'Official Dev',
      category: category,
      iconKey: '',
      blocks: [
        for (var i = 0; i < schedule.length; i++)
          BlueprintBlock(
            title: schedule[i].$3,
            startMinute: schedule[i].$1 % 720,
            endMinute: schedule[i].$2 <= 720
                ? schedule[i].$2
                : schedule[i].$2 % 720,
            ampmHalf: schedule[i].$1 >= 720 ? AmPmHalf.pm : AmPmHalf.am,
            iconKey: '',
            colorValue: colors[i % colors.length],
            philosophy: '',
            category: category,
          ),
      ],
    );
  }
}
