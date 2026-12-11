// This is a generated file - do not edit.
//
// Generated from engine.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports
// ignore_for_file: unused_import

import 'dart:convert' as $convert;
import 'dart:core' as $core;
import 'dart:typed_data' as $typed_data;

@$core.Deprecated('Use protocolVersionDescriptor instead')
const ProtocolVersion$json = {
  '1': 'ProtocolVersion',
  '2': [
    {'1': 'PROTOCOL_VERSION_UNSPECIFIED', '2': 0},
    {'1': 'PROTOCOL_VERSION_CURRENT', '2': 6},
  ],
};

/// Descriptor for `ProtocolVersion`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List protocolVersionDescriptor = $convert.base64Decode(
    'Cg9Qcm90b2NvbFZlcnNpb24SIAocUFJPVE9DT0xfVkVSU0lPTl9VTlNQRUNJRklFRBAAEhwKGF'
    'BST1RPQ09MX1ZFUlNJT05fQ1VSUkVOVBAG');

@$core.Deprecated('Use toEngineDescriptor instead')
const ToEngine$json = {
  '1': 'ToEngine',
  '2': [
    {
      '1': 'set_card',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SetCard',
      '9': 0,
      '10': 'setCard'
    },
    {
      '1': 'set_setup',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SetSetup',
      '9': 0,
      '10': 'setSetup'
    },
    {
      '1': 'audition',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Audition',
      '9': 0,
      '10': 'audition'
    },
    {
      '1': 'note',
      '3': 4,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Note',
      '9': 0,
      '10': 'note'
    },
    {
      '1': 'set_devices',
      '3': 5,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SetDevices',
      '9': 0,
      '10': 'setDevices'
    },
    {
      '1': 'shutdown',
      '3': 6,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Shutdown',
      '9': 0,
      '10': 'shutdown'
    },
    {
      '1': 'render_piece',
      '3': 7,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.RenderPiece',
      '9': 0,
      '10': 'renderPiece'
    },
    {
      '1': 'cancel_render',
      '3': 8,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.CancelRender',
      '9': 0,
      '10': 'cancelRender'
    },
    {
      '1': 'play',
      '3': 9,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Play',
      '9': 0,
      '10': 'play'
    },
    {
      '1': 'seek',
      '3': 10,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Seek',
      '9': 0,
      '10': 'seek'
    },
    {
      '1': 'stop',
      '3': 11,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Stop',
      '9': 0,
      '10': 'stop'
    },
    {
      '1': 'play_piece',
      '3': 12,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.PlayPiece',
      '9': 0,
      '10': 'playPiece'
    },
    {
      '1': 'stop_piece',
      '3': 13,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.StopPiece',
      '9': 0,
      '10': 'stopPiece'
    },
    {
      '1': 'open_sound',
      '3': 14,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.OpenSound',
      '9': 0,
      '10': 'openSound'
    },
    {
      '1': 'close_sound',
      '3': 15,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.CloseSound',
      '9': 0,
      '10': 'closeSound'
    },
    {
      '1': 'edit',
      '3': 16,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Edit',
      '9': 0,
      '10': 'edit'
    },
    {
      '1': 'get_sound_xml',
      '3': 17,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.GetSoundXml',
      '9': 0,
      '10': 'getSoundXml'
    },
    {
      '1': 'save_sound',
      '3': 18,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SaveSound',
      '9': 0,
      '10': 'saveSound'
    },
    {
      '1': 'send_to_deluge',
      '3': 19,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SendToDeluge',
      '9': 0,
      '10': 'sendToDeluge'
    },
    {
      '1': 'cancel_send',
      '3': 20,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.CancelSend',
      '9': 0,
      '10': 'cancelSend'
    },
    {
      '1': 'roll',
      '3': 21,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Roll',
      '9': 0,
      '10': 'roll'
    },
    {
      '1': 'edit_kit',
      '3': 22,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.EditKit',
      '9': 0,
      '10': 'editKit'
    },
    {
      '1': 'list_folder',
      '3': 23,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.ListFolder',
      '9': 0,
      '10': 'listFolder'
    },
    {
      '1': 'get_waveform',
      '3': 24,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.GetWaveform',
      '9': 0,
      '10': 'getWaveform'
    },
    {
      '1': 'import_sample',
      '3': 25,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.ImportSample',
      '9': 0,
      '10': 'importSample'
    },
    {
      '1': 'slice_sample',
      '3': 26,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SliceSample',
      '9': 0,
      '10': 'sliceSample'
    },
    {
      '1': 'list_dx7_bank',
      '3': 27,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.ListDx7Bank',
      '9': 0,
      '10': 'listDx7Bank'
    },
    {
      '1': 'load_dx7_patch',
      '3': 28,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.LoadDx7Patch',
      '9': 0,
      '10': 'loadDx7Patch'
    },
  ],
  '8': [
    {'1': 'kind'},
  ],
};

/// Descriptor for `ToEngine`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List toEngineDescriptor = $convert.base64Decode(
    'CghUb0VuZ2luZRI5CghzZXRfY2FyZBgBIAEoCzIcLmRlbHVnZS5lbmdpbmUucHJvdG8uU2V0Q2'
    'FyZEgAUgdzZXRDYXJkEjwKCXNldF9zZXR1cBgCIAEoCzIdLmRlbHVnZS5lbmdpbmUucHJvdG8u'
    'U2V0U2V0dXBIAFIIc2V0U2V0dXASOwoIYXVkaXRpb24YAyABKAsyHS5kZWx1Z2UuZW5naW5lLn'
    'Byb3RvLkF1ZGl0aW9uSABSCGF1ZGl0aW9uEi8KBG5vdGUYBCABKAsyGS5kZWx1Z2UuZW5naW5l'
    'LnByb3RvLk5vdGVIAFIEbm90ZRJCCgtzZXRfZGV2aWNlcxgFIAEoCzIfLmRlbHVnZS5lbmdpbm'
    'UucHJvdG8uU2V0RGV2aWNlc0gAUgpzZXREZXZpY2VzEjsKCHNodXRkb3duGAYgASgLMh0uZGVs'
    'dWdlLmVuZ2luZS5wcm90by5TaHV0ZG93bkgAUghzaHV0ZG93bhJFCgxyZW5kZXJfcGllY2UYBy'
    'ABKAsyIC5kZWx1Z2UuZW5naW5lLnByb3RvLlJlbmRlclBpZWNlSABSC3JlbmRlclBpZWNlEkgK'
    'DWNhbmNlbF9yZW5kZXIYCCABKAsyIS5kZWx1Z2UuZW5naW5lLnByb3RvLkNhbmNlbFJlbmRlck'
    'gAUgxjYW5jZWxSZW5kZXISLwoEcGxheRgJIAEoCzIZLmRlbHVnZS5lbmdpbmUucHJvdG8uUGxh'
    'eUgAUgRwbGF5Ei8KBHNlZWsYCiABKAsyGS5kZWx1Z2UuZW5naW5lLnByb3RvLlNlZWtIAFIEc2'
    'VlaxIvCgRzdG9wGAsgASgLMhkuZGVsdWdlLmVuZ2luZS5wcm90by5TdG9wSABSBHN0b3ASPwoK'
    'cGxheV9waWVjZRgMIAEoCzIeLmRlbHVnZS5lbmdpbmUucHJvdG8uUGxheVBpZWNlSABSCXBsYX'
    'lQaWVjZRI/CgpzdG9wX3BpZWNlGA0gASgLMh4uZGVsdWdlLmVuZ2luZS5wcm90by5TdG9wUGll'
    'Y2VIAFIJc3RvcFBpZWNlEj8KCm9wZW5fc291bmQYDiABKAsyHi5kZWx1Z2UuZW5naW5lLnByb3'
    'RvLk9wZW5Tb3VuZEgAUglvcGVuU291bmQSQgoLY2xvc2Vfc291bmQYDyABKAsyHy5kZWx1Z2Uu'
    'ZW5naW5lLnByb3RvLkNsb3NlU291bmRIAFIKY2xvc2VTb3VuZBIvCgRlZGl0GBAgASgLMhkuZG'
    'VsdWdlLmVuZ2luZS5wcm90by5FZGl0SABSBGVkaXQSRgoNZ2V0X3NvdW5kX3htbBgRIAEoCzIg'
    'LmRlbHVnZS5lbmdpbmUucHJvdG8uR2V0U291bmRYbWxIAFILZ2V0U291bmRYbWwSPwoKc2F2ZV'
    '9zb3VuZBgSIAEoCzIeLmRlbHVnZS5lbmdpbmUucHJvdG8uU2F2ZVNvdW5kSABSCXNhdmVTb3Vu'
    'ZBJJCg5zZW5kX3RvX2RlbHVnZRgTIAEoCzIhLmRlbHVnZS5lbmdpbmUucHJvdG8uU2VuZFRvRG'
    'VsdWdlSABSDHNlbmRUb0RlbHVnZRJCCgtjYW5jZWxfc2VuZBgUIAEoCzIfLmRlbHVnZS5lbmdp'
    'bmUucHJvdG8uQ2FuY2VsU2VuZEgAUgpjYW5jZWxTZW5kEi8KBHJvbGwYFSABKAsyGS5kZWx1Z2'
    'UuZW5naW5lLnByb3RvLlJvbGxIAFIEcm9sbBI5CghlZGl0X2tpdBgWIAEoCzIcLmRlbHVnZS5l'
    'bmdpbmUucHJvdG8uRWRpdEtpdEgAUgdlZGl0S2l0EkIKC2xpc3RfZm9sZGVyGBcgASgLMh8uZG'
    'VsdWdlLmVuZ2luZS5wcm90by5MaXN0Rm9sZGVySABSCmxpc3RGb2xkZXISRQoMZ2V0X3dhdmVm'
    'b3JtGBggASgLMiAuZGVsdWdlLmVuZ2luZS5wcm90by5HZXRXYXZlZm9ybUgAUgtnZXRXYXZlZm'
    '9ybRJICg1pbXBvcnRfc2FtcGxlGBkgASgLMiEuZGVsdWdlLmVuZ2luZS5wcm90by5JbXBvcnRT'
    'YW1wbGVIAFIMaW1wb3J0U2FtcGxlEkUKDHNsaWNlX3NhbXBsZRgaIAEoCzIgLmRlbHVnZS5lbm'
    'dpbmUucHJvdG8uU2xpY2VTYW1wbGVIAFILc2xpY2VTYW1wbGUSRgoNbGlzdF9keDdfYmFuaxgb'
    'IAEoCzIgLmRlbHVnZS5lbmdpbmUucHJvdG8uTGlzdER4N0JhbmtIAFILbGlzdER4N0JhbmsSSQ'
    'oObG9hZF9keDdfcGF0Y2gYHCABKAsyIS5kZWx1Z2UuZW5naW5lLnByb3RvLkxvYWREeDdQYXRj'
    'aEgAUgxsb2FkRHg3UGF0Y2hCBgoEa2luZA==');

@$core.Deprecated('Use fromEngineDescriptor instead')
const FromEngine$json = {
  '1': 'FromEngine',
  '2': [
    {
      '1': 'hello',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Hello',
      '9': 0,
      '10': 'hello'
    },
    {
      '1': 'heartbeat',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Heartbeat',
      '9': 0,
      '10': 'heartbeat'
    },
    {
      '1': 'card_status',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.CardStatus',
      '9': 0,
      '10': 'cardStatus'
    },
    {
      '1': 'catalog',
      '3': 4,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Catalog',
      '9': 0,
      '10': 'catalog'
    },
    {
      '1': 'genres',
      '3': 5,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Genres',
      '9': 0,
      '10': 'genres'
    },
    {
      '1': 'setup_applied',
      '3': 6,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SetupApplied',
      '9': 0,
      '10': 'setupApplied'
    },
    {
      '1': 'midi_activity',
      '3': 7,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.MidiActivity',
      '9': 0,
      '10': 'midiActivity'
    },
    {
      '1': 'devices',
      '3': 8,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Devices',
      '9': 0,
      '10': 'devices'
    },
    {
      '1': 'freeze',
      '3': 9,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Freeze',
      '9': 0,
      '10': 'freeze'
    },
    {
      '1': 'render_progress',
      '3': 10,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.RenderProgress',
      '9': 0,
      '10': 'renderProgress'
    },
    {
      '1': 'render_done',
      '3': 11,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.RenderDone',
      '9': 0,
      '10': 'renderDone'
    },
    {
      '1': 'render_failed',
      '3': 12,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.RenderFailed',
      '9': 0,
      '10': 'renderFailed'
    },
    {
      '1': 'position',
      '3': 13,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Position',
      '9': 0,
      '10': 'position'
    },
    {
      '1': 'error',
      '3': 14,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.ErrorReply',
      '9': 0,
      '10': 'error'
    },
    {
      '1': 'sound_opened',
      '3': 15,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SoundOpened',
      '9': 0,
      '10': 'soundOpened'
    },
    {
      '1': 'sound_changed',
      '3': 16,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SoundChanged',
      '9': 0,
      '10': 'soundChanged'
    },
    {
      '1': 'sound_xml',
      '3': 17,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SoundXml',
      '9': 0,
      '10': 'soundXml'
    },
    {
      '1': 'sound_saved',
      '3': 18,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SoundSaved',
      '9': 0,
      '10': 'soundSaved'
    },
    {
      '1': 'send_progress',
      '3': 19,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SendProgress',
      '9': 0,
      '10': 'sendProgress'
    },
    {
      '1': 'send_clash',
      '3': 20,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SendClash',
      '9': 0,
      '10': 'sendClash'
    },
    {
      '1': 'send_done',
      '3': 21,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SendDone',
      '9': 0,
      '10': 'sendDone'
    },
    {
      '1': 'templates',
      '3': 22,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Templates',
      '9': 0,
      '10': 'templates'
    },
    {
      '1': 'roll_done',
      '3': 23,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.RollDone',
      '9': 0,
      '10': 'rollDone'
    },
    {
      '1': 'roll_failed',
      '3': 24,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.RollFailed',
      '9': 0,
      '10': 'rollFailed'
    },
    {
      '1': 'kit_changed',
      '3': 25,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.KitChanged',
      '9': 0,
      '10': 'kitChanged'
    },
    {
      '1': 'folder_listing',
      '3': 26,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.FolderListing',
      '9': 0,
      '10': 'folderListing'
    },
    {
      '1': 'waveform',
      '3': 27,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Waveform',
      '9': 0,
      '10': 'waveform'
    },
    {
      '1': 'sample_imported',
      '3': 28,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SampleImported',
      '9': 0,
      '10': 'sampleImported'
    },
    {
      '1': 'dx7_bank',
      '3': 29,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Dx7Bank',
      '9': 0,
      '10': 'dx7Bank'
    },
  ],
  '8': [
    {'1': 'kind'},
  ],
};

/// Descriptor for `FromEngine`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fromEngineDescriptor = $convert.base64Decode(
    'CgpGcm9tRW5naW5lEjIKBWhlbGxvGAEgASgLMhouZGVsdWdlLmVuZ2luZS5wcm90by5IZWxsb0'
    'gAUgVoZWxsbxI+CgloZWFydGJlYXQYAiABKAsyHi5kZWx1Z2UuZW5naW5lLnByb3RvLkhlYXJ0'
    'YmVhdEgAUgloZWFydGJlYXQSQgoLY2FyZF9zdGF0dXMYAyABKAsyHy5kZWx1Z2UuZW5naW5lLn'
    'Byb3RvLkNhcmRTdGF0dXNIAFIKY2FyZFN0YXR1cxI4CgdjYXRhbG9nGAQgASgLMhwuZGVsdWdl'
    'LmVuZ2luZS5wcm90by5DYXRhbG9nSABSB2NhdGFsb2cSNQoGZ2VucmVzGAUgASgLMhsuZGVsdW'
    'dlLmVuZ2luZS5wcm90by5HZW5yZXNIAFIGZ2VucmVzEkgKDXNldHVwX2FwcGxpZWQYBiABKAsy'
    'IS5kZWx1Z2UuZW5naW5lLnByb3RvLlNldHVwQXBwbGllZEgAUgxzZXR1cEFwcGxpZWQSSAoNbW'
    'lkaV9hY3Rpdml0eRgHIAEoCzIhLmRlbHVnZS5lbmdpbmUucHJvdG8uTWlkaUFjdGl2aXR5SABS'
    'DG1pZGlBY3Rpdml0eRI4CgdkZXZpY2VzGAggASgLMhwuZGVsdWdlLmVuZ2luZS5wcm90by5EZX'
    'ZpY2VzSABSB2RldmljZXMSNQoGZnJlZXplGAkgASgLMhsuZGVsdWdlLmVuZ2luZS5wcm90by5G'
    'cmVlemVIAFIGZnJlZXplEk4KD3JlbmRlcl9wcm9ncmVzcxgKIAEoCzIjLmRlbHVnZS5lbmdpbm'
    'UucHJvdG8uUmVuZGVyUHJvZ3Jlc3NIAFIOcmVuZGVyUHJvZ3Jlc3MSQgoLcmVuZGVyX2RvbmUY'
    'CyABKAsyHy5kZWx1Z2UuZW5naW5lLnByb3RvLlJlbmRlckRvbmVIAFIKcmVuZGVyRG9uZRJICg'
    '1yZW5kZXJfZmFpbGVkGAwgASgLMiEuZGVsdWdlLmVuZ2luZS5wcm90by5SZW5kZXJGYWlsZWRI'
    'AFIMcmVuZGVyRmFpbGVkEjsKCHBvc2l0aW9uGA0gASgLMh0uZGVsdWdlLmVuZ2luZS5wcm90by'
    '5Qb3NpdGlvbkgAUghwb3NpdGlvbhI3CgVlcnJvchgOIAEoCzIfLmRlbHVnZS5lbmdpbmUucHJv'
    'dG8uRXJyb3JSZXBseUgAUgVlcnJvchJFCgxzb3VuZF9vcGVuZWQYDyABKAsyIC5kZWx1Z2UuZW'
    '5naW5lLnByb3RvLlNvdW5kT3BlbmVkSABSC3NvdW5kT3BlbmVkEkgKDXNvdW5kX2NoYW5nZWQY'
    'ECABKAsyIS5kZWx1Z2UuZW5naW5lLnByb3RvLlNvdW5kQ2hhbmdlZEgAUgxzb3VuZENoYW5nZW'
    'QSPAoJc291bmRfeG1sGBEgASgLMh0uZGVsdWdlLmVuZ2luZS5wcm90by5Tb3VuZFhtbEgAUghz'
    'b3VuZFhtbBJCCgtzb3VuZF9zYXZlZBgSIAEoCzIfLmRlbHVnZS5lbmdpbmUucHJvdG8uU291bm'
    'RTYXZlZEgAUgpzb3VuZFNhdmVkEkgKDXNlbmRfcHJvZ3Jlc3MYEyABKAsyIS5kZWx1Z2UuZW5n'
    'aW5lLnByb3RvLlNlbmRQcm9ncmVzc0gAUgxzZW5kUHJvZ3Jlc3MSPwoKc2VuZF9jbGFzaBgUIA'
    'EoCzIeLmRlbHVnZS5lbmdpbmUucHJvdG8uU2VuZENsYXNoSABSCXNlbmRDbGFzaBI8CglzZW5k'
    'X2RvbmUYFSABKAsyHS5kZWx1Z2UuZW5naW5lLnByb3RvLlNlbmREb25lSABSCHNlbmREb25lEj'
    '4KCXRlbXBsYXRlcxgWIAEoCzIeLmRlbHVnZS5lbmdpbmUucHJvdG8uVGVtcGxhdGVzSABSCXRl'
    'bXBsYXRlcxI8Cglyb2xsX2RvbmUYFyABKAsyHS5kZWx1Z2UuZW5naW5lLnByb3RvLlJvbGxEb2'
    '5lSABSCHJvbGxEb25lEkIKC3JvbGxfZmFpbGVkGBggASgLMh8uZGVsdWdlLmVuZ2luZS5wcm90'
    'by5Sb2xsRmFpbGVkSABSCnJvbGxGYWlsZWQSQgoLa2l0X2NoYW5nZWQYGSABKAsyHy5kZWx1Z2'
    'UuZW5naW5lLnByb3RvLktpdENoYW5nZWRIAFIKa2l0Q2hhbmdlZBJLCg5mb2xkZXJfbGlzdGlu'
    'ZxgaIAEoCzIiLmRlbHVnZS5lbmdpbmUucHJvdG8uRm9sZGVyTGlzdGluZ0gAUg1mb2xkZXJMaX'
    'N0aW5nEjsKCHdhdmVmb3JtGBsgASgLMh0uZGVsdWdlLmVuZ2luZS5wcm90by5XYXZlZm9ybUgA'
    'Ugh3YXZlZm9ybRJOCg9zYW1wbGVfaW1wb3J0ZWQYHCABKAsyIy5kZWx1Z2UuZW5naW5lLnByb3'
    'RvLlNhbXBsZUltcG9ydGVkSABSDnNhbXBsZUltcG9ydGVkEjkKCGR4N19iYW5rGB0gASgLMhwu'
    'ZGVsdWdlLmVuZ2luZS5wcm90by5EeDdCYW5rSABSB2R4N0JhbmtCBgoEa2luZA==');

@$core.Deprecated('Use setCardDescriptor instead')
const SetCard$json = {
  '1': 'SetCard',
  '2': [
    {'1': 'folder', '3': 1, '4': 1, '5': 9, '10': 'folder'},
  ],
};

/// Descriptor for `SetCard`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List setCardDescriptor =
    $convert.base64Decode('CgdTZXRDYXJkEhYKBmZvbGRlchgBIAEoCVIGZm9sZGVy');

@$core.Deprecated('Use setupBindingDescriptor instead')
const SetupBinding$json = {
  '1': 'SetupBinding',
  '2': [
    {'1': 'channel', '3': 1, '4': 1, '5': 13, '10': 'channel'},
    {'1': 'path', '3': 2, '4': 1, '5': 9, '10': 'path'},
  ],
};

/// Descriptor for `SetupBinding`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List setupBindingDescriptor = $convert.base64Decode(
    'CgxTZXR1cEJpbmRpbmcSGAoHY2hhbm5lbBgBIAEoDVIHY2hhbm5lbBISCgRwYXRoGAIgASgJUg'
    'RwYXRo');

@$core.Deprecated('Use setSetupDescriptor instead')
const SetSetup$json = {
  '1': 'SetSetup',
  '2': [
    {
      '1': 'bindings',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SetupBinding',
      '10': 'bindings'
    },
    {'1': 'fx_song', '3': 2, '4': 1, '5': 9, '10': 'fxSong'},
    {'1': 'editor_channel', '3': 3, '4': 1, '5': 13, '10': 'editorChannel'},
  ],
};

/// Descriptor for `SetSetup`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List setSetupDescriptor = $convert.base64Decode(
    'CghTZXRTZXR1cBI9CghiaW5kaW5ncxgBIAMoCzIhLmRlbHVnZS5lbmdpbmUucHJvdG8uU2V0dX'
    'BCaW5kaW5nUghiaW5kaW5ncxIXCgdmeF9zb25nGAIgASgJUgZmeFNvbmcSJQoOZWRpdG9yX2No'
    'YW5uZWwYAyABKA1SDWVkaXRvckNoYW5uZWw=');

@$core.Deprecated('Use auditionDescriptor instead')
const Audition$json = {
  '1': 'Audition',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {'1': 'note', '3': 2, '4': 1, '5': 13, '10': 'note'},
    {'1': 'velocity', '3': 3, '4': 1, '5': 13, '10': 'velocity'},
    {'1': 'ms', '3': 4, '4': 1, '5': 13, '10': 'ms'},
    {'1': 'start_frame', '3': 5, '4': 1, '5': 13, '10': 'startFrame'},
    {'1': 'end_frame', '3': 6, '4': 1, '5': 13, '10': 'endFrame'},
  ],
};

/// Descriptor for `Audition`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List auditionDescriptor = $convert.base64Decode(
    'CghBdWRpdGlvbhISCgRwYXRoGAEgASgJUgRwYXRoEhIKBG5vdGUYAiABKA1SBG5vdGUSGgoIdm'
    'Vsb2NpdHkYAyABKA1SCHZlbG9jaXR5Eg4KAm1zGAQgASgNUgJtcxIfCgtzdGFydF9mcmFtZRgF'
    'IAEoDVIKc3RhcnRGcmFtZRIbCgllbmRfZnJhbWUYBiABKA1SCGVuZEZyYW1l');

@$core.Deprecated('Use noteDescriptor instead')
const Note$json = {
  '1': 'Note',
  '2': [
    {'1': 'channel', '3': 1, '4': 1, '5': 13, '10': 'channel'},
    {'1': 'note', '3': 2, '4': 1, '5': 13, '10': 'note'},
    {'1': 'velocity', '3': 3, '4': 1, '5': 13, '10': 'velocity'},
    {'1': 'on', '3': 4, '4': 1, '5': 8, '10': 'on'},
  ],
};

/// Descriptor for `Note`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List noteDescriptor = $convert.base64Decode(
    'CgROb3RlEhgKB2NoYW5uZWwYASABKA1SB2NoYW5uZWwSEgoEbm90ZRgCIAEoDVIEbm90ZRIaCg'
    'h2ZWxvY2l0eRgDIAEoDVIIdmVsb2NpdHkSDgoCb24YBCABKAhSAm9u');

@$core.Deprecated('Use setDevicesDescriptor instead')
const SetDevices$json = {
  '1': 'SetDevices',
  '2': [
    {'1': 'audio_output', '3': 1, '4': 1, '5': 9, '10': 'audioOutput'},
    {'1': 'midi_inputs', '3': 2, '4': 3, '5': 9, '10': 'midiInputs'},
    {'1': 'deluge_port', '3': 3, '4': 1, '5': 9, '10': 'delugePort'},
  ],
};

/// Descriptor for `SetDevices`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List setDevicesDescriptor = $convert.base64Decode(
    'CgpTZXREZXZpY2VzEiEKDGF1ZGlvX291dHB1dBgBIAEoCVILYXVkaW9PdXRwdXQSHwoLbWlkaV'
    '9pbnB1dHMYAiADKAlSCm1pZGlJbnB1dHMSHwoLZGVsdWdlX3BvcnQYAyABKAlSCmRlbHVnZVBv'
    'cnQ=');

@$core.Deprecated('Use shutdownDescriptor instead')
const Shutdown$json = {
  '1': 'Shutdown',
};

/// Descriptor for `Shutdown`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List shutdownDescriptor =
    $convert.base64Decode('CghTaHV0ZG93bg==');

@$core.Deprecated('Use soundPickXmlDescriptor instead')
const SoundPickXml$json = {
  '1': 'SoundPickXml',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {'1': 'xml', '3': 2, '4': 1, '5': 9, '10': 'xml'},
  ],
};

/// Descriptor for `SoundPickXml`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List soundPickXmlDescriptor = $convert.base64Decode(
    'CgxTb3VuZFBpY2tYbWwSEgoEbmFtZRgBIAEoCVIEbmFtZRIQCgN4bWwYAiABKAlSA3htbA==');

@$core.Deprecated('Use soundPickEditorDescriptor instead')
const SoundPickEditor$json = {
  '1': 'SoundPickEditor',
};

/// Descriptor for `SoundPickEditor`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List soundPickEditorDescriptor =
    $convert.base64Decode('Cg9Tb3VuZFBpY2tFZGl0b3I=');

@$core.Deprecated('Use soundPickDescriptor instead')
const SoundPick$json = {
  '1': 'SoundPick',
  '2': [
    {'1': 'part', '3': 1, '4': 1, '5': 13, '9': 0, '10': 'part'},
    {'1': 'lane', '3': 2, '4': 1, '5': 13, '9': 0, '10': 'lane'},
    {'1': 'path', '3': 3, '4': 1, '5': 9, '9': 1, '10': 'path'},
    {
      '1': 'xml',
      '3': 4,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SoundPickXml',
      '9': 1,
      '10': 'xml'
    },
    {
      '1': 'editor',
      '3': 5,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SoundPickEditor',
      '9': 1,
      '10': 'editor'
    },
  ],
  '8': [
    {'1': 'target'},
    {'1': 'sound'},
  ],
};

/// Descriptor for `SoundPick`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List soundPickDescriptor = $convert.base64Decode(
    'CglTb3VuZFBpY2sSFAoEcGFydBgBIAEoDUgAUgRwYXJ0EhQKBGxhbmUYAiABKA1IAFIEbGFuZR'
    'IUCgRwYXRoGAMgASgJSAFSBHBhdGgSNQoDeG1sGAQgASgLMiEuZGVsdWdlLmVuZ2luZS5wcm90'
    'by5Tb3VuZFBpY2tYbWxIAVIDeG1sEj4KBmVkaXRvchgFIAEoCzIkLmRlbHVnZS5lbmdpbmUucH'
    'JvdG8uU291bmRQaWNrRWRpdG9ySAFSBmVkaXRvckIICgZ0YXJnZXRCBwoFc291bmQ=');

@$core.Deprecated('Use recipeDescriptor instead')
const Recipe$json = {
  '1': 'Recipe',
  '2': [
    {'1': 'genre', '3': 1, '4': 1, '5': 9, '10': 'genre'},
    {'1': 'seed', '3': 2, '4': 1, '5': 13, '10': 'seed'},
    {
      '1': 'entropy',
      '3': 3,
      '4': 1,
      '5': 13,
      '9': 0,
      '10': 'entropy',
      '17': true
    },
    {'1': 'macros', '3': 4, '4': 3, '5': 5, '10': 'macros'},
    {'1': 'tempo', '3': 5, '4': 1, '5': 1, '9': 1, '10': 'tempo', '17': true},
    {'1': 'key', '3': 6, '4': 1, '5': 13, '9': 2, '10': 'key', '17': true},
    {'1': 'scale', '3': 7, '4': 1, '5': 13, '9': 3, '10': 'scale', '17': true},
    {'1': 'swing', '3': 8, '4': 1, '5': 5, '9': 4, '10': 'swing', '17': true},
    {
      '1': 'picks',
      '3': 9,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SoundPick',
      '10': 'picks'
    },
    {
      '1': 'scale_name',
      '3': 10,
      '4': 1,
      '5': 9,
      '9': 5,
      '10': 'scaleName',
      '17': true
    },
  ],
  '8': [
    {'1': '_entropy'},
    {'1': '_tempo'},
    {'1': '_key'},
    {'1': '_scale'},
    {'1': '_swing'},
    {'1': '_scale_name'},
  ],
};

/// Descriptor for `Recipe`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List recipeDescriptor = $convert.base64Decode(
    'CgZSZWNpcGUSFAoFZ2VucmUYASABKAlSBWdlbnJlEhIKBHNlZWQYAiABKA1SBHNlZWQSHQoHZW'
    '50cm9weRgDIAEoDUgAUgdlbnRyb3B5iAEBEhYKBm1hY3JvcxgEIAMoBVIGbWFjcm9zEhkKBXRl'
    'bXBvGAUgASgBSAFSBXRlbXBviAEBEhUKA2tleRgGIAEoDUgCUgNrZXmIAQESGQoFc2NhbGUYBy'
    'ABKA1IA1IFc2NhbGWIAQESGQoFc3dpbmcYCCABKAVIBFIFc3dpbmeIAQESNAoFcGlja3MYCSAD'
    'KAsyHi5kZWx1Z2UuZW5naW5lLnByb3RvLlNvdW5kUGlja1IFcGlja3MSIgoKc2NhbGVfbmFtZR'
    'gKIAEoCUgFUglzY2FsZU5hbWWIAQFCCgoIX2VudHJvcHlCCAoGX3RlbXBvQgYKBF9rZXlCCAoG'
    'X3NjYWxlQggKBl9zd2luZ0INCgtfc2NhbGVfbmFtZQ==');

@$core.Deprecated('Use renderPieceDescriptor instead')
const RenderPiece$json = {
  '1': 'RenderPiece',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {
      '1': 'recipe',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Recipe',
      '10': 'recipe'
    },
    {'1': 'length_s', '3': 3, '4': 1, '5': 1, '10': 'lengthS'},
    {'1': 'wav_path', '3': 4, '4': 1, '5': 9, '10': 'wavPath'},
  ],
};

/// Descriptor for `RenderPiece`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List renderPieceDescriptor = $convert.base64Decode(
    'CgtSZW5kZXJQaWVjZRIOCgJpZBgBIAEoCVICaWQSMwoGcmVjaXBlGAIgASgLMhsuZGVsdWdlLm'
    'VuZ2luZS5wcm90by5SZWNpcGVSBnJlY2lwZRIZCghsZW5ndGhfcxgDIAEoAVIHbGVuZ3RoUxIZ'
    'Cgh3YXZfcGF0aBgEIAEoCVIHd2F2UGF0aA==');

@$core.Deprecated('Use cancelRenderDescriptor instead')
const CancelRender$json = {
  '1': 'CancelRender',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
  ],
};

/// Descriptor for `CancelRender`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List cancelRenderDescriptor =
    $convert.base64Decode('CgxDYW5jZWxSZW5kZXISDgoCaWQYASABKAlSAmlk');

@$core.Deprecated('Use playDescriptor instead')
const Play$json = {
  '1': 'Play',
  '2': [
    {'1': 'wav_path', '3': 1, '4': 1, '5': 9, '10': 'wavPath'},
    {'1': 'position_s', '3': 2, '4': 1, '5': 1, '10': 'positionS'},
  ],
};

/// Descriptor for `Play`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List playDescriptor = $convert.base64Decode(
    'CgRQbGF5EhkKCHdhdl9wYXRoGAEgASgJUgd3YXZQYXRoEh0KCnBvc2l0aW9uX3MYAiABKAFSCX'
    'Bvc2l0aW9uUw==');

@$core.Deprecated('Use seekDescriptor instead')
const Seek$json = {
  '1': 'Seek',
  '2': [
    {'1': 'position_s', '3': 1, '4': 1, '5': 1, '10': 'positionS'},
  ],
};

/// Descriptor for `Seek`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List seekDescriptor = $convert
    .base64Decode('CgRTZWVrEh0KCnBvc2l0aW9uX3MYASABKAFSCXBvc2l0aW9uUw==');

@$core.Deprecated('Use stopDescriptor instead')
const Stop$json = {
  '1': 'Stop',
};

/// Descriptor for `Stop`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List stopDescriptor = $convert.base64Decode('CgRTdG9w');

@$core.Deprecated('Use playPieceDescriptor instead')
const PlayPiece$json = {
  '1': 'PlayPiece',
  '2': [
    {
      '1': 'recipe',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Recipe',
      '10': 'recipe'
    },
  ],
};

/// Descriptor for `PlayPiece`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List playPieceDescriptor = $convert.base64Decode(
    'CglQbGF5UGllY2USMwoGcmVjaXBlGAEgASgLMhsuZGVsdWdlLmVuZ2luZS5wcm90by5SZWNpcG'
    'VSBnJlY2lwZQ==');

@$core.Deprecated('Use stopPieceDescriptor instead')
const StopPiece$json = {
  '1': 'StopPiece',
};

/// Descriptor for `StopPiece`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List stopPieceDescriptor =
    $convert.base64Decode('CglTdG9wUGllY2U=');

@$core.Deprecated('Use helloDescriptor instead')
const Hello$json = {
  '1': 'Hello',
  '2': [
    {'1': 'protocol_version', '3': 1, '4': 1, '5': 13, '10': 'protocolVersion'},
    {'1': 'engine_version', '3': 2, '4': 1, '5': 9, '10': 'engineVersion'},
    {'1': 'firmware_commit', '3': 3, '4': 1, '5': 9, '10': 'firmwareCommit'},
    {'1': 'capabilities', '3': 4, '4': 3, '5': 9, '10': 'capabilities'},
  ],
};

/// Descriptor for `Hello`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List helloDescriptor = $convert.base64Decode(
    'CgVIZWxsbxIpChBwcm90b2NvbF92ZXJzaW9uGAEgASgNUg9wcm90b2NvbFZlcnNpb24SJQoOZW'
    '5naW5lX3ZlcnNpb24YAiABKAlSDWVuZ2luZVZlcnNpb24SJwoPZmlybXdhcmVfY29tbWl0GAMg'
    'ASgJUg5maXJtd2FyZUNvbW1pdBIiCgxjYXBhYmlsaXRpZXMYBCADKAlSDGNhcGFiaWxpdGllcw'
    '==');

@$core.Deprecated('Use heartbeatDescriptor instead')
const Heartbeat$json = {
  '1': 'Heartbeat',
  '2': [
    {'1': 'voices', '3': 1, '4': 1, '5': 13, '10': 'voices'},
    {'1': 'cpu_load', '3': 2, '4': 1, '5': 2, '10': 'cpuLoad'},
    {'1': 'underruns', '3': 3, '4': 1, '5': 4, '10': 'underruns'},
  ],
};

/// Descriptor for `Heartbeat`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List heartbeatDescriptor = $convert.base64Decode(
    'CglIZWFydGJlYXQSFgoGdm9pY2VzGAEgASgNUgZ2b2ljZXMSGQoIY3B1X2xvYWQYAiABKAJSB2'
    'NwdUxvYWQSHAoJdW5kZXJydW5zGAMgASgEUgl1bmRlcnJ1bnM=');

@$core.Deprecated('Use cardProgressDescriptor instead')
const CardProgress$json = {
  '1': 'CardProgress',
  '2': [
    {'1': 'done', '3': 1, '4': 1, '5': 13, '10': 'done'},
    {'1': 'total', '3': 2, '4': 1, '5': 13, '10': 'total'},
  ],
};

/// Descriptor for `CardProgress`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List cardProgressDescriptor = $convert.base64Decode(
    'CgxDYXJkUHJvZ3Jlc3MSEgoEZG9uZRgBIAEoDVIEZG9uZRIUCgV0b3RhbBgCIAEoDVIFdG90YW'
    'w=');

@$core.Deprecated('Use cardReadyDescriptor instead')
const CardReady$json = {
  '1': 'CardReady',
};

/// Descriptor for `CardReady`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List cardReadyDescriptor =
    $convert.base64Decode('CglDYXJkUmVhZHk=');

@$core.Deprecated('Use cardErrorDescriptor instead')
const CardError$json = {
  '1': 'CardError',
  '2': [
    {'1': 'text', '3': 1, '4': 1, '5': 9, '10': 'text'},
  ],
};

/// Descriptor for `CardError`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List cardErrorDescriptor =
    $convert.base64Decode('CglDYXJkRXJyb3ISEgoEdGV4dBgBIAEoCVIEdGV4dA==');

@$core.Deprecated('Use cardStatusDescriptor instead')
const CardStatus$json = {
  '1': 'CardStatus',
  '2': [
    {
      '1': 'progress',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.CardProgress',
      '9': 0,
      '10': 'progress'
    },
    {
      '1': 'ready',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.CardReady',
      '9': 0,
      '10': 'ready'
    },
    {
      '1': 'error',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.CardError',
      '9': 0,
      '10': 'error'
    },
  ],
  '8': [
    {'1': 'state'},
  ],
};

/// Descriptor for `CardStatus`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List cardStatusDescriptor = $convert.base64Decode(
    'CgpDYXJkU3RhdHVzEj8KCHByb2dyZXNzGAEgASgLMiEuZGVsdWdlLmVuZ2luZS5wcm90by5DYX'
    'JkUHJvZ3Jlc3NIAFIIcHJvZ3Jlc3MSNgoFcmVhZHkYAiABKAsyHi5kZWx1Z2UuZW5naW5lLnBy'
    'b3RvLkNhcmRSZWFkeUgAUgVyZWFkeRI2CgVlcnJvchgDIAEoCzIeLmRlbHVnZS5lbmdpbmUucH'
    'JvdG8uQ2FyZEVycm9ySABSBWVycm9yQgcKBXN0YXRl');

@$core.Deprecated('Use presetEntryDescriptor instead')
const PresetEntry$json = {
  '1': 'PresetEntry',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {'1': 'name', '3': 2, '4': 1, '5': 9, '10': 'name'},
  ],
};

/// Descriptor for `PresetEntry`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List presetEntryDescriptor = $convert.base64Decode(
    'CgtQcmVzZXRFbnRyeRISCgRwYXRoGAEgASgJUgRwYXRoEhIKBG5hbWUYAiABKAlSBG5hbWU=');

@$core.Deprecated('Use catalogDescriptor instead')
const Catalog$json = {
  '1': 'Catalog',
  '2': [
    {
      '1': 'synths',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.PresetEntry',
      '10': 'synths'
    },
    {
      '1': 'kits',
      '3': 2,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.PresetEntry',
      '10': 'kits'
    },
    {
      '1': 'songs',
      '3': 3,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.PresetEntry',
      '10': 'songs'
    },
  ],
};

/// Descriptor for `Catalog`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List catalogDescriptor = $convert.base64Decode(
    'CgdDYXRhbG9nEjgKBnN5bnRocxgBIAMoCzIgLmRlbHVnZS5lbmdpbmUucHJvdG8uUHJlc2V0RW'
    '50cnlSBnN5bnRocxI0CgRraXRzGAIgAygLMiAuZGVsdWdlLmVuZ2luZS5wcm90by5QcmVzZXRF'
    'bnRyeVIEa2l0cxI2CgVzb25ncxgDIAMoCzIgLmRlbHVnZS5lbmdpbmUucHJvdG8uUHJlc2V0RW'
    '50cnlSBXNvbmdz');

@$core.Deprecated('Use paletteEntryDescriptor instead')
const PaletteEntry$json = {
  '1': 'PaletteEntry',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {'1': 'weight', '3': 2, '4': 1, '5': 13, '10': 'weight'},
  ],
};

/// Descriptor for `PaletteEntry`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List paletteEntryDescriptor = $convert.base64Decode(
    'CgxQYWxldHRlRW50cnkSEgoEcGF0aBgBIAEoCVIEcGF0aBIWCgZ3ZWlnaHQYAiABKA1SBndlaW'
    'dodA==');

@$core.Deprecated('Use laneInfoDescriptor instead')
const LaneInfo$json = {
  '1': 'LaneInfo',
  '2': [
    {'1': 'index', '3': 1, '4': 1, '5': 13, '10': 'index'},
    {'1': 'name', '3': 2, '4': 1, '5': 9, '10': 'name'},
    {
      '1': 'palette',
      '3': 3,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.PaletteEntry',
      '10': 'palette'
    },
  ],
};

/// Descriptor for `LaneInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List laneInfoDescriptor = $convert.base64Decode(
    'CghMYW5lSW5mbxIUCgVpbmRleBgBIAEoDVIFaW5kZXgSEgoEbmFtZRgCIAEoCVIEbmFtZRI7Cg'
    'dwYWxldHRlGAMgAygLMiEuZGVsdWdlLmVuZ2luZS5wcm90by5QYWxldHRlRW50cnlSB3BhbGV0'
    'dGU=');

@$core.Deprecated('Use partInfoDescriptor instead')
const PartInfo$json = {
  '1': 'PartInfo',
  '2': [
    {'1': 'index', '3': 1, '4': 1, '5': 13, '10': 'index'},
    {'1': 'name', '3': 2, '4': 1, '5': 9, '10': 'name'},
    {'1': 'role', '3': 3, '4': 1, '5': 9, '10': 'role'},
    {
      '1': 'palette',
      '3': 4,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.PaletteEntry',
      '10': 'palette'
    },
    {
      '1': 'lanes',
      '3': 5,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.LaneInfo',
      '10': 'lanes'
    },
  ],
};

/// Descriptor for `PartInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List partInfoDescriptor = $convert.base64Decode(
    'CghQYXJ0SW5mbxIUCgVpbmRleBgBIAEoDVIFaW5kZXgSEgoEbmFtZRgCIAEoCVIEbmFtZRISCg'
    'Ryb2xlGAMgASgJUgRyb2xlEjsKB3BhbGV0dGUYBCADKAsyIS5kZWx1Z2UuZW5naW5lLnByb3Rv'
    'LlBhbGV0dGVFbnRyeVIHcGFsZXR0ZRIzCgVsYW5lcxgFIAMoCzIdLmRlbHVnZS5lbmdpbmUucH'
    'JvdG8uTGFuZUluZm9SBWxhbmVz');

@$core.Deprecated('Use genreInfoDescriptor instead')
const GenreInfo$json = {
  '1': 'GenreInfo',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'name', '3': 2, '4': 1, '5': 9, '10': 'name'},
    {
      '1': 'parts',
      '3': 3,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.PartInfo',
      '10': 'parts'
    },
  ],
};

/// Descriptor for `GenreInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List genreInfoDescriptor = $convert.base64Decode(
    'CglHZW5yZUluZm8SDgoCaWQYASABKAlSAmlkEhIKBG5hbWUYAiABKAlSBG5hbWUSMwoFcGFydH'
    'MYAyADKAsyHS5kZWx1Z2UuZW5naW5lLnByb3RvLlBhcnRJbmZvUgVwYXJ0cw==');

@$core.Deprecated('Use genresDescriptor instead')
const Genres$json = {
  '1': 'Genres',
  '2': [
    {
      '1': 'genres',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.GenreInfo',
      '10': 'genres'
    },
  ],
};

/// Descriptor for `Genres`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List genresDescriptor = $convert.base64Decode(
    'CgZHZW5yZXMSNgoGZ2VucmVzGAEgAygLMh4uZGVsdWdlLmVuZ2luZS5wcm90by5HZW5yZUluZm'
    '9SBmdlbnJlcw==');

@$core.Deprecated('Use bindingResultDescriptor instead')
const BindingResult$json = {
  '1': 'BindingResult',
  '2': [
    {'1': 'channel', '3': 1, '4': 1, '5': 13, '10': 'channel'},
    {'1': 'ok', '3': 2, '4': 1, '5': 8, '10': 'ok'},
    {'1': 'error', '3': 3, '4': 1, '5': 9, '10': 'error'},
  ],
};

/// Descriptor for `BindingResult`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List bindingResultDescriptor = $convert.base64Decode(
    'Cg1CaW5kaW5nUmVzdWx0EhgKB2NoYW5uZWwYASABKA1SB2NoYW5uZWwSDgoCb2sYAiABKAhSAm'
    '9rEhQKBWVycm9yGAMgASgJUgVlcnJvcg==');

@$core.Deprecated('Use fxSongResultDescriptor instead')
const FxSongResult$json = {
  '1': 'FxSongResult',
  '2': [
    {'1': 'ok', '3': 1, '4': 1, '5': 8, '10': 'ok'},
    {'1': 'error', '3': 2, '4': 1, '5': 9, '10': 'error'},
  ],
};

/// Descriptor for `FxSongResult`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fxSongResultDescriptor = $convert.base64Decode(
    'CgxGeFNvbmdSZXN1bHQSDgoCb2sYASABKAhSAm9rEhQKBWVycm9yGAIgASgJUgVlcnJvcg==');

@$core.Deprecated('Use setupAppliedDescriptor instead')
const SetupApplied$json = {
  '1': 'SetupApplied',
  '2': [
    {
      '1': 'results',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.BindingResult',
      '10': 'results'
    },
    {
      '1': 'fx_song_result',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.FxSongResult',
      '10': 'fxSongResult'
    },
    {'1': 'editor_channel', '3': 3, '4': 1, '5': 13, '10': 'editorChannel'},
    {
      '1': 'editor_all_channels',
      '3': 4,
      '4': 1,
      '5': 8,
      '10': 'editorAllChannels'
    },
  ],
};

/// Descriptor for `SetupApplied`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List setupAppliedDescriptor = $convert.base64Decode(
    'CgxTZXR1cEFwcGxpZWQSPAoHcmVzdWx0cxgBIAMoCzIiLmRlbHVnZS5lbmdpbmUucHJvdG8uQm'
    'luZGluZ1Jlc3VsdFIHcmVzdWx0cxJHCg5meF9zb25nX3Jlc3VsdBgCIAEoCzIhLmRlbHVnZS5l'
    'bmdpbmUucHJvdG8uRnhTb25nUmVzdWx0UgxmeFNvbmdSZXN1bHQSJQoOZWRpdG9yX2NoYW5uZW'
    'wYAyABKA1SDWVkaXRvckNoYW5uZWwSLgoTZWRpdG9yX2FsbF9jaGFubmVscxgEIAEoCFIRZWRp'
    'dG9yQWxsQ2hhbm5lbHM=');

@$core.Deprecated('Use midiActivityDescriptor instead')
const MidiActivity$json = {
  '1': 'MidiActivity',
  '2': [
    {'1': 'channel', '3': 1, '4': 1, '5': 13, '10': 'channel'},
  ],
};

/// Descriptor for `MidiActivity`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List midiActivityDescriptor = $convert
    .base64Decode('CgxNaWRpQWN0aXZpdHkSGAoHY2hhbm5lbBgBIAEoDVIHY2hhbm5lbA==');

@$core.Deprecated('Use devicesDescriptor instead')
const Devices$json = {
  '1': 'Devices',
  '2': [
    {'1': 'audio_outputs', '3': 1, '4': 3, '5': 9, '10': 'audioOutputs'},
    {'1': 'midi_inputs', '3': 2, '4': 3, '5': 9, '10': 'midiInputs'},
    {'1': 'deluge_ports', '3': 3, '4': 3, '5': 9, '10': 'delugePorts'},
  ],
};

/// Descriptor for `Devices`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List devicesDescriptor = $convert.base64Decode(
    'CgdEZXZpY2VzEiMKDWF1ZGlvX291dHB1dHMYASADKAlSDGF1ZGlvT3V0cHV0cxIfCgttaWRpX2'
    'lucHV0cxgCIAMoCVIKbWlkaUlucHV0cxIhCgxkZWx1Z2VfcG9ydHMYAyADKAlSC2RlbHVnZVBv'
    'cnRz');

@$core.Deprecated('Use freezeDescriptor instead')
const Freeze$json = {
  '1': 'Freeze',
  '2': [
    {'1': 'code', '3': 1, '4': 1, '5': 9, '10': 'code'},
    {'1': 'message', '3': 2, '4': 1, '5': 9, '10': 'message'},
    {'1': 'loaded', '3': 3, '4': 1, '5': 9, '10': 'loaded'},
  ],
};

/// Descriptor for `Freeze`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List freezeDescriptor = $convert.base64Decode(
    'CgZGcmVlemUSEgoEY29kZRgBIAEoCVIEY29kZRIYCgdtZXNzYWdlGAIgASgJUgdtZXNzYWdlEh'
    'YKBmxvYWRlZBgDIAEoCVIGbG9hZGVk');

@$core.Deprecated('Use errorReplyDescriptor instead')
const ErrorReply$json = {
  '1': 'ErrorReply',
  '2': [
    {'1': 'command', '3': 1, '4': 1, '5': 9, '10': 'command'},
    {'1': 'message', '3': 2, '4': 1, '5': 9, '10': 'message'},
    {
      '1': 'reason',
      '3': 3,
      '4': 1,
      '5': 14,
      '6': '.deluge.engine.proto.ErrorReply.Reason',
      '10': 'reason'
    },
  ],
  '4': [ErrorReply_Reason$json],
};

@$core.Deprecated('Use errorReplyDescriptor instead')
const ErrorReply_Reason$json = {
  '1': 'Reason',
  '2': [
    {'1': 'REASON_UNSPECIFIED', '2': 0},
    {'1': 'REASON_CARD_RESTART', '2': 1},
  ],
};

/// Descriptor for `ErrorReply`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List errorReplyDescriptor = $convert.base64Decode(
    'CgpFcnJvclJlcGx5EhgKB2NvbW1hbmQYASABKAlSB2NvbW1hbmQSGAoHbWVzc2FnZRgCIAEoCV'
    'IHbWVzc2FnZRI+CgZyZWFzb24YAyABKA4yJi5kZWx1Z2UuZW5naW5lLnByb3RvLkVycm9yUmVw'
    'bHkuUmVhc29uUgZyZWFzb24iOQoGUmVhc29uEhYKElJFQVNPTl9VTlNQRUNJRklFRBAAEhcKE1'
    'JFQVNPTl9DQVJEX1JFU1RBUlQQAQ==');

@$core.Deprecated('Use renderProgressDescriptor instead')
const RenderProgress$json = {
  '1': 'RenderProgress',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'done_s', '3': 2, '4': 1, '5': 1, '10': 'doneS'},
    {'1': 'total_s', '3': 3, '4': 1, '5': 1, '10': 'totalS'},
  ],
};

/// Descriptor for `RenderProgress`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List renderProgressDescriptor = $convert.base64Decode(
    'Cg5SZW5kZXJQcm9ncmVzcxIOCgJpZBgBIAEoCVICaWQSFQoGZG9uZV9zGAIgASgBUgVkb25lUx'
    'IXCgd0b3RhbF9zGAMgASgBUgZ0b3RhbFM=');

@$core.Deprecated('Use sectionMarkerDescriptor instead')
const SectionMarker$json = {
  '1': 'SectionMarker',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {'1': 'time_s', '3': 2, '4': 1, '5': 1, '10': 'timeS'},
  ],
};

/// Descriptor for `SectionMarker`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List sectionMarkerDescriptor = $convert.base64Decode(
    'Cg1TZWN0aW9uTWFya2VyEhIKBG5hbWUYASABKAlSBG5hbWUSFQoGdGltZV9zGAIgASgBUgV0aW'
    '1lUw==');

@$core.Deprecated('Use peakPairDescriptor instead')
const PeakPair$json = {
  '1': 'PeakPair',
  '2': [
    {'1': 'min', '3': 1, '4': 1, '5': 2, '10': 'min'},
    {'1': 'max', '3': 2, '4': 1, '5': 2, '10': 'max'},
  ],
};

/// Descriptor for `PeakPair`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List peakPairDescriptor = $convert.base64Decode(
    'CghQZWFrUGFpchIQCgNtaW4YASABKAJSA21pbhIQCgNtYXgYAiABKAJSA21heA==');

@$core.Deprecated('Use timelineNoteDescriptor instead')
const TimelineNote$json = {
  '1': 'TimelineNote',
  '2': [
    {'1': 'part', '3': 1, '4': 1, '5': 13, '9': 0, '10': 'part'},
    {'1': 'lane', '3': 2, '4': 1, '5': 13, '9': 0, '10': 'lane'},
    {'1': 'start_s', '3': 3, '4': 1, '5': 1, '10': 'startS'},
    {'1': 'length_s', '3': 4, '4': 1, '5': 1, '10': 'lengthS'},
    {'1': 'pitch', '3': 5, '4': 1, '5': 13, '10': 'pitch'},
    {'1': 'velocity', '3': 6, '4': 1, '5': 13, '10': 'velocity'},
  ],
  '8': [
    {'1': 'target'},
  ],
};

/// Descriptor for `TimelineNote`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List timelineNoteDescriptor = $convert.base64Decode(
    'CgxUaW1lbGluZU5vdGUSFAoEcGFydBgBIAEoDUgAUgRwYXJ0EhQKBGxhbmUYAiABKA1IAFIEbG'
    'FuZRIXCgdzdGFydF9zGAMgASgBUgZzdGFydFMSGQoIbGVuZ3RoX3MYBCABKAFSB2xlbmd0aFMS'
    'FAoFcGl0Y2gYBSABKA1SBXBpdGNoEhoKCHZlbG9jaXR5GAYgASgNUgh2ZWxvY2l0eUIICgZ0YX'
    'JnZXQ=');

@$core.Deprecated('Use renderDoneDescriptor instead')
const RenderDone$json = {
  '1': 'RenderDone',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'wav_path', '3': 2, '4': 1, '5': 9, '10': 'wavPath'},
    {'1': 'duration_s', '3': 3, '4': 1, '5': 1, '10': 'durationS'},
    {
      '1': 'recipe',
      '3': 4,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Recipe',
      '10': 'recipe'
    },
    {
      '1': 'sections',
      '3': 5,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SectionMarker',
      '10': 'sections'
    },
    {
      '1': 'peaks',
      '3': 6,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.PeakPair',
      '10': 'peaks'
    },
    {
      '1': 'notes',
      '3': 7,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.TimelineNote',
      '10': 'notes'
    },
    {'1': 'warnings', '3': 8, '4': 3, '5': 9, '10': 'warnings'},
    {'1': 'peak_voices', '3': 9, '4': 1, '5': 13, '10': 'peakVoices'},
  ],
};

/// Descriptor for `RenderDone`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List renderDoneDescriptor = $convert.base64Decode(
    'CgpSZW5kZXJEb25lEg4KAmlkGAEgASgJUgJpZBIZCgh3YXZfcGF0aBgCIAEoCVIHd2F2UGF0aB'
    'IdCgpkdXJhdGlvbl9zGAMgASgBUglkdXJhdGlvblMSMwoGcmVjaXBlGAQgASgLMhsuZGVsdWdl'
    'LmVuZ2luZS5wcm90by5SZWNpcGVSBnJlY2lwZRI+CghzZWN0aW9ucxgFIAMoCzIiLmRlbHVnZS'
    '5lbmdpbmUucHJvdG8uU2VjdGlvbk1hcmtlclIIc2VjdGlvbnMSMwoFcGVha3MYBiADKAsyHS5k'
    'ZWx1Z2UuZW5naW5lLnByb3RvLlBlYWtQYWlyUgVwZWFrcxI3CgVub3RlcxgHIAMoCzIhLmRlbH'
    'VnZS5lbmdpbmUucHJvdG8uVGltZWxpbmVOb3RlUgVub3RlcxIaCgh3YXJuaW5ncxgIIAMoCVII'
    'd2FybmluZ3MSHwoLcGVha192b2ljZXMYCSABKA1SCnBlYWtWb2ljZXM=');

@$core.Deprecated('Use renderFailedDescriptor instead')
const RenderFailed$json = {
  '1': 'RenderFailed',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'error', '3': 2, '4': 1, '5': 9, '10': 'error'},
    {'1': 'freeze_code', '3': 3, '4': 1, '5': 9, '10': 'freezeCode'},
  ],
};

/// Descriptor for `RenderFailed`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List renderFailedDescriptor = $convert.base64Decode(
    'CgxSZW5kZXJGYWlsZWQSDgoCaWQYASABKAlSAmlkEhQKBWVycm9yGAIgASgJUgVlcnJvchIfCg'
    'tmcmVlemVfY29kZRgDIAEoCVIKZnJlZXplQ29kZQ==');

@$core.Deprecated('Use positionDescriptor instead')
const Position$json = {
  '1': 'Position',
  '2': [
    {'1': 'wav_path', '3': 1, '4': 1, '5': 9, '10': 'wavPath'},
    {'1': 'time_s', '3': 2, '4': 1, '5': 1, '10': 'timeS'},
  ],
};

/// Descriptor for `Position`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List positionDescriptor = $convert.base64Decode(
    'CghQb3NpdGlvbhIZCgh3YXZfcGF0aBgBIAEoCVIHd2F2UGF0aBIVCgZ0aW1lX3MYAiABKAFSBX'
    'RpbWVT');

@$core.Deprecated('Use valueDescriptor instead')
const Value$json = {
  '1': 'Value',
  '2': [
    {'1': 'number', '3': 1, '4': 1, '5': 3, '9': 0, '10': 'number'},
    {'1': 'text', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'text'},
  ],
  '8': [
    {'1': 'kind'},
  ],
};

/// Descriptor for `Value`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List valueDescriptor = $convert.base64Decode(
    'CgVWYWx1ZRIYCgZudW1iZXIYASABKANIAFIGbnVtYmVyEhQKBHRleHQYAiABKAlIAFIEdGV4dE'
    'IGCgRraW5k');

@$core.Deprecated('Use settingValueDescriptor instead')
const SettingValue$json = {
  '1': 'SettingValue',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {
      '1': 'value',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Value',
      '10': 'value'
    },
  ],
};

/// Descriptor for `SettingValue`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List settingValueDescriptor = $convert.base64Decode(
    'CgxTZXR0aW5nVmFsdWUSEgoEbmFtZRgBIAEoCVIEbmFtZRIwCgV2YWx1ZRgCIAEoCzIaLmRlbH'
    'VnZS5lbmdpbmUucHJvdG8uVmFsdWVSBXZhbHVl');

@$core.Deprecated('Use cableDescriptor instead')
const Cable$json = {
  '1': 'Cable',
  '2': [
    {'1': 'source', '3': 1, '4': 1, '5': 9, '10': 'source'},
    {'1': 'destination', '3': 2, '4': 1, '5': 9, '10': 'destination'},
  ],
};

/// Descriptor for `Cable`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List cableDescriptor = $convert.base64Decode(
    'CgVDYWJsZRIWCgZzb3VyY2UYASABKAlSBnNvdXJjZRIgCgtkZXN0aW5hdGlvbhgCIAEoCVILZG'
    'VzdGluYXRpb24=');

@$core.Deprecated('Use patchCableDescriptor instead')
const PatchCable$json = {
  '1': 'PatchCable',
  '2': [
    {
      '1': 'cable',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Cable',
      '10': 'cable'
    },
    {
      '1': 'depth_of',
      '3': 2,
      '4': 1,
      '5': 9,
      '9': 0,
      '10': 'depthOf',
      '17': true
    },
    {'1': 'amount', '3': 3, '4': 1, '5': 3, '10': 'amount'},
    {'1': 'polarity', '3': 4, '4': 1, '5': 9, '10': 'polarity'},
  ],
  '8': [
    {'1': '_depth_of'},
  ],
};

/// Descriptor for `PatchCable`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List patchCableDescriptor = $convert.base64Decode(
    'CgpQYXRjaENhYmxlEjAKBWNhYmxlGAEgASgLMhouZGVsdWdlLmVuZ2luZS5wcm90by5DYWJsZV'
    'IFY2FibGUSHgoIZGVwdGhfb2YYAiABKAlIAFIHZGVwdGhPZogBARIWCgZhbW91bnQYAyABKANS'
    'BmFtb3VudBIaCghwb2xhcml0eRgEIAEoCVIIcG9sYXJpdHlCCwoJX2RlcHRoX29m');

@$core.Deprecated('Use openSoundDescriptor instead')
const OpenSound$json = {
  '1': 'OpenSound',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '9': 0, '10': 'path'},
    {'1': 'xml', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'xml'},
    {
      '1': 'kit_from_sample',
      '3': 5,
      '4': 1,
      '5': 9,
      '9': 0,
      '10': 'kitFromSample'
    },
    {'1': 'name', '3': 3, '4': 1, '5': 9, '10': 'name'},
    {'1': 'source_path', '3': 4, '4': 1, '5': 9, '10': 'sourcePath'},
  ],
  '8': [
    {'1': 'source'},
  ],
};

/// Descriptor for `OpenSound`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List openSoundDescriptor = $convert.base64Decode(
    'CglPcGVuU291bmQSFAoEcGF0aBgBIAEoCUgAUgRwYXRoEhIKA3htbBgCIAEoCUgAUgN4bWwSKA'
    'oPa2l0X2Zyb21fc2FtcGxlGAUgASgJSABSDWtpdEZyb21TYW1wbGUSEgoEbmFtZRgDIAEoCVIE'
    'bmFtZRIfCgtzb3VyY2VfcGF0aBgEIAEoCVIKc291cmNlUGF0aEIICgZzb3VyY2U=');

@$core.Deprecated('Use closeSoundDescriptor instead')
const CloseSound$json = {
  '1': 'CloseSound',
};

/// Descriptor for `CloseSound`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List closeSoundDescriptor =
    $convert.base64Decode('CgpDbG9zZVNvdW5k');

@$core.Deprecated('Use editDescriptor instead')
const Edit$json = {
  '1': 'Edit',
  '2': [
    {'1': 'seq', '3': 1, '4': 1, '5': 4, '10': 'seq'},
    {
      '1': 'settings',
      '3': 2,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SettingValue',
      '10': 'settings'
    },
    {
      '1': 'cables',
      '3': 3,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.PatchCable',
      '10': 'cables'
    },
    {'1': 'drag', '3': 4, '4': 1, '5': 8, '10': 'drag'},
  ],
};

/// Descriptor for `Edit`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List editDescriptor = $convert.base64Decode(
    'CgRFZGl0EhAKA3NlcRgBIAEoBFIDc2VxEj0KCHNldHRpbmdzGAIgAygLMiEuZGVsdWdlLmVuZ2'
    'luZS5wcm90by5TZXR0aW5nVmFsdWVSCHNldHRpbmdzEjcKBmNhYmxlcxgDIAMoCzIfLmRlbHVn'
    'ZS5lbmdpbmUucHJvdG8uUGF0Y2hDYWJsZVIGY2FibGVzEhIKBGRyYWcYBCABKAhSBGRyYWc=');

@$core.Deprecated('Use getSoundXmlDescriptor instead')
const GetSoundXml$json = {
  '1': 'GetSoundXml',
};

/// Descriptor for `GetSoundXml`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List getSoundXmlDescriptor =
    $convert.base64Decode('CgtHZXRTb3VuZFhtbA==');

@$core.Deprecated('Use hiddenSettingDescriptor instead')
const HiddenSetting$json = {
  '1': 'HiddenSetting',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {'1': 'reason', '3': 2, '4': 1, '5': 9, '10': 'reason'},
  ],
};

/// Descriptor for `HiddenSetting`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List hiddenSettingDescriptor = $convert.base64Decode(
    'Cg1IaWRkZW5TZXR0aW5nEhIKBG5hbWUYASABKAlSBG5hbWUSFgoGcmVhc29uGAIgASgJUgZyZW'
    'Fzb24=');

@$core.Deprecated('Use optionChoiceDescriptor instead')
const OptionChoice$json = {
  '1': 'OptionChoice',
  '2': [
    {'1': 'value', '3': 1, '4': 1, '5': 9, '10': 'value'},
    {'1': 'label', '3': 2, '4': 1, '5': 9, '10': 'label'},
  ],
};

/// Descriptor for `OptionChoice`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List optionChoiceDescriptor = $convert.base64Decode(
    'CgxPcHRpb25DaG9pY2USFAoFdmFsdWUYASABKAlSBXZhbHVlEhQKBWxhYmVsGAIgASgJUgVsYW'
    'JlbA==');

@$core.Deprecated('Use settingOptionsDescriptor instead')
const SettingOptions$json = {
  '1': 'SettingOptions',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {
      '1': 'choices',
      '3': 2,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.OptionChoice',
      '10': 'choices'
    },
  ],
};

/// Descriptor for `SettingOptions`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List settingOptionsDescriptor = $convert.base64Decode(
    'Cg5TZXR0aW5nT3B0aW9ucxISCgRuYW1lGAEgASgJUgRuYW1lEjsKB2Nob2ljZXMYAiADKAsyIS'
    '5kZWx1Z2UuZW5naW5lLnByb3RvLk9wdGlvbkNob2ljZVIHY2hvaWNlcw==');

@$core.Deprecated('Use soundOpenedDescriptor instead')
const SoundOpened$json = {
  '1': 'SoundOpened',
  '2': [
    {'1': 'ok', '3': 1, '4': 1, '5': 8, '10': 'ok'},
    {'1': 'error', '3': 2, '4': 1, '5': 9, '10': 'error'},
    {'1': 'name', '3': 3, '4': 1, '5': 9, '10': 'name'},
    {'1': 'source_path', '3': 4, '4': 1, '5': 9, '10': 'sourcePath'},
    {'1': 'kind', '3': 5, '4': 1, '5': 9, '10': 'kind'},
    {
      '1': 'values',
      '3': 6,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SettingValue',
      '10': 'values'
    },
    {
      '1': 'cables',
      '3': 7,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.PatchCable',
      '10': 'cables'
    },
    {
      '1': 'hidden',
      '3': 8,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.HiddenSetting',
      '10': 'hidden'
    },
    {
      '1': 'options',
      '3': 9,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SettingOptions',
      '10': 'options'
    },
    {'1': 'warnings', '3': 10, '4': 3, '5': 9, '10': 'warnings'},
    {'1': 'engine_initiated', '3': 11, '4': 1, '5': 8, '10': 'engineInitiated'},
    {
      '1': 'drums',
      '3': 12,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.Drum',
      '10': 'drums'
    },
  ],
};

/// Descriptor for `SoundOpened`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List soundOpenedDescriptor = $convert.base64Decode(
    'CgtTb3VuZE9wZW5lZBIOCgJvaxgBIAEoCFICb2sSFAoFZXJyb3IYAiABKAlSBWVycm9yEhIKBG'
    '5hbWUYAyABKAlSBG5hbWUSHwoLc291cmNlX3BhdGgYBCABKAlSCnNvdXJjZVBhdGgSEgoEa2lu'
    'ZBgFIAEoCVIEa2luZBI5CgZ2YWx1ZXMYBiADKAsyIS5kZWx1Z2UuZW5naW5lLnByb3RvLlNldH'
    'RpbmdWYWx1ZVIGdmFsdWVzEjcKBmNhYmxlcxgHIAMoCzIfLmRlbHVnZS5lbmdpbmUucHJvdG8u'
    'UGF0Y2hDYWJsZVIGY2FibGVzEjoKBmhpZGRlbhgIIAMoCzIiLmRlbHVnZS5lbmdpbmUucHJvdG'
    '8uSGlkZGVuU2V0dGluZ1IGaGlkZGVuEj0KB29wdGlvbnMYCSADKAsyIy5kZWx1Z2UuZW5naW5l'
    'LnByb3RvLlNldHRpbmdPcHRpb25zUgdvcHRpb25zEhoKCHdhcm5pbmdzGAogAygJUgh3YXJuaW'
    '5ncxIpChBlbmdpbmVfaW5pdGlhdGVkGAsgASgIUg9lbmdpbmVJbml0aWF0ZWQSLwoFZHJ1bXMY'
    'DCADKAsyGS5kZWx1Z2UuZW5naW5lLnByb3RvLkRydW1SBWRydW1z');

@$core.Deprecated('Use settingChangeDescriptor instead')
const SettingChange$json = {
  '1': 'SettingChange',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {
      '1': 'old_value',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Value',
      '10': 'oldValue'
    },
    {
      '1': 'new_value',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Value',
      '10': 'newValue'
    },
  ],
};

/// Descriptor for `SettingChange`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List settingChangeDescriptor = $convert.base64Decode(
    'Cg1TZXR0aW5nQ2hhbmdlEhIKBG5hbWUYASABKAlSBG5hbWUSNwoJb2xkX3ZhbHVlGAIgASgLMh'
    'ouZGVsdWdlLmVuZ2luZS5wcm90by5WYWx1ZVIIb2xkVmFsdWUSNwoJbmV3X3ZhbHVlGAMgASgL'
    'MhouZGVsdWdlLmVuZ2luZS5wcm90by5WYWx1ZVIIbmV3VmFsdWU=');

@$core.Deprecated('Use cableChangeDescriptor instead')
const CableChange$json = {
  '1': 'CableChange',
  '2': [
    {
      '1': 'cable',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Cable',
      '10': 'cable'
    },
    {
      '1': 'depth_of',
      '3': 2,
      '4': 1,
      '5': 9,
      '9': 0,
      '10': 'depthOf',
      '17': true
    },
    {'1': 'old_amount', '3': 3, '4': 1, '5': 3, '10': 'oldAmount'},
    {'1': 'new_amount', '3': 4, '4': 1, '5': 3, '10': 'newAmount'},
    {'1': 'old_polarity', '3': 5, '4': 1, '5': 9, '10': 'oldPolarity'},
    {'1': 'new_polarity', '3': 6, '4': 1, '5': 9, '10': 'newPolarity'},
  ],
  '8': [
    {'1': '_depth_of'},
  ],
};

/// Descriptor for `CableChange`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List cableChangeDescriptor = $convert.base64Decode(
    'CgtDYWJsZUNoYW5nZRIwCgVjYWJsZRgBIAEoCzIaLmRlbHVnZS5lbmdpbmUucHJvdG8uQ2FibG'
    'VSBWNhYmxlEh4KCGRlcHRoX29mGAIgASgJSABSB2RlcHRoT2aIAQESHQoKb2xkX2Ftb3VudBgD'
    'IAEoA1IJb2xkQW1vdW50Eh0KCm5ld19hbW91bnQYBCABKANSCW5ld0Ftb3VudBIhCgxvbGRfcG'
    '9sYXJpdHkYBSABKAlSC29sZFBvbGFyaXR5EiEKDG5ld19wb2xhcml0eRgGIAEoCVILbmV3UG9s'
    'YXJpdHlCCwoJX2RlcHRoX29m');

@$core.Deprecated('Use editErrorDescriptor instead')
const EditError$json = {
  '1': 'EditError',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {'1': 'message', '3': 2, '4': 1, '5': 9, '10': 'message'},
  ],
};

/// Descriptor for `EditError`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List editErrorDescriptor = $convert.base64Decode(
    'CglFZGl0RXJyb3ISEgoEbmFtZRgBIAEoCVIEbmFtZRIYCgdtZXNzYWdlGAIgASgJUgdtZXNzYW'
    'dl');

@$core.Deprecated('Use soundChangedDescriptor instead')
const SoundChanged$json = {
  '1': 'SoundChanged',
  '2': [
    {'1': 'seq', '3': 1, '4': 1, '5': 4, '10': 'seq'},
    {
      '1': 'changes',
      '3': 2,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SettingChange',
      '10': 'changes'
    },
    {
      '1': 'cable_changes',
      '3': 3,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.CableChange',
      '10': 'cableChanges'
    },
    {
      '1': 'hidden',
      '3': 4,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.HiddenSetting',
      '10': 'hidden'
    },
    {'1': 'hidden_changed', '3': 5, '4': 1, '5': 8, '10': 'hiddenChanged'},
    {
      '1': 'options',
      '3': 6,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SettingOptions',
      '10': 'options'
    },
    {'1': 'voices_released', '3': 7, '4': 1, '5': 8, '10': 'voicesReleased'},
    {
      '1': 'errors',
      '3': 8,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.EditError',
      '10': 'errors'
    },
  ],
};

/// Descriptor for `SoundChanged`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List soundChangedDescriptor = $convert.base64Decode(
    'CgxTb3VuZENoYW5nZWQSEAoDc2VxGAEgASgEUgNzZXESPAoHY2hhbmdlcxgCIAMoCzIiLmRlbH'
    'VnZS5lbmdpbmUucHJvdG8uU2V0dGluZ0NoYW5nZVIHY2hhbmdlcxJFCg1jYWJsZV9jaGFuZ2Vz'
    'GAMgAygLMiAuZGVsdWdlLmVuZ2luZS5wcm90by5DYWJsZUNoYW5nZVIMY2FibGVDaGFuZ2VzEj'
    'oKBmhpZGRlbhgEIAMoCzIiLmRlbHVnZS5lbmdpbmUucHJvdG8uSGlkZGVuU2V0dGluZ1IGaGlk'
    'ZGVuEiUKDmhpZGRlbl9jaGFuZ2VkGAUgASgIUg1oaWRkZW5DaGFuZ2VkEj0KB29wdGlvbnMYBi'
    'ADKAsyIy5kZWx1Z2UuZW5naW5lLnByb3RvLlNldHRpbmdPcHRpb25zUgdvcHRpb25zEicKD3Zv'
    'aWNlc19yZWxlYXNlZBgHIAEoCFIOdm9pY2VzUmVsZWFzZWQSNgoGZXJyb3JzGAggAygLMh4uZG'
    'VsdWdlLmVuZ2luZS5wcm90by5FZGl0RXJyb3JSBmVycm9ycw==');

@$core.Deprecated('Use soundXmlDescriptor instead')
const SoundXml$json = {
  '1': 'SoundXml',
  '2': [
    {'1': 'xml', '3': 1, '4': 1, '5': 9, '10': 'xml'},
    {'1': 'seq', '3': 2, '4': 1, '5': 4, '10': 'seq'},
  ],
};

/// Descriptor for `SoundXml`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List soundXmlDescriptor = $convert.base64Decode(
    'CghTb3VuZFhtbBIQCgN4bWwYASABKAlSA3htbBIQCgNzZXEYAiABKARSA3NlcQ==');

@$core.Deprecated('Use drumDescriptor instead')
const Drum$json = {
  '1': 'Drum',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {'1': 'kind', '3': 2, '4': 1, '5': 9, '10': 'kind'},
    {'1': 'sample_path', '3': 3, '4': 1, '5': 9, '10': 'samplePath'},
  ],
};

/// Descriptor for `Drum`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List drumDescriptor = $convert.base64Decode(
    'CgREcnVtEhIKBG5hbWUYASABKAlSBG5hbWUSEgoEa2luZBgCIAEoCVIEa2luZBIfCgtzYW1wbG'
    'VfcGF0aBgDIAEoCVIKc2FtcGxlUGF0aA==');

@$core.Deprecated('Use addDrumDescriptor instead')
const AddDrum$json = {
  '1': 'AddDrum',
  '2': [
    {'1': 'after', '3': 1, '4': 1, '5': 5, '10': 'after'},
    {'1': 'xml', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'xml', '17': true},
    {'1': 'selected', '3': 3, '4': 1, '5': 8, '10': 'selected'},
  ],
  '8': [
    {'1': '_xml'},
  ],
};

/// Descriptor for `AddDrum`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List addDrumDescriptor = $convert.base64Decode(
    'CgdBZGREcnVtEhQKBWFmdGVyGAEgASgFUgVhZnRlchIVCgN4bWwYAiABKAlIAFIDeG1siAEBEh'
    'oKCHNlbGVjdGVkGAMgASgIUghzZWxlY3RlZEIGCgRfeG1s');

@$core.Deprecated('Use removeDrumDescriptor instead')
const RemoveDrum$json = {
  '1': 'RemoveDrum',
  '2': [
    {'1': 'index', '3': 1, '4': 1, '5': 13, '10': 'index'},
  ],
};

/// Descriptor for `RemoveDrum`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List removeDrumDescriptor =
    $convert.base64Decode('CgpSZW1vdmVEcnVtEhQKBWluZGV4GAEgASgNUgVpbmRleA==');

@$core.Deprecated('Use moveDrumDescriptor instead')
const MoveDrum$json = {
  '1': 'MoveDrum',
  '2': [
    {'1': 'from_index', '3': 1, '4': 1, '5': 13, '10': 'fromIndex'},
    {'1': 'to_index', '3': 2, '4': 1, '5': 13, '10': 'toIndex'},
  ],
};

/// Descriptor for `MoveDrum`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List moveDrumDescriptor = $convert.base64Decode(
    'CghNb3ZlRHJ1bRIdCgpmcm9tX2luZGV4GAEgASgNUglmcm9tSW5kZXgSGQoIdG9faW5kZXgYAi'
    'ABKA1SB3RvSW5kZXg=');

@$core.Deprecated('Use editKitDescriptor instead')
const EditKit$json = {
  '1': 'EditKit',
  '2': [
    {
      '1': 'add_drum',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.AddDrum',
      '9': 0,
      '10': 'addDrum'
    },
    {
      '1': 'remove_drum',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.RemoveDrum',
      '9': 0,
      '10': 'removeDrum'
    },
    {
      '1': 'move_drum',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.MoveDrum',
      '9': 0,
      '10': 'moveDrum'
    },
    {
      '1': 'set_drums',
      '3': 4,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.SetDrums',
      '9': 0,
      '10': 'setDrums'
    },
  ],
  '8': [
    {'1': 'change'},
  ],
};

/// Descriptor for `EditKit`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List editKitDescriptor = $convert.base64Decode(
    'CgdFZGl0S2l0EjkKCGFkZF9kcnVtGAEgASgLMhwuZGVsdWdlLmVuZ2luZS5wcm90by5BZGREcn'
    'VtSABSB2FkZERydW0SQgoLcmVtb3ZlX2RydW0YAiABKAsyHy5kZWx1Z2UuZW5naW5lLnByb3Rv'
    'LlJlbW92ZURydW1IAFIKcmVtb3ZlRHJ1bRI8Cgltb3ZlX2RydW0YAyABKAsyHS5kZWx1Z2UuZW'
    '5naW5lLnByb3RvLk1vdmVEcnVtSABSCG1vdmVEcnVtEjwKCXNldF9kcnVtcxgEIAEoCzIdLmRl'
    'bHVnZS5lbmdpbmUucHJvdG8uU2V0RHJ1bXNIAFIIc2V0RHJ1bXNCCAoGY2hhbmdl');

@$core.Deprecated('Use setDrumsDescriptor instead')
const SetDrums$json = {
  '1': 'SetDrums',
  '2': [
    {'1': 'xml', '3': 1, '4': 3, '5': 9, '10': 'xml'},
    {
      '1': 'selected',
      '3': 2,
      '4': 1,
      '5': 5,
      '9': 0,
      '10': 'selected',
      '17': true
    },
  ],
  '8': [
    {'1': '_selected'},
  ],
};

/// Descriptor for `SetDrums`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List setDrumsDescriptor = $convert.base64Decode(
    'CghTZXREcnVtcxIQCgN4bWwYASADKAlSA3htbBIfCghzZWxlY3RlZBgCIAEoBUgAUghzZWxlY3'
    'RlZIgBAUILCglfc2VsZWN0ZWQ=');

@$core.Deprecated('Use slicePointDescriptor instead')
const SlicePoint$json = {
  '1': 'SlicePoint',
  '2': [
    {'1': 'start', '3': 1, '4': 1, '5': 13, '10': 'start'},
    {'1': 'transpose', '3': 2, '4': 1, '5': 17, '10': 'transpose'},
  ],
};

/// Descriptor for `SlicePoint`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List slicePointDescriptor = $convert.base64Decode(
    'CgpTbGljZVBvaW50EhQKBXN0YXJ0GAEgASgNUgVzdGFydBIcCgl0cmFuc3Bvc2UYAiABKBFSCX'
    'RyYW5zcG9zZQ==');

@$core.Deprecated('Use sliceSampleDescriptor instead')
const SliceSample$json = {
  '1': 'SliceSample',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {'1': 'count', '3': 2, '4': 1, '5': 13, '10': 'count'},
    {
      '1': 'points',
      '3': 3,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SlicePoint',
      '10': 'points'
    },
  ],
};

/// Descriptor for `SliceSample`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List sliceSampleDescriptor = $convert.base64Decode(
    'CgtTbGljZVNhbXBsZRISCgRwYXRoGAEgASgJUgRwYXRoEhQKBWNvdW50GAIgASgNUgVjb3VudB'
    'I3CgZwb2ludHMYAyADKAsyHy5kZWx1Z2UuZW5naW5lLnByb3RvLlNsaWNlUG9pbnRSBnBvaW50'
    'cw==');

@$core.Deprecated('Use kitChangedDescriptor instead')
const KitChanged$json = {
  '1': 'KitChanged',
  '2': [
    {
      '1': 'drums',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.Drum',
      '10': 'drums'
    },
    {'1': 'removed_xml', '3': 2, '4': 3, '5': 9, '10': 'removedXml'},
    {
      '1': 'values',
      '3': 3,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SettingValue',
      '10': 'values'
    },
    {
      '1': 'cables',
      '3': 4,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.PatchCable',
      '10': 'cables'
    },
    {
      '1': 'hidden',
      '3': 5,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.HiddenSetting',
      '10': 'hidden'
    },
    {
      '1': 'options',
      '3': 6,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SettingOptions',
      '10': 'options'
    },
    {'1': 'removed_selected', '3': 7, '4': 3, '5': 8, '10': 'removedSelected'},
  ],
};

/// Descriptor for `KitChanged`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List kitChangedDescriptor = $convert.base64Decode(
    'CgpLaXRDaGFuZ2VkEi8KBWRydW1zGAEgAygLMhkuZGVsdWdlLmVuZ2luZS5wcm90by5EcnVtUg'
    'VkcnVtcxIfCgtyZW1vdmVkX3htbBgCIAMoCVIKcmVtb3ZlZFhtbBI5CgZ2YWx1ZXMYAyADKAsy'
    'IS5kZWx1Z2UuZW5naW5lLnByb3RvLlNldHRpbmdWYWx1ZVIGdmFsdWVzEjcKBmNhYmxlcxgEIA'
    'MoCzIfLmRlbHVnZS5lbmdpbmUucHJvdG8uUGF0Y2hDYWJsZVIGY2FibGVzEjoKBmhpZGRlbhgF'
    'IAMoCzIiLmRlbHVnZS5lbmdpbmUucHJvdG8uSGlkZGVuU2V0dGluZ1IGaGlkZGVuEj0KB29wdG'
    'lvbnMYBiADKAsyIy5kZWx1Z2UuZW5naW5lLnByb3RvLlNldHRpbmdPcHRpb25zUgdvcHRpb25z'
    'EikKEHJlbW92ZWRfc2VsZWN0ZWQYByADKAhSD3JlbW92ZWRTZWxlY3RlZA==');

@$core.Deprecated('Use listFolderDescriptor instead')
const ListFolder$json = {
  '1': 'ListFolder',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
  ],
};

/// Descriptor for `ListFolder`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List listFolderDescriptor =
    $convert.base64Decode('CgpMaXN0Rm9sZGVyEhIKBHBhdGgYASABKAlSBHBhdGg=');

@$core.Deprecated('Use folderEntryDescriptor instead')
const FolderEntry$json = {
  '1': 'FolderEntry',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {'1': 'file_count', '3': 2, '4': 1, '5': 13, '10': 'fileCount'},
  ],
};

/// Descriptor for `FolderEntry`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List folderEntryDescriptor = $convert.base64Decode(
    'CgtGb2xkZXJFbnRyeRISCgRuYW1lGAEgASgJUgRuYW1lEh0KCmZpbGVfY291bnQYAiABKA1SCW'
    'ZpbGVDb3VudA==');

@$core.Deprecated('Use fileEntryDescriptor instead')
const FileEntry$json = {
  '1': 'FileEntry',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {'1': 'size', '3': 2, '4': 1, '5': 4, '10': 'size'},
  ],
};

/// Descriptor for `FileEntry`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fileEntryDescriptor = $convert.base64Decode(
    'CglGaWxlRW50cnkSEgoEbmFtZRgBIAEoCVIEbmFtZRISCgRzaXplGAIgASgEUgRzaXpl');

@$core.Deprecated('Use folderListingDescriptor instead')
const FolderListing$json = {
  '1': 'FolderListing',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {
      '1': 'folders',
      '3': 2,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.FolderEntry',
      '10': 'folders'
    },
    {
      '1': 'files',
      '3': 3,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.FileEntry',
      '10': 'files'
    },
  ],
};

/// Descriptor for `FolderListing`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List folderListingDescriptor = $convert.base64Decode(
    'Cg1Gb2xkZXJMaXN0aW5nEhIKBHBhdGgYASABKAlSBHBhdGgSOgoHZm9sZGVycxgCIAMoCzIgLm'
    'RlbHVnZS5lbmdpbmUucHJvdG8uRm9sZGVyRW50cnlSB2ZvbGRlcnMSNAoFZmlsZXMYAyADKAsy'
    'Hi5kZWx1Z2UuZW5naW5lLnByb3RvLkZpbGVFbnRyeVIFZmlsZXM=');

@$core.Deprecated('Use getWaveformDescriptor instead')
const GetWaveform$json = {
  '1': 'GetWaveform',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {
      '1': 'start_frame',
      '3': 2,
      '4': 1,
      '5': 4,
      '9': 0,
      '10': 'startFrame',
      '17': true
    },
    {
      '1': 'end_frame',
      '3': 3,
      '4': 1,
      '5': 4,
      '9': 1,
      '10': 'endFrame',
      '17': true
    },
  ],
  '8': [
    {'1': '_start_frame'},
    {'1': '_end_frame'},
  ],
};

/// Descriptor for `GetWaveform`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List getWaveformDescriptor = $convert.base64Decode(
    'CgtHZXRXYXZlZm9ybRISCgRwYXRoGAEgASgJUgRwYXRoEiQKC3N0YXJ0X2ZyYW1lGAIgASgESA'
    'BSCnN0YXJ0RnJhbWWIAQESIAoJZW5kX2ZyYW1lGAMgASgESAFSCGVuZEZyYW1liAEBQg4KDF9z'
    'dGFydF9mcmFtZUIMCgpfZW5kX2ZyYW1l');

@$core.Deprecated('Use waveformDescriptor instead')
const Waveform$json = {
  '1': 'Waveform',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {'1': 'frames', '3': 2, '4': 1, '5': 4, '10': 'frames'},
    {'1': 'sample_rate', '3': 3, '4': 1, '5': 13, '10': 'sampleRate'},
    {'1': 'start_frame', '3': 4, '4': 1, '5': 4, '10': 'startFrame'},
    {'1': 'end_frame', '3': 5, '4': 1, '5': 4, '10': 'endFrame'},
    {
      '1': 'peaks',
      '3': 6,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.PeakPair',
      '10': 'peaks'
    },
    {'1': 'cycle_frames', '3': 7, '4': 1, '5': 13, '10': 'cycleFrames'},
    {'1': 'channels', '3': 8, '4': 1, '5': 13, '10': 'channels'},
  ],
};

/// Descriptor for `Waveform`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List waveformDescriptor = $convert.base64Decode(
    'CghXYXZlZm9ybRISCgRwYXRoGAEgASgJUgRwYXRoEhYKBmZyYW1lcxgCIAEoBFIGZnJhbWVzEh'
    '8KC3NhbXBsZV9yYXRlGAMgASgNUgpzYW1wbGVSYXRlEh8KC3N0YXJ0X2ZyYW1lGAQgASgEUgpz'
    'dGFydEZyYW1lEhsKCWVuZF9mcmFtZRgFIAEoBFIIZW5kRnJhbWUSMwoFcGVha3MYBiADKAsyHS'
    '5kZWx1Z2UuZW5naW5lLnByb3RvLlBlYWtQYWlyUgVwZWFrcxIhCgxjeWNsZV9mcmFtZXMYByAB'
    'KA1SC2N5Y2xlRnJhbWVzEhoKCGNoYW5uZWxzGAggASgNUghjaGFubmVscw==');

@$core.Deprecated('Use importSampleDescriptor instead')
const ImportSample$json = {
  '1': 'ImportSample',
  '2': [
    {'1': 'host_path', '3': 1, '4': 1, '5': 9, '10': 'hostPath'},
  ],
};

/// Descriptor for `ImportSample`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List importSampleDescriptor = $convert.base64Decode(
    'CgxJbXBvcnRTYW1wbGUSGwoJaG9zdF9wYXRoGAEgASgJUghob3N0UGF0aA==');

@$core.Deprecated('Use sampleImportedDescriptor instead')
const SampleImported$json = {
  '1': 'SampleImported',
  '2': [
    {'1': 'card_path', '3': 1, '4': 1, '5': 9, '10': 'cardPath'},
    {'1': 'ok', '3': 2, '4': 1, '5': 8, '10': 'ok'},
    {'1': 'error', '3': 3, '4': 1, '5': 9, '10': 'error'},
    {'1': 'host_path', '3': 4, '4': 1, '5': 9, '10': 'hostPath'},
  ],
};

/// Descriptor for `SampleImported`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List sampleImportedDescriptor = $convert.base64Decode(
    'Cg5TYW1wbGVJbXBvcnRlZBIbCgljYXJkX3BhdGgYASABKAlSCGNhcmRQYXRoEg4KAm9rGAIgAS'
    'gIUgJvaxIUCgVlcnJvchgDIAEoCVIFZXJyb3ISGwoJaG9zdF9wYXRoGAQgASgJUghob3N0UGF0'
    'aA==');

@$core.Deprecated('Use listDx7BankDescriptor instead')
const ListDx7Bank$json = {
  '1': 'ListDx7Bank',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
  ],
};

/// Descriptor for `ListDx7Bank`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List listDx7BankDescriptor =
    $convert.base64Decode('CgtMaXN0RHg3QmFuaxISCgRwYXRoGAEgASgJUgRwYXRo');

@$core.Deprecated('Use dx7BankDescriptor instead')
const Dx7Bank$json = {
  '1': 'Dx7Bank',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {'1': 'names', '3': 2, '4': 3, '5': 9, '10': 'names'},
  ],
};

/// Descriptor for `Dx7Bank`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List dx7BankDescriptor = $convert.base64Decode(
    'CgdEeDdCYW5rEhIKBHBhdGgYASABKAlSBHBhdGgSFAoFbmFtZXMYAiADKAlSBW5hbWVz');

@$core.Deprecated('Use loadDx7PatchDescriptor instead')
const LoadDx7Patch$json = {
  '1': 'LoadDx7Patch',
  '2': [
    {'1': 'seq', '3': 1, '4': 1, '5': 4, '10': 'seq'},
    {'1': 'osc', '3': 2, '4': 1, '5': 13, '10': 'osc'},
    {'1': 'path', '3': 3, '4': 1, '5': 9, '10': 'path'},
    {'1': 'index', '3': 4, '4': 1, '5': 13, '10': 'index'},
    {'1': 'drum', '3': 5, '4': 1, '5': 13, '9': 0, '10': 'drum', '17': true},
  ],
  '8': [
    {'1': '_drum'},
  ],
};

/// Descriptor for `LoadDx7Patch`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List loadDx7PatchDescriptor = $convert.base64Decode(
    'CgxMb2FkRHg3UGF0Y2gSEAoDc2VxGAEgASgEUgNzZXESEAoDb3NjGAIgASgNUgNvc2MSEgoEcG'
    'F0aBgDIAEoCVIEcGF0aBIUCgVpbmRleBgEIAEoDVIFaW5kZXgSFwoEZHJ1bRgFIAEoDUgAUgRk'
    'cnVtiAEBQgcKBV9kcnVt');

@$core.Deprecated('Use saveSoundDescriptor instead')
const SaveSound$json = {
  '1': 'SaveSound',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {'1': 'overwrite', '3': 2, '4': 1, '5': 8, '10': 'overwrite'},
  ],
};

/// Descriptor for `SaveSound`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List saveSoundDescriptor = $convert.base64Decode(
    'CglTYXZlU291bmQSEgoEcGF0aBgBIAEoCVIEcGF0aBIcCglvdmVyd3JpdGUYAiABKAhSCW92ZX'
    'J3cml0ZQ==');

@$core.Deprecated('Use sendToDelugeDescriptor instead')
const SendToDeluge$json = {
  '1': 'SendToDeluge',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'path', '3': 2, '4': 1, '5': 9, '10': 'path'},
    {
      '1': 'on_clash',
      '3': 3,
      '4': 1,
      '5': 14,
      '6': '.deluge.engine.proto.SendToDeluge.OnClash',
      '10': 'onClash'
    },
  ],
  '4': [SendToDeluge_OnClash$json],
};

@$core.Deprecated('Use sendToDelugeDescriptor instead')
const SendToDeluge_OnClash$json = {
  '1': 'OnClash',
  '2': [
    {'1': 'ASK', '2': 0},
    {'1': 'REPLACE', '2': 1},
    {'1': 'KEEP_BOTH', '2': 2},
  ],
};

/// Descriptor for `SendToDeluge`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List sendToDelugeDescriptor = $convert.base64Decode(
    'CgxTZW5kVG9EZWx1Z2USDgoCaWQYASABKAlSAmlkEhIKBHBhdGgYAiABKAlSBHBhdGgSRAoIb2'
    '5fY2xhc2gYAyABKA4yKS5kZWx1Z2UuZW5naW5lLnByb3RvLlNlbmRUb0RlbHVnZS5PbkNsYXNo'
    'UgdvbkNsYXNoIi4KB09uQ2xhc2gSBwoDQVNLEAASCwoHUkVQTEFDRRABEg0KCUtFRVBfQk9USB'
    'AC');

@$core.Deprecated('Use cancelSendDescriptor instead')
const CancelSend$json = {
  '1': 'CancelSend',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
  ],
};

/// Descriptor for `CancelSend`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List cancelSendDescriptor =
    $convert.base64Decode('CgpDYW5jZWxTZW5kEg4KAmlkGAEgASgJUgJpZA==');

@$core.Deprecated('Use soundSavedDescriptor instead')
const SoundSaved$json = {
  '1': 'SoundSaved',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {'1': 'ok', '3': 2, '4': 1, '5': 8, '10': 'ok'},
    {'1': 'error', '3': 3, '4': 1, '5': 9, '10': 'error'},
  ],
};

/// Descriptor for `SoundSaved`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List soundSavedDescriptor = $convert.base64Decode(
    'CgpTb3VuZFNhdmVkEhIKBHBhdGgYASABKAlSBHBhdGgSDgoCb2sYAiABKAhSAm9rEhQKBWVycm'
    '9yGAMgASgJUgVlcnJvcg==');

@$core.Deprecated('Use sendProgressDescriptor instead')
const SendProgress$json = {
  '1': 'SendProgress',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'done_bytes', '3': 2, '4': 1, '5': 4, '10': 'doneBytes'},
    {'1': 'total_bytes', '3': 3, '4': 1, '5': 4, '10': 'totalBytes'},
    {
      '1': 'files',
      '3': 4,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SendProgress.File',
      '10': 'files'
    },
    {'1': 'current', '3': 5, '4': 1, '5': 13, '10': 'current'},
    {'1': 'file_done_bytes', '3': 6, '4': 1, '5': 4, '10': 'fileDoneBytes'},
    {'1': 'present', '3': 7, '4': 3, '5': 9, '10': 'present'},
  ],
  '3': [SendProgress_File$json],
};

@$core.Deprecated('Use sendProgressDescriptor instead')
const SendProgress_File$json = {
  '1': 'File',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {'1': 'size', '3': 2, '4': 1, '5': 4, '10': 'size'},
  ],
};

/// Descriptor for `SendProgress`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List sendProgressDescriptor = $convert.base64Decode(
    'CgxTZW5kUHJvZ3Jlc3MSDgoCaWQYASABKAlSAmlkEh0KCmRvbmVfYnl0ZXMYAiABKARSCWRvbm'
    'VCeXRlcxIfCgt0b3RhbF9ieXRlcxgDIAEoBFIKdG90YWxCeXRlcxI8CgVmaWxlcxgEIAMoCzIm'
    'LmRlbHVnZS5lbmdpbmUucHJvdG8uU2VuZFByb2dyZXNzLkZpbGVSBWZpbGVzEhgKB2N1cnJlbn'
    'QYBSABKA1SB2N1cnJlbnQSJgoPZmlsZV9kb25lX2J5dGVzGAYgASgEUg1maWxlRG9uZUJ5dGVz'
    'EhgKB3ByZXNlbnQYByADKAlSB3ByZXNlbnQaLgoERmlsZRISCgRwYXRoGAEgASgJUgRwYXRoEh'
    'IKBHNpemUYAiABKARSBHNpemU=');

@$core.Deprecated('Use sendClashDescriptor instead')
const SendClash$json = {
  '1': 'SendClash',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'path', '3': 2, '4': 1, '5': 9, '10': 'path'},
  ],
};

/// Descriptor for `SendClash`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List sendClashDescriptor = $convert.base64Decode(
    'CglTZW5kQ2xhc2gSDgoCaWQYASABKAlSAmlkEhIKBHBhdGgYAiABKAlSBHBhdGg=');

@$core.Deprecated('Use sendDoneDescriptor instead')
const SendDone$json = {
  '1': 'SendDone',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'ok', '3': 2, '4': 1, '5': 8, '10': 'ok'},
    {'1': 'error', '3': 3, '4': 1, '5': 9, '10': 'error'},
    {'1': 'deluge_path', '3': 4, '4': 1, '5': 9, '10': 'delugePath'},
    {'1': 'sent', '3': 5, '4': 3, '5': 9, '10': 'sent'},
    {'1': 'present', '3': 6, '4': 3, '5': 9, '10': 'present'},
    {
      '1': 'size_clashes',
      '3': 7,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.SendDone.SizeClash',
      '10': 'sizeClashes'
    },
    {'1': 'missing', '3': 8, '4': 3, '5': 9, '10': 'missing'},
    {'1': 'bytes_sent', '3': 9, '4': 1, '5': 4, '10': 'bytesSent'},
  ],
  '3': [SendDone_SizeClash$json],
};

@$core.Deprecated('Use sendDoneDescriptor instead')
const SendDone_SizeClash$json = {
  '1': 'SizeClash',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {'1': 'size', '3': 2, '4': 1, '5': 4, '10': 'size'},
    {'1': 'deluge_size', '3': 3, '4': 1, '5': 4, '10': 'delugeSize'},
  ],
};

/// Descriptor for `SendDone`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List sendDoneDescriptor = $convert.base64Decode(
    'CghTZW5kRG9uZRIOCgJpZBgBIAEoCVICaWQSDgoCb2sYAiABKAhSAm9rEhQKBWVycm9yGAMgAS'
    'gJUgVlcnJvchIfCgtkZWx1Z2VfcGF0aBgEIAEoCVIKZGVsdWdlUGF0aBISCgRzZW50GAUgAygJ'
    'UgRzZW50EhgKB3ByZXNlbnQYBiADKAlSB3ByZXNlbnQSSgoMc2l6ZV9jbGFzaGVzGAcgAygLMi'
    'cuZGVsdWdlLmVuZ2luZS5wcm90by5TZW5kRG9uZS5TaXplQ2xhc2hSC3NpemVDbGFzaGVzEhgK'
    'B21pc3NpbmcYCCADKAlSB21pc3NpbmcSHQoKYnl0ZXNfc2VudBgJIAEoBFIJYnl0ZXNTZW50Gl'
    'QKCVNpemVDbGFzaBISCgRwYXRoGAEgASgJUgRwYXRoEhIKBHNpemUYAiABKARSBHNpemUSHwoL'
    'ZGVsdWdlX3NpemUYAyABKARSCmRlbHVnZVNpemU=');

@$core.Deprecated('Use rollDescriptor instead')
const Roll$json = {
  '1': 'Roll',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'template_id', '3': 2, '4': 1, '5': 9, '10': 'templateId'},
    {
      '1': 'roll_number',
      '3': 3,
      '4': 1,
      '5': 13,
      '9': 0,
      '10': 'rollNumber',
      '17': true
    },
    {'1': 'area', '3': 4, '4': 1, '5': 9, '9': 1, '10': 'area', '17': true},
  ],
  '8': [
    {'1': '_roll_number'},
    {'1': '_area'},
  ],
};

/// Descriptor for `Roll`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List rollDescriptor = $convert.base64Decode(
    'CgRSb2xsEg4KAmlkGAEgASgJUgJpZBIfCgt0ZW1wbGF0ZV9pZBgCIAEoCVIKdGVtcGxhdGVJZB'
    'IkCgtyb2xsX251bWJlchgDIAEoDUgAUgpyb2xsTnVtYmVyiAEBEhcKBGFyZWEYBCABKAlIAVIE'
    'YXJlYYgBAUIOCgxfcm9sbF9udW1iZXJCBwoFX2FyZWE=');

@$core.Deprecated('Use templateInfoDescriptor instead')
const TemplateInfo$json = {
  '1': 'TemplateInfo',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'name', '3': 2, '4': 1, '5': 9, '10': 'name'},
    {'1': 'areas', '3': 3, '4': 3, '5': 9, '10': 'areas'},
  ],
};

/// Descriptor for `TemplateInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List templateInfoDescriptor = $convert.base64Decode(
    'CgxUZW1wbGF0ZUluZm8SDgoCaWQYASABKAlSAmlkEhIKBG5hbWUYAiABKAlSBG5hbWUSFAoFYX'
    'JlYXMYAyADKAlSBWFyZWFz');

@$core.Deprecated('Use templatesDescriptor instead')
const Templates$json = {
  '1': 'Templates',
  '2': [
    {
      '1': 'templates',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.deluge.engine.proto.TemplateInfo',
      '10': 'templates'
    },
  ],
};

/// Descriptor for `Templates`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List templatesDescriptor = $convert.base64Decode(
    'CglUZW1wbGF0ZXMSPwoJdGVtcGxhdGVzGAEgAygLMiEuZGVsdWdlLmVuZ2luZS5wcm90by5UZW'
    '1wbGF0ZUluZm9SCXRlbXBsYXRlcw==');

@$core.Deprecated('Use rollMetricsDescriptor instead')
const RollMetrics$json = {
  '1': 'RollMetrics',
  '2': [
    {'1': 'peak_dbfs', '3': 1, '4': 1, '5': 1, '10': 'peakDbfs'},
    {'1': 'rms_dbfs', '3': 2, '4': 1, '5': 1, '10': 'rmsDbfs'},
    {'1': 'min_note_rms_dbfs', '3': 3, '4': 1, '5': 1, '10': 'minNoteRmsDbfs'},
    {'1': 'tail_rms_dbfs', '3': 4, '4': 1, '5': 1, '10': 'tailRmsDbfs'},
  ],
};

/// Descriptor for `RollMetrics`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List rollMetricsDescriptor = $convert.base64Decode(
    'CgtSb2xsTWV0cmljcxIbCglwZWFrX2RiZnMYASABKAFSCHBlYWtEYmZzEhkKCHJtc19kYmZzGA'
    'IgASgBUgdybXNEYmZzEikKEW1pbl9ub3RlX3Jtc19kYmZzGAMgASgBUg5taW5Ob3RlUm1zRGJm'
    'cxIiCg10YWlsX3Jtc19kYmZzGAQgASgBUgt0YWlsUm1zRGJmcw==');

@$core.Deprecated('Use rollDoneDescriptor instead')
const RollDone$json = {
  '1': 'RollDone',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'template_id', '3': 2, '4': 1, '5': 9, '10': 'templateId'},
    {'1': 'roll_number', '3': 3, '4': 1, '5': 13, '10': 'rollNumber'},
    {'1': 'xml', '3': 4, '4': 1, '5': 9, '10': 'xml'},
    {
      '1': 'area_edit',
      '3': 5,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.Edit',
      '10': 'areaEdit'
    },
    {'1': 'draws', '3': 6, '4': 1, '5': 13, '10': 'draws'},
    {
      '1': 'metrics',
      '3': 7,
      '4': 1,
      '5': 11,
      '6': '.deluge.engine.proto.RollMetrics',
      '10': 'metrics'
    },
  ],
};

/// Descriptor for `RollDone`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List rollDoneDescriptor = $convert.base64Decode(
    'CghSb2xsRG9uZRIOCgJpZBgBIAEoCVICaWQSHwoLdGVtcGxhdGVfaWQYAiABKAlSCnRlbXBsYX'
    'RlSWQSHwoLcm9sbF9udW1iZXIYAyABKA1SCnJvbGxOdW1iZXISEAoDeG1sGAQgASgJUgN4bWwS'
    'NgoJYXJlYV9lZGl0GAUgASgLMhkuZGVsdWdlLmVuZ2luZS5wcm90by5FZGl0UghhcmVhRWRpdB'
    'IUCgVkcmF3cxgGIAEoDVIFZHJhd3MSOgoHbWV0cmljcxgHIAEoCzIgLmRlbHVnZS5lbmdpbmUu'
    'cHJvdG8uUm9sbE1ldHJpY3NSB21ldHJpY3M=');

@$core.Deprecated('Use rollFailedDescriptor instead')
const RollFailed$json = {
  '1': 'RollFailed',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'error', '3': 2, '4': 1, '5': 9, '10': 'error'},
    {'1': 'freeze_code', '3': 3, '4': 1, '5': 9, '10': 'freezeCode'},
  ],
};

/// Descriptor for `RollFailed`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List rollFailedDescriptor = $convert.base64Decode(
    'CgpSb2xsRmFpbGVkEg4KAmlkGAEgASgJUgJpZBIUCgVlcnJvchgCIAEoCVIFZXJyb3ISHwoLZn'
    'JlZXplX2NvZGUYAyABKAlSCmZyZWV6ZUNvZGU=');
