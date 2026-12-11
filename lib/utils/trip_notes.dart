/// The rider's own words in a trip's `notes`, for the driver's offer (owner
/// 2026-12-10, drawing https://claude.ai/artifact/JMvGjssTAPDZTEvQJ7G1Jc:
/// "Estoy en la puerta principal" on the offer, not only after accepting).
///
/// `notes` is a shared column: the server appends a `Wait started:` stamp,
/// the web widget a `Web booking — {name}` line, and the booking a `Stop:`
/// line that the offer already draws as a stop. Only the rest is the
/// rider's — the flight number stays, it helps at the airport.
String riderNoteFrom(Object? notes) {
  final raw = (notes ?? '').toString();
  return raw
      .split('\n')
      .map((l) => l.trim())
      .where((l) =>
          l.isNotEmpty &&
          !l.startsWith('Wait started:') &&
          !l.toLowerCase().startsWith('web booking') &&
          !l.startsWith('Stop:'))
      .join('\n');
}

/// The note the rider wrote, as their reservation's page shows and edits
/// it: [riderNoteFrom] without the flight line, which the booking wrote
/// and `PUT /trips/{id}/rider-note` keeps on its own.
String riderOwnNote(Object? notes) => riderNoteFrom(notes)
    .split('\n')
    .where((l) => l.isNotEmpty && !l.startsWith('Flight:'))
    .join(' ');
