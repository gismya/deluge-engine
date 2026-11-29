import 'package:deluge_engine_gui/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

/// Below this width the picker sits under the screen instead of beside it
/// (spec §8).
const double kPickerBreakpoint = 900;

/// The open picker's width beside the screen.
const double kPickerWidth = 360;

/// Puts [picker] beside [main] at [kPickerBreakpoint] wide and over, and
/// under it below that, where the two share the height [mainFlex] to
/// [pickerFlex]. Setup uses it, and the Piece screen will (spec §8).
class PickerSplit extends StatelessWidget {
  const PickerSplit({
    super.key,
    required this.main,
    required this.picker,
    this.mainFlex = 1,
    this.pickerFlex = 1,
  });

  final Widget main;
  final Widget picker;
  final int mainFlex;
  final int pickerFlex;

  /// Whether a screen of [width] puts the picker underneath.
  static bool isNarrow(double width) => width < kPickerBreakpoint;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => isNarrow(box.maxWidth)
        ? Column(
            children: [
              Expanded(flex: mainFlex, child: main),
              const Hr(),
              Expanded(flex: pickerFlex, child: picker),
            ],
          )
        : Row(
            children: [
              Expanded(child: main),
              const Vr(),
              SizedBox(width: kPickerWidth, child: picker),
            ],
          ),
  );
}
