import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';

void main() {
  test('decodes quoted parameters without rewriting the source header', () {
    const header = 'DESCRIPTION;ALTREP="cid:notes@example.org"';
    const extra = 'X-Note="a;b:c,^\'ok^\'^^^n"';
    const line = '$header;$extra:Notes';
    final property = parseContentLine(line)!;

    expect(property.parameter('ALTREP'), 'cid:notes@example.org');
    expect(property.parameter('x-note'), 'a;b:c,"ok"^\n');
    expect(property.value, 'Notes');
    expect(property.line, line);
    expect(property.headerWithout('ALTREP'), 'DESCRIPTION;$extra');
    expect(property.headerWithout('X-NOTE'), header);
  });

  test('decodes unquoted carets once and keeps unknown escapes intact', () {
    final property = parseContentLine(r'SUMMARY;X-ID=^^n^x^N\n^:Keep ^n')!;
    expect(property.parameter('X-ID'), r'^n^x^N\n^');
    expect(property.value, 'Keep ^n');
  });

  test('encodes one parameter and quotes only when needed or required', () {
    const input = 'Road^n, "Desk": a;b\r\nc\rd\ne';
    final encoded = encodeICalendarParameter(input);
    expect(encoded, '"Road^^n, ^\'Desk^\': a;b^nc^nd^ne"');
    final property = parseContentLine('SUMMARY;X-LABEL=$encoded:Title')!;
    expect(property.parameter('X-LABEL'), 'Road^n, "Desk": a;b\nc\nd\ne');

    expect(encodeICalendarParameter('Australia/Perth'), 'Australia/Perth');
    expect(encodeICalendarParameter('notes', forceQuotes: true), '"notes"');
    for (final separator in [',', ';', ':']) {
      expect(encodeICalendarParameter('a$separator'), '"a$separator"');
    }
  });

  test('round trips TEXT escapes and mixed line endings exactly once', () {
    const input = 'C:\\notes\r\none\rtwo,;\\\n"^n": / café\t';
    const normalized = 'C:\\notes\none\ntwo,;\\\n"^n": / café\t';
    final encoded = escapeICalendarText(input);
    expect(normalizeICalendarText(input), normalized);
    expect(
      encoded,
      r'C:\\notes\none\ntwo\,\;\\\n"^n": / café'
      '\t',
    );
    expect(parseContentLine('DESCRIPTION:$encoded')!.value, normalized);
    expect(parseContentLine(r'SUMMARY:\\n\N')!.value, '\\n\n');
    expect(hasInvalidCalendarControls(encoded), isFalse);
  });

  test('pasted property lines stay in a single TEXT value', () {
    const input = 'Note\r\nATTENDEE:mailto:other@example.org';
    final line = 'DESCRIPTION:${escapeICalendarText(input)}';
    expect(unfoldContentLines(foldContentLine(line)), [line]);
    expect(
      parseContentLine(line)!.value,
      'Note\nATTENDEE:mailto:other@example.org',
    );
  });

  test('allows tab, escapes newlines and rejects all other ASCII controls', () {
    for (var code = 0; code <= 127; code++) {
      if (code >= 32 && code != 127) continue;
      final value = String.fromCharCode(code);
      expect(hasInvalidCalendarControls('X-RAW:$value'), value != '\t');
      if (value == '\t' || value == '\r' || value == '\n') {
        expect(hasInvalidCalendarControls(escapeICalendarText(value)), isFalse);
        expect(
          hasInvalidCalendarControls(encodeICalendarParameter(value)),
          isFalse,
        );
      } else {
        expect(() => normalizeICalendarText(value), throwsFormatException);
        expect(() => escapeICalendarText(value), throwsFormatException);
        expect(() => encodeICalendarParameter(value), throwsFormatException);
      }
    }
  });
}
