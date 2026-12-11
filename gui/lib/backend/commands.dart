import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;

/// The name command [kind] goes by on the wire: its `ToEngine` field name in
/// `proto/engine.proto` (`saveSound` is `save_sound`). An `ErrorReply`
/// carries it in `command`.
String commandName(pb.ToEngine_Kind kind) => kind.name.replaceAllMapped(
  RegExp('[A-Z]'),
  (m) => '_${m[0]!.toLowerCase()}',
);

final Map<String, pb.ToEngine_Kind> _byName = {
  for (final k in pb.ToEngine_Kind.values)
    if (k != pb.ToEngine_Kind.notSet) commandName(k): k,
};

extension ErrorReplyCommand on pb.ErrorReply {
  /// The command this error answers, or null for an error of a part of serve
  /// that isn't a command (`frame`, `parse`).
  pb.ToEngine_Kind? get answers => _byName[command];
}
