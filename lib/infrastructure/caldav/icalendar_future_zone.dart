part of 'icalendar_timezone.dart';

// The bundled tzf contains transition instants, but omits the TZif footer
// giving the rules after them. Recover a rule only from a complete repeating
// pattern. Keep this per location and never modify the package's database.
final _futureZones = Expando<tz.Location>();

tz.Location _withFutureRules(tz.Location zone) {
  if (zone is _SeasonalLocation) return zone;
  return _futureZones[zone] ??= _continuation(zone) ?? zone;
}

typedef _Change = ({DateTime wall, Duration from, tz.TimeZone zone});

_SeasonalLocation? _continuation(tz.Location location) {
  // Twelve years show all seven possible dates of the seasonal changes in
  // the bundled database. Ignore historical DST abolished before its cutoff.
  const samples = 12;
  final years = <int, List<_Change>>{};
  for (var i = location.transitionAt.length - 1; i > 0; i--) {
    final at = location.transitionAt[i];
    final zone = location.zones[location.transitionZone[i]];
    final from = location.zones[location.transitionZone[i - 1]].offset;
    if (zone.offset == from) continue;
    final wall = DateTime.fromMillisecondsSinceEpoch(
      at + from.inMilliseconds,
      isUtc: true,
    );
    if (years.isEmpty && wall.year < 2037) return null;
    if (years.isNotEmpty && wall.year <= years.keys.first - samples) break;
    (years[wall.year] ??= []).add((wall: wall, from: from, zone: zone));
  }
  if (years.length != samples) return null;
  // IANA tzdata's Palestine rules have one-off suspensions inside the season
  // up to 2086. Emit all of them before continuing the outer pair.
  // https://data.iana.org/time-zones/tzdb/asia
  final suspensions = const {
    'Asia/Gaza',
    'Asia/Hebron',
  }.contains(location.name);
  if (years.values.any(
    (y) => y.length != 2 && !(suspensions && y.length == 4),
  )) {
    return null;
  }
  // Changes were collected in reverse chronological order.
  final early = _Season.match([for (final y in years.values) y.last]);
  final late = _Season.match([for (final y in years.values) y.first]);
  if (early == null ||
      late == null ||
      early.zone.offset != late.from ||
      late.zone.offset != early.from) {
    return null;
  }
  return _SeasonalLocation(location, years.keys.first + 1, early, late);
}

/// Use the same pair of observances for local calculations and CalDAV output.
/// Lookup is constant time even when a repeat has no end date.
class _SeasonalLocation extends tz.Location {
  _SeasonalLocation(tz.Location zone, this.firstYear, this.early, this.late)
    : _cutoff = DateTime.utc(firstYear).millisecondsSinceEpoch,
      super(zone.name, zone.transitionAt, zone.transitionZone, zone.zones);

  final int firstYear;
  final int _cutoff;
  final _Season early;
  final _Season late;

  @override
  tz.TzInstant lookupTimeZone(int time) {
    if (time < _cutoff || time >= _beyondCalendar) {
      return super.lookupTimeZone(time);
    }
    final year = DateTime.fromMillisecondsSinceEpoch(time, isUtc: true).year;
    final start = early.at(year);
    if (time < start) {
      return tz.TzInstant(late.zone, late.at(year - 1), start);
    }
    final end = late.at(year);
    if (time < end) return tz.TzInstant(early.zone, start, end);
    return tz.TzInstant(late.zone, end, early.at(year + 1));
  }

  static final _beyondCalendar = DateTime.utc(10000).millisecondsSinceEpoch;
}

/// One weekday within a seven-day window, expressed in the old offset.
class _Season {
  _Season(this.first, this.weekday, this.from, this.zone);

  final DateTime first;
  final int weekday;
  final Duration from;
  final tz.TimeZone zone;

  static _Season? match(List<_Change> changes) {
    final sample = changes.first;
    final day = sample.wall;
    final dates = <DateTime>{};
    for (final change in changes) {
      final t = change.wall;
      // Match the March–November seasons in tzdata without extrapolating
      // a window across a leap day or a year boundary.
      if (change.zone != sample.zone ||
          change.from != sample.from ||
          t.weekday != day.weekday ||
          t.hour != day.hour ||
          t.minute != day.minute ||
          t.second != day.second ||
          t.month <= 2 ||
          t.month == 12) {
        return null;
      }
      dates.add(DateTime.utc(2001, t.month, t.day, t.hour, t.minute, t.second));
    }
    if (dates.length != 7) return null;
    final sorted = dates.toList()..sort();
    if (sorted.last.difference(sorted.first).inDays != 6) return null;
    return _Season(sorted.first, day.weekday, sample.from, sample.zone);
  }

  DateTime wall(int year) {
    final start = DateTime.utc(
      year,
      first.month,
      first.day,
      first.hour,
      first.minute,
      first.second,
    );
    return start.add(Duration(days: (weekday - start.weekday) % 7));
  }

  int at(int year) => wall(year).subtract(from).millisecondsSinceEpoch;

  String get rule {
    const days = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
    final day = days[weekday - 1];
    final month = 'BYMONTH=${first.month}';
    final last = DateTime.utc(first.year, first.month + 1, 0).day;
    if (first.day + 6 == last) return '$month;BYDAY=-1$day';
    if ((first.day - 1) % 7 == 0) {
      return '$month;BYDAY=${1 + first.day ~/ 7}$day';
    }
    String week(int start) => List.generate(7, (i) => start + i).join(',');
    if (first.day + 6 < last) {
      return '$month;BYDAY=$day;BYMONTHDAY=${week(first.day)}';
    }
    // Midnight after the last Thursday of October can fall on 1 November.
    final dayStart = DateTime.utc(first.year, first.month, first.day);
    final index = dayStart.difference(DateTime.utc(first.year + 1)).inDays;
    return 'BYDAY=$day;BYYEARDAY=${week(index)}';
  }
}
