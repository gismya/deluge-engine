import 'package:deluge_engine_gui/backend/commands.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every ToEngine command goes by its proto field name', () {
    final fields = pb.ToEngine().info_.byIndex;
    expect(fields, hasLength(pb.ToEngine_Kind.values.length - 1));
    for (final f in fields) {
      final msg = pb.ToEngine()..setField(f.tagNumber, f.subBuilder!());
      expect(commandName(msg.whichKind()), f.protoName);
    }
  });

  test('an ErrorReply names the command it answers', () {
    pb.ToEngine_Kind? answers(String command) =>
        pb.ErrorReply(command: command).answers;
    expect(answers('save_sound'), pb.ToEngine_Kind.saveSound);
    expect(answers('send_to_deluge'), pb.ToEngine_Kind.sendToDeluge);
    expect(answers('get_sound_xml'), pb.ToEngine_Kind.getSoundXml);
    expect(answers('play'), pb.ToEngine_Kind.play);
    // A subsystem's error answers no command.
    expect(answers('frame'), isNull);
    expect(answers('parse'), isNull);
    expect(answers('saveSound'), isNull);
  });
}
