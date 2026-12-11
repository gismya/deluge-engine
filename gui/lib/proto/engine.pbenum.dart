// This is a generated file - do not edit.
//
// Generated from engine.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

/// Single source of truth for the protocol version checked in Hello (spec §7.2, spec-v2 §10.1).
/// Requires an exact match; raise this when adding a new message kind (spec §7.6).
class ProtocolVersion extends $pb.ProtobufEnum {
  static const ProtocolVersion PROTOCOL_VERSION_UNSPECIFIED = ProtocolVersion._(
      0, _omitEnumNames ? '' : 'PROTOCOL_VERSION_UNSPECIFIED');

  /// 3: Kits in the editor (E52: EditKit, KitChanged, SoundOpened.drums). 4: samples (E53: ListFolder, FolderListing,
  /// GetWaveform, Waveform, ImportSample, SampleImported, OpenSound.kit_from_sample). 5: DX7 banks (E54: ListDx7Bank,
  /// Dx7Bank, LoadDx7Patch). 6: the slicer (E58:
  /// SliceSample, EditKit.set_drums, Audition.start_frame and end_frame)
  static const ProtocolVersion PROTOCOL_VERSION_CURRENT =
      ProtocolVersion._(6, _omitEnumNames ? '' : 'PROTOCOL_VERSION_CURRENT');

  static const $core.List<ProtocolVersion> values = <ProtocolVersion>[
    PROTOCOL_VERSION_UNSPECIFIED,
    PROTOCOL_VERSION_CURRENT,
  ];

  static final $core.Map<$core.int, ProtocolVersion> _byValue =
      $pb.ProtobufEnum.initByValue(values);
  static ProtocolVersion? valueOf($core.int value) => _byValue[value];

  const ProtocolVersion._(super.value, super.name);
}

/// What the reply means for the GUI, so it never has to read `message` (spec §7.7).
class ErrorReply_Reason extends $pb.ProtobufEnum {
  static const ErrorReply_Reason REASON_UNSPECIFIED =
      ErrorReply_Reason._(0, _omitEnumNames ? '' : 'REASON_UNSPECIFIED');
  static const ErrorReply_Reason REASON_CARD_RESTART =
      ErrorReply_Reason._(1, _omitEnumNames ? '' : 'REASON_CARD_RESTART');

  static const $core.List<ErrorReply_Reason> values = <ErrorReply_Reason>[
    REASON_UNSPECIFIED,
    REASON_CARD_RESTART,
  ];

  static final $core.List<ErrorReply_Reason?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 1);
  static ErrorReply_Reason? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const ErrorReply_Reason._(super.value, super.name);
}

class SendToDeluge_OnClash extends $pb.ProtobufEnum {
  static const SendToDeluge_OnClash ASK =
      SendToDeluge_OnClash._(0, _omitEnumNames ? '' : 'ASK');
  static const SendToDeluge_OnClash REPLACE =
      SendToDeluge_OnClash._(1, _omitEnumNames ? '' : 'REPLACE');
  static const SendToDeluge_OnClash KEEP_BOTH =
      SendToDeluge_OnClash._(2, _omitEnumNames ? '' : 'KEEP_BOTH');

  static const $core.List<SendToDeluge_OnClash> values = <SendToDeluge_OnClash>[
    ASK,
    REPLACE,
    KEEP_BOTH,
  ];

  static final $core.List<SendToDeluge_OnClash?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 2);
  static SendToDeluge_OnClash? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const SendToDeluge_OnClash._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');
