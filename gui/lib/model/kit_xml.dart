/// A Kit file's drum elements, for "a copy of this drum" (spec-v2 §13.0):
/// the GUI copies drum i's element out of the Kit's XML (`GetSoundXml`),
/// gives it a name no other drum has, and adds it with `add_drum{xml}`.
/// `add_drum` doesn't check names (E52), so the copy must.
library;

/// The element of drum [index] (every drum counts, of any kind, in file
/// order: spec-v2 §13.1) in Kit file [xml], or null.
String? drumElementAt(String xml, int index) {
  final open = RegExp(r'<soundSources\s*>').firstMatch(xml);
  if (open == null || index < 0) return null;
  var i = open.end;
  var found = 0;
  while (true) {
    final lt = xml.indexOf('<', i);
    if (lt < 0) return null;
    if (xml.startsWith('</', lt)) return null; // </soundSources>
    if (xml.startsWith('<!--', lt)) {
      final end = xml.indexOf('-->', lt);
      if (end < 0) return null;
      i = end + 3;
      continue;
    }
    final end = _elementEnd(xml, lt);
    if (end == null) return null;
    if (found == index) return xml.substring(lt, end);
    found++;
    i = end;
  }
}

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
