/// How a save (`SaveFlow`) or a send (`SendFlow`) ended.
enum FlowEnd {
  /// The file is saved, or on the Deluge.
  done,

  /// A file is at the path: ask the user, then call again with the answer.
  /// Save as over an own file asks Replace (spec-v2 §6.2); a send that finds
  /// the file on the Deluge asks Replace or Keep both (§7.2 step 2).
  clash,

  /// The Engine reported an error ([FlowOutcome.error]).
  failed,

  /// Nothing was sent: no sound or file, a check stopped it, or one is under
  /// way.
  refused,

  /// The Engine went away before it answered.
  abandoned,
}

/// The end of one save or send: how it ended, the card path it asked for,
/// and the error, if any.
abstract class FlowOutcome {
  const FlowOutcome(this.end, {this.path = '', this.error = ''});

  final FlowEnd end;

  /// The card path asked for.
  final String path;

  /// The Engine's error, or why nothing was sent.
  final String error;

  bool get ok => end == FlowEnd.done;
}
