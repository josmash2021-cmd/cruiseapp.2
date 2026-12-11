import 'app_localizations.dart';

/// The driver Levels page's strings (Spanish / English), kept in their own
/// file. Use like any other: `S.of(context).levelsTitle`.
///
/// Perks are only what the server really does (backend/services/
/// driver_levels.py, owner 2026-12-11). Never promise early access to
/// reservations or an airport queue — neither exists. Never name a
/// competitor, and never name the operators (rule 45).
extension LevelStrings on S {
  bool get _es => isSpanish;

  String get levelsTitle => _es ? 'Niveles' : 'Levels';

  String levelName(int i) => _es
      ? const ['Plata', 'Oro', 'Platino', 'Élite'][i]
      : const ['Silver', 'Gold', 'Platinum', 'Elite'][i];

  String get levelsTierList => _es ? 'Plata → Oro → Platino → Élite' : 'Silver → Gold → Platinum → Elite';

  String _monthLong(int m) => _es
      ? const ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto',
          'septiembre', 'octubre', 'noviembre', 'diciembre'][m - 1]
      : const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
          'September', 'October', 'November', 'December'][m - 1];

  String _monthShort(int m) => _es
      ? const ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'][m - 1]
      : const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][m - 1];

  /// "Diciembre · " — the bold "quedan 20 días" comes from [levelsDaysLeft].
  String levelsMonth(int month) {
    final name = _monthLong(month);
    return '${name[0].toUpperCase()}${name.substring(1)} · ';
  }

  String levelsDaysLeft(int days) {
    if (days <= 0) return _es ? 'último día' : 'last day';
    if (days == 1) return _es ? 'queda 1 día' : '1 day left';
    return _es ? 'quedan $days días' : '$days days left';
  }

  String get levelsPointsThisMonth => _es ? 'puntos este mes' : 'points this month';

  /// "Te faltan | 260 puntos | para | Platino | ."
  (String, String, String, String, String) levelsToNext(String points, String level) => _es
      ? ('Te faltan ', '$points puntos', ' para ', level, '.')
      : ('You need ', '$points more points', ' for ', level, '.');

  String get levelsAtTop => _es ? 'Estás en el nivel más alto.' : "You're at the top level.";

  String levelsRatingChip(String rating, String? need, bool ok) {
    if (need == null) return '★ $rating';
    return _es ? '★ $rating · pide $need${ok ? ' ✓' : ''}' : '★ $rating · needs $need${ok ? ' ✓' : ''}';
  }

  String get levelsNoRating => _es ? '★ Sin calificación aún' : '★ No rating yet';

  String levelsAcceptChip(int pct) => _es ? 'Aceptas $pct %' : '$pct% acceptance';

  String levelsKeptThrough(String level, DateTime day) =>
      _es ? '$level hasta el ${day.day} ${_monthShort(day.month)}' : '$level through ${_monthShort(day.month)} ${day.day}';

  String levelsKeepHint(String level, String points) =>
      _es ? 'Junta $points pts para seguir en $level' : 'Earn $points pts to keep $level';

  String get levelsAllLevels => _es ? 'Niveles' : 'Levels';
  String get levelsSwipe => _es ? 'Desliza →' : 'Swipe →';

  String levelsTierPoints(String points, String? rating) {
    final base = _es ? '$points pts al mes' : '$points pts a month';
    return rating == null ? base : '$base · ★ $rating';
  }

  String get levelsTierStart => _es ? 'Al empezar' : 'To start';
  String get levelsYours => _es ? 'Tu nivel' : 'Your level';
  String get levelsPassed => _es ? 'Ya lo pasaste' : 'Passed';
  String get levelsLocked => _es ? 'Bloqueado' : 'Locked';

  /// (title, what it means) per level, in order.
  List<(String, String)> levelPerks(int level) => switch (level) {
        0 => _es
            ? const [
                ('Viajes y reservas como siempre', 'Todo lo que tienes hoy, sin cambios.'),
                ('Soporte por chat', 'El asistente y, si hace falta, una persona de soporte.'),
              ]
            : const [
                ('Rides and reservations as always', 'Everything you have today.'),
                ('Chat support', 'The assistant and, when needed, a support person.'),
              ],
        1 => _es
            ? const [
                ('Soporte con prioridad',
                    'Cuando esperas a una persona de soporte, tu chat pasa primero en la fila.'),
              ]
            : const [
                ('Priority support', 'When you wait for a support person, your chat goes first in line.'),
              ],
        2 => _es
            ? const [
                ('Primero en el aeropuerto',
                    'Si la recogida es en un aeropuerto y otro conductor está igual de cerca, el viaje se te ofrece primero a ti.'),
                ('Todo lo de Oro', 'Soporte con prioridad.'),
              ]
            : const [
                ('First at the airport',
                    'When the pickup is at an airport and another driver is just as close, the ride is offered to you first.'),
                ('Everything in Gold', 'Priority support.'),
              ],
        _ => _es
            ? const [
                ('Primero en empates',
                    'En cualquier viaje, si otro conductor está igual de cerca, el viaje se te ofrece primero a ti.'),
                ('Soporte directo', 'Te atiende una persona de soporte, sin pasar por el asistente.'),
                ('Todo lo de Platino', 'Primero en el aeropuerto y soporte con prioridad.'),
              ]
            : const [
                ('First in ties', 'On any ride, when another driver is just as close, the ride is offered to you first.'),
                ('Direct support', 'A support person answers you, without the assistant.'),
                ('Everything in Platinum', 'First at the airport and priority support.'),
              ],
      };

  String levelsPerkYours(String level) => _es ? 'Lo tienes por ser $level.' : 'You have it as $level.';

  String levelsPerkUnlock(String level, String points, String? rating) {
    if (_es) {
      return 'Se desbloquea en $level: $points puntos en el mes${rating == null ? '' : ' y ★ $rating'}.';
    }
    return 'Unlocks at $level: $points points in a month${rating == null ? '' : ' and ★ $rating'}.';
  }

  String get levelsHowToEarn => _es ? 'Cómo sumar puntos' : 'How to earn points';
  String get levelsThisWeek => _es ? 'esta semana' : 'this week';

  /// (chip, line, detail) rows of "how to earn".
  List<(String, String, String)> get levelsEarnRows => _es
      ? const [
          ('1', r'punto por cada $1 que ganas', 'En cualquier viaje terminado'),
          ('×2', 'en horas pico', 'L–V 6–9 AM y 4–7 PM · V y S 9 PM–2 AM'),
          ('+1', 'si aceptas el 85 % o más', r'Hasta 3 puntos por $1'),
        ]
      : const [
          ('1', r'point for every $1 you earn', 'On every completed ride'),
          ('×2', 'in peak hours', 'Mon–Fri 6–9 AM & 4–7 PM · Fri & Sat 9 PM–2 AM'),
          ('+1', 'with 85% acceptance or more', r'Up to 3 points per $1'),
        ];

  List<String> get levelsWeekDays =>
      _es ? const ['L', 'M', 'M', 'J', 'V', 'S', 'D'] : const ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  String get levelsHowItWorks => _es ? 'Cómo funciona' : 'How it works';
  String get levelsHowBody => _es
      ? 'Sumas puntos cada mes. Al llegar a los puntos de un nivel subes ese mismo día, y lo mantienes todo el mes siguiente.'
      : 'You earn points every month. Reach a level\'s points and you move up that same day, and keep it all next month.';
  List<(String, String)> get levelsHowRows => _es
      ? const [
          (r'Cada $1 que ganas', '1 punto'),
          ('En horas pico', '×2'),
          ('Si aceptas el 85 % o más', '+1'),
          ('Oro · Platino · Élite', '600 · 1,500 · 3,000'),
          ('Calificación', '4.80 · 4.85 · 4.90'),
        ]
      : const [
          (r'Every $1 you earn', '1 point'),
          ('In peak hours', '×2'),
          ('With 85% acceptance or more', '+1'),
          ('Gold · Platinum · Elite', '600 · 1,500 · 3,000'),
          ('Rating', '4.80 · 4.85 · 4.90'),
        ];
  String get levelsHowFooter => _es
      ? 'Si un mes no llegas, bajas solo un nivel el mes siguiente.'
      : 'Fall short one month and you drop just one level the next.';

  String levelsLevelUp(String level) => _es ? '¡Subiste a $level!' : 'You reached $level!';
  String levelsLevelUpPerk(String perk) => _es ? 'Desde hoy: $perk.' : 'From today: $perk.';

  String get levelsLoadError => _es ? 'No pudimos cargar tus niveles.' : "We couldn't load your levels.";
}
