/// A Kit file's drum elements, for "a copy of this drum" (spec-v2 §13.0):
/// the GUI copies drum i's element out of the Kit's XML (`GetSoundXml`),
/// gives it a name no other drum has, and adds it with `add_drum{xml}`.
/// `add_drum` doesn't check names (E52), so the copy must.
library;

/// The element of drum [index] (every drum counts, of any kind, in file
/// order: spec-v2 §13.1) in Kit file [xml], or null.
String? drumElementAt(String xml, int index) {
  if (index < 0) return null;
  var found = 0;
  for (final element in drumElements(xml)) {
    if (found == index) return element;
    found++;
  }
  return null;
}

/// Kit file [xml]'s drum elements in file order; it stops at a broken one.
Iterable<String> drumElements(String xml) sync* {
  final open = RegExp(r'<soundSources\s*>').firstMatch(xml);
  if (open == null) return;
  var i = open.end;
  while (true) {
    final lt = xml.indexOf('<', i);
    if (lt < 0) return;
    if (xml.startsWith('</', lt)) return; // </soundSources>
    if (xml.startsWith('<!--', lt)) {
      final end = xml.indexOf('-->', lt);
      if (end < 0) return;
      i = end + 3;
      continue;
    }
    final end = _elementEnd(xml, lt);
    if (end == null) return;
    yield xml.substring(lt, end);
    i = end;
  }
}

/// What a MIDI or gate drum sends (spec-v2 §13.1): its channel as the file
/// stores it (0-based) and, for a MIDI drum, its note.
typedef DrumOutput = ({bool gate, int channel, int note});

/// Drum element [element]'s output, or null for a sound drum (or a broken
/// element). Read as the firmware's `MIDIDrum::readFromFile` and
/// `GateDrum::readFromFile` (with `NonAudioDrum::readDrumTagFromFile`) do at
/// the submodule pin: `channel` and `note` as attributes or child tags; a
/// value the file leaves out keeps the constructor's (MIDI channel 0, note
/// 0; gate channel 2).
DrumOutput? drumOutputOf(String element) {
  final kind = RegExp(r'^<(midiOutput|gateOutput)\b').firstMatch(element);
  if (kind == null) return null;
  final gate = kind.group(1) == 'gateOutput';
  final gt = _tagEnd(element, 0);
  final tag = gt == null ? element : element.substring(0, gt);
  int? read(String name) {
    final attr = RegExp('\\s$name\\s*=\\s*(["\'])\\s*(-?\\d+)\\s*\\1')
        .firstMatch(tag);
    if (attr != null) return int.parse(attr.group(2)!);
    final child = RegExp('<$name>\\s*(-?\\d+)\\s*</$name>').firstMatch(element);
    return child == null ? null : int.parse(child.group(1)!);
  }

  return (
    gate: gate,
    channel: read('channel') ?? (gate ? 2 : 0),
    note: gate ? 0 : read('note') ?? 0,
  );
}

/// [output] as the drum list says it: `MIDI ch 10 · note 56` (spec-v2
/// §13.1; the channel shown 1-based, as the firmware's `getDrumName` does),
/// or `Gate 3`.
String drumOutputLabel(DrumOutput output) => output.gate
    ? 'Gate ${output.channel + 1}'
    : 'MIDI ch ${output.channel + 1} · note ${output.note}';

/// Where the element that starts at [start] ends (just past its closing
/// tag), or null for a broken file. Quoted attribute values may hold `>`.
int? _elementEnd(String xml, int start) {
  var depth = 0;
  var i = start;
  while (i < xml.length) {
    final lt = xml.indexOf('<', i);
    if (lt < 0) return null;
    if (xml.startsWith('<!--', lt)) {
      final end = xml.indexOf('-->', lt);
      if (end < 0) return null;
      i = end + 3;
      continue;
    }
    final gt = _tagEnd(xml, lt);
    if (gt == null) return null;
    final closing = xml.startsWith('</', lt);
    final selfClosing = xml[gt - 1] == '/';
    if (closing) {
      depth--;
    } else if (!selfClosing) {
      depth++;
    }
    i = gt + 1;
    if (depth == 0) return i;
  }
  return null;
}

/// The `>` that ends the tag starting at [lt], past quoted values.
int? _tagEnd(String xml, int lt) {
  String? quote;
  for (var i = lt + 1; i < xml.length; i++) {
    final c = xml[i];
    if (quote != null) {
      if (c == quote) quote = null;
    } else if (c == '"' || c == "'") {
      quote = c;
    } else if (c == '>') {
      return i;
    }
  }
  return null;
}

/// Drum element [element] named [name]: its `name` attribute (as the
/// firmware's writer stores it), else its `<name>` child (older files),
/// else a new `name` attribute.
String withDrumName(String element, String name) {
  final gt = _tagEnd(element, 0);
  if (gt == null) return element;
  final tag = element.substring(0, gt);
  final attr = RegExp(r'''(\sname\s*=\s*)(["'])(.*?)\2''', dotAll: true);
  final m = attr.firstMatch(tag);
  if (m != null) {
    return element.replaceRange(
      m.start,
      m.end,
      '${m.group(1)}${m.group(2)}$name${m.group(2)}',
    );
  }
  final child = RegExp(r'<name>([^<]*)</name>').firstMatch(element);
  if (child != null) {
    return element.replaceRange(child.start, child.end, '<name>$name</name>');
  }
  final nameEnd = RegExp(r'^<[\w]+').firstMatch(element)!.end;
  return element.replaceRange(nameEnd, nameEnd, ' name="$name"');
}

/// [base] numbered (`Snare 2`, `Snare 3` …) to the first name none of
/// [taken] has, compared without case as the firmware's rename does. A copy
/// of `Snare 2` is `Snare 3`; a longer number is the name's own (`TR 808`).
String freeDrumName(String base, Iterable<String> taken) {
  final used = {for (final t in taken) t.toUpperCase()};
  final stem = base.replaceFirst(RegExp(r' \d{1,2}$'), '');
  for (var n = 2; ; n++) {
    final next = '$stem $n';
    if (!used.contains(next.toUpperCase())) return next;
  }
}
