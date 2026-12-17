import '../../core/time_math.dart';

/// Maps a point on the full-day rail to a 15-minute boundary.
int minuteAtPosition({
  required double position,
  required double extent,
  int stepMinutes = 15,
}) {
  if (extent <= 0 || stepMinutes <= 0) return 0;
  final fraction = (position / extent).clamp(0.0, 1.0);
  final raw = (fraction * 24 * 60).round();
  return ((raw / stepMinutes).round() * stepMinutes).clamp(0, 1440);
}

/// Creates a chronological range from two normalized rail positions.
/// A tap (same start and end) creates a one-hour block.
({int start, int end}) dayPlanRangeFromPositions({
  required double first,
  required double second,
}) {
  final a = (first.clamp(0.0, 1.0) * 1440 / 15).round() * 15;
  final b = (second.clamp(0.0, 1.0) * 1440 / 15).round() * 15;
  final start = a < b ? a : b;
  final end = a > b ? a : b;
  if (start == end) {
    final tapStart = start == 1440 ? 1380 : start;
    return (start: tapStart, end: tapStart + 60);
  }
  return (start: start.clamp(0, 1425), end: end.clamp(15, 1440));
}

/// Splits a [start, end) day range into AM/PM storage segments.
/// Returns an empty list when the range is invalid.
List<({AmPmHalf half, int start, int end})> splitDayRangeByHalf(
  int start,
  int end,
) {
  if (start < 0 || end > 1440 || start >= end) return const [];
  final segments = <({AmPmHalf half, int start, int end})>[];
  if (start < 720) {
    final amEnd = end.clamp(0, 720);
    if (start < amEnd) {
      segments.add((half: AmPmHalf.am, start: start, end: amEnd));
    }
  }
  if (end > 720) {
    final pmStart = (start - 720).clamp(0, 720);
    final pmEnd = end - 720;
    if (pmStart < pmEnd) {
      segments.add((half: AmPmHalf.pm, start: pmStart, end: pmEnd));
    }
  }
  return segments;
}
