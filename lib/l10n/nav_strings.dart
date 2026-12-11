import 'app_localizations.dart';

/// Driver navigation strings kept in their own file. Use like any other:
/// `S.of(context).speedLimitSignLines`.
extension NavStrings on S {
  /// The words on the speed-limit sign above the mph box (owner
  /// 2026-12-11), one entry per line — the US sign reads SPEED / LIMIT.
  List<String> get speedLimitSignLines =>
      isSpanish ? const ['LÍMITE'] : const ['SPEED', 'LIMIT'];

  /// What a screen reader says for the sign.
  String speedLimitSemantics(int mph) =>
      isSpanish ? 'Límite de velocidad $mph mph' : 'Speed limit $mph mph';
}
