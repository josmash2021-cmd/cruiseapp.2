import 'app_localizations.dart';

/// Cruise-port strings (owner 2026-12-14, drawing
/// https://claude.ai/artifact/BT1ZYQ9U9JZ5Bx5qE686jx). Use like any other:
/// `S.of(context).cruiseSelectTitle`.
extension CruiseStrings on S {
  String get cruiseSelectTitle =>
      isSpanish ? '¿Con qué naviera viajas?' : 'Which cruise line are you sailing?';

  String cruiseSelectSubtitle(String port) => isSpanish
      ? 'Te dejamos en la puerta de tu terminal en $port.'
      : "We'll drop you at your terminal's door at $port.";

  String cruiseLinesAt(String port) =>
      isSpanish ? 'Navieras en $port' : 'Cruise lines at $port';

  String get cruiseSkip => isSpanish ? 'Omitir' : 'Skip';

  String get cruiseOtherLine => isSpanish ? 'Otra naviera' : 'Another cruise line';

  /// "Terminal A" / "Terminales D, E y F".
  String cruiseTerminals(List<String> ids) {
    if (ids.length == 1) return 'Terminal ${ids.first}';
    final head = ids.sublist(0, ids.length - 1).join(', ');
    return isSpanish
        ? 'Terminales $head y ${ids.last}'
        : 'Terminals $head and ${ids.last}';
  }

  /// "Terminales C o J — mira tu pase".
  String cruiseOtherHint(List<String> ids) {
    final head = ids.sublist(0, ids.length - 1).join(', ');
    final list = ids.length == 1
        ? ids.first
        : (isSpanish ? '$head o ${ids.last}' : '$head or ${ids.last}');
    return isSpanish
        ? 'Terminales $list — mira tu pase'
        : 'Terminals $list — check your pass';
  }

  /// "Carnival sale de 3 terminales. ¿Cuál dice tu pase de abordar?"
  String cruiseWhichTerminal(String line, int count) => isSpanish
      ? '$line sale de $count terminales. ¿Cuál dice tu pase de abordar?'
      : '$line sails from $count terminals. Which one is on your boarding pass?';

  String get cruiseOtherWhichTerminal => isSpanish
      ? '¿Qué terminal dice tu pase de abordar?'
      : 'Which terminal is on your boarding pass?';

  /// The terminal is unknown → the port's main entrance.
  String cruiseDontKnow(String port) => isSpanish
      ? 'No lo sé — déjame en la entrada de $port'
      : "I don't know — drop me at the $port entrance";

  String get cruiseTerminalWord => 'Terminal';

  String cruiseDoneTerminal(String id) =>
      isSpanish ? 'Listo · Terminal $id' : 'Done · Terminal $id';

  String get cruiseDone => isSpanish ? 'Listo' : 'Done';

  /// "Carnival Cruise Line" → "Carnival" for the sheet's sentence.
  String cruiseShortLine(String line) =>
      line.replaceAll(RegExp(r' (Cruise Line|Cruises|Voyages)$'), '');
}
