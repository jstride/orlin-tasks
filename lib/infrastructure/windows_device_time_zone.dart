import 'dart:ffi';
import 'dart:io';

/// The Windows zone key is independent of the display language and season.
/// Other platforms and Windows clocks without a key use Dart's clock instead.
String? readWindowsTimeZoneKey() {
  if (!Platform.isWindows) return null;

  final info = Struct.create<_DynamicTimeZoneInformation>();
  try {
    // TIME_ZONE_ID_UNKNOWN (0) is a success for zones without daylight saving.
    if (_getDynamicTimeZoneInformation(info.address) == 0xffffffff) return null;
  } on ArgumentError {
    // The host cannot resolve the native API.
    return null;
  }

  final key = info.timeZoneKeyName;
  final units = <int>[];
  for (var i = 0; i < _keyCapacity; i++) {
    final unit = key[i];
    if (unit == 0) return units.isEmpty ? null : String.fromCharCodes(units);
    units.add(unit);
  }
  return null;
}

@Native<Uint32 Function(Pointer<_DynamicTimeZoneInformation>)>(
  symbol: 'GetDynamicTimeZoneInformation',
  isLeaf: true,
)
external int _getDynamicTimeZoneInformation(
  Pointer<_DynamicTimeZoneInformation> info,
);

// timezoneapi.h, DYNAMIC_TIME_ZONE_INFORMATION. Each SYSTEMTIME has eight
// WORDs. Keep the full output structure, including the trailing BOOLEAN.
const _keyCapacity = 128;

final class _DynamicTimeZoneInformation extends Struct {
  @Int32()
  external int bias;
  @Array(32)
  external Array<Uint16> standardName;
  @Array(8)
  external Array<Uint16> standardDate;
  @Int32()
  external int standardBias;
  @Array(32)
  external Array<Uint16> daylightName;
  @Array(8)
  external Array<Uint16> daylightDate;
  @Int32()
  external int daylightBias;
  @Array(_keyCapacity)
  external Array<Uint16> timeZoneKeyName;
  @Uint8()
  external int dynamicDaylightTimeDisabled;
}
