class Language {
  final String code;
  final String name;
  const Language(this.code, this.name);

  static const auto = Language('auto', 'Detect language');

  /// The AI translates far more languages than this; this is the picker list.
  static const all = <Language>[
    Language('en', 'English'),
    Language('ur', 'Urdu'),
    Language('ar', 'Arabic'),
    Language('hi', 'Hindi'),
    Language('bn', 'Bengali'),
    Language('pa', 'Punjabi'),
    Language('fa', 'Persian'),
    Language('tr', 'Turkish'),
    Language('es', 'Spanish'),
    Language('fr', 'French'),
    Language('de', 'German'),
    Language('it', 'Italian'),
    Language('pt', 'Portuguese'),
    Language('ru', 'Russian'),
    Language('uk', 'Ukrainian'),
    Language('pl', 'Polish'),
    Language('nl', 'Dutch'),
    Language('sv', 'Swedish'),
    Language('el', 'Greek'),
    Language('he', 'Hebrew'),
    Language('zh', 'Chinese (Simplified)'),
    Language('zh-TW', 'Chinese (Traditional)'),
    Language('ja', 'Japanese'),
    Language('ko', 'Korean'),
    Language('id', 'Indonesian'),
    Language('ms', 'Malay'),
    Language('th', 'Thai'),
    Language('vi', 'Vietnamese'),
    Language('fil', 'Filipino'),
    Language('sw', 'Swahili'),
    Language('ta', 'Tamil'),
    Language('te', 'Telugu'),
    Language('mr', 'Marathi'),
    Language('gu', 'Gujarati'),
    Language('ps', 'Pashto'),
    Language('sd', 'Sindhi'),
    Language('ro', 'Romanian'),
    Language('cs', 'Czech'),
    Language('hu', 'Hungarian'),
    Language('fi', 'Finnish'),
    Language('da', 'Danish'),
    Language('no', 'Norwegian'),
  ];

  static Language byCode(String code) =>
      code == 'auto'
          ? auto
          : all.firstWhere((l) => l.code == code, orElse: () => all.first);

  @override
  bool operator ==(Object other) => other is Language && other.code == code;
  @override
  int get hashCode => code.hashCode;
}
