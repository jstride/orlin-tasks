import 'package:timezone/data/latest_all.dart' as data;

// The package database is isolate-local. Reinitialising it replaces all
// locations (including any legacy names used by imported calendars).
bool _initialized = false;

void ensureTimeZonesInitialized() {
  if (_initialized) return;
  data.initializeTimeZones();
  _initialized = true;
}
