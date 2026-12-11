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

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;

import 'engine.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'engine.pbenum.dart';

enum ToEngine_Kind {
  setCard,
  setSetup,
  audition,
  note,
  setDevices,
  shutdown,
  renderPiece,
  cancelRender,
  play,
  seek,
  stop,
  playPiece,
  stopPiece,
  openSound,
  closeSound,
  edit,
  getSoundXml,
  saveSound,
  sendToDeluge,
  cancelSend,
  roll,
  editKit,
  listFolder,
  getWaveform,
  importSample,
  sliceSample,
  listDx7Bank,
  loadDx7Patch,
  notSet
}

class ToEngine extends $pb.GeneratedMessage {
  factory ToEngine({
    SetCard? setCard,
    SetSetup? setSetup,
    Audition? audition,
    Note? note,
    SetDevices? setDevices,
    Shutdown? shutdown,
    RenderPiece? renderPiece,
    CancelRender? cancelRender,
    Play? play,
    Seek? seek,
    Stop? stop,
    PlayPiece? playPiece,
    StopPiece? stopPiece,
    OpenSound? openSound,
    CloseSound? closeSound,
    Edit? edit,
    GetSoundXml? getSoundXml,
    SaveSound? saveSound,
    SendToDeluge? sendToDeluge,
    CancelSend? cancelSend,
    Roll? roll,
    EditKit? editKit,
    ListFolder? listFolder,
    GetWaveform? getWaveform,
    ImportSample? importSample,
    SliceSample? sliceSample,
    ListDx7Bank? listDx7Bank,
    LoadDx7Patch? loadDx7Patch,
  }) {
    final result = ToEngine._();
    if (setCard != null) result.setCard = setCard;
    if (setSetup != null) result.setSetup = setSetup;
    if (audition != null) result.audition = audition;
    if (note != null) result.note = note;
    if (setDevices != null) result.setDevices = setDevices;
    if (shutdown != null) result.shutdown = shutdown;
    if (renderPiece != null) result.renderPiece = renderPiece;
    if (cancelRender != null) result.cancelRender = cancelRender;
    if (play != null) result.play = play;
    if (seek != null) result.seek = seek;
    if (stop != null) result.stop = stop;
    if (playPiece != null) result.playPiece = playPiece;
    if (stopPiece != null) result.stopPiece = stopPiece;
    if (openSound != null) result.openSound = openSound;
    if (closeSound != null) result.closeSound = closeSound;
    if (edit != null) result.edit = edit;
    if (getSoundXml != null) result.getSoundXml = getSoundXml;
    if (saveSound != null) result.saveSound = saveSound;
    if (sendToDeluge != null) result.sendToDeluge = sendToDeluge;
    if (cancelSend != null) result.cancelSend = cancelSend;
    if (roll != null) result.roll = roll;
    if (editKit != null) result.editKit = editKit;
    if (listFolder != null) result.listFolder = listFolder;
    if (getWaveform != null) result.getWaveform = getWaveform;
    if (importSample != null) result.importSample = importSample;
    if (sliceSample != null) result.sliceSample = sliceSample;
    if (listDx7Bank != null) result.listDx7Bank = listDx7Bank;
    if (loadDx7Patch != null) result.loadDx7Patch = loadDx7Patch;
    return result;
  }

  ToEngine._();

  factory ToEngine.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ToEngine()..mergeFromBuffer(data, registry);
  factory ToEngine.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ToEngine()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, ToEngine_Kind> _ToEngine_KindByTag = {
    1: ToEngine_Kind.setCard,
    2: ToEngine_Kind.setSetup,
    3: ToEngine_Kind.audition,
    4: ToEngine_Kind.note,
    5: ToEngine_Kind.setDevices,
    6: ToEngine_Kind.shutdown,
    7: ToEngine_Kind.renderPiece,
    8: ToEngine_Kind.cancelRender,
    9: ToEngine_Kind.play,
    10: ToEngine_Kind.seek,
    11: ToEngine_Kind.stop,
    12: ToEngine_Kind.playPiece,
    13: ToEngine_Kind.stopPiece,
    14: ToEngine_Kind.openSound,
    15: ToEngine_Kind.closeSound,
    16: ToEngine_Kind.edit,
    17: ToEngine_Kind.getSoundXml,
    18: ToEngine_Kind.saveSound,
    19: ToEngine_Kind.sendToDeluge,
    20: ToEngine_Kind.cancelSend,
    21: ToEngine_Kind.roll,
    22: ToEngine_Kind.editKit,
    23: ToEngine_Kind.listFolder,
    24: ToEngine_Kind.getWaveform,
    25: ToEngine_Kind.importSample,
    26: ToEngine_Kind.sliceSample,
    27: ToEngine_Kind.listDx7Bank,
    28: ToEngine_Kind.loadDx7Patch,
    0: ToEngine_Kind.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ToEngine',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: ToEngine.$_createMessage)
    ..oo(0, [
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
      11,
      12,
      13,
      14,
      15,
      16,
      17,
      18,
      19,
      20,
      21,
      22,
      23,
      24,
      25,
      26,
      27,
      28
    ])
    ..aOM<SetCard>(1, _omitFieldNames ? '' : 'setCard',
        subBuilder: SetCard.$_createMessage)
    ..aOM<SetSetup>(2, _omitFieldNames ? '' : 'setSetup',
        subBuilder: SetSetup.$_createMessage)
    ..aOM<Audition>(3, _omitFieldNames ? '' : 'audition',
        subBuilder: Audition.$_createMessage)
    ..aOM<Note>(4, _omitFieldNames ? '' : 'note',
        subBuilder: Note.$_createMessage)
    ..aOM<SetDevices>(5, _omitFieldNames ? '' : 'setDevices',
        subBuilder: SetDevices.$_createMessage)
    ..aOM<Shutdown>(6, _omitFieldNames ? '' : 'shutdown',
        subBuilder: Shutdown.$_createMessage)
    ..aOM<RenderPiece>(7, _omitFieldNames ? '' : 'renderPiece',
        subBuilder: RenderPiece.$_createMessage)
    ..aOM<CancelRender>(8, _omitFieldNames ? '' : 'cancelRender',
        subBuilder: CancelRender.$_createMessage)
    ..aOM<Play>(9, _omitFieldNames ? '' : 'play',
        subBuilder: Play.$_createMessage)
    ..aOM<Seek>(10, _omitFieldNames ? '' : 'seek',
        subBuilder: Seek.$_createMessage)
    ..aOM<Stop>(11, _omitFieldNames ? '' : 'stop',
        subBuilder: Stop.$_createMessage)
    ..aOM<PlayPiece>(12, _omitFieldNames ? '' : 'playPiece',
        subBuilder: PlayPiece.$_createMessage)
    ..aOM<StopPiece>(13, _omitFieldNames ? '' : 'stopPiece',
        subBuilder: StopPiece.$_createMessage)
    ..aOM<OpenSound>(14, _omitFieldNames ? '' : 'openSound',
        subBuilder: OpenSound.$_createMessage)
    ..aOM<CloseSound>(15, _omitFieldNames ? '' : 'closeSound',
        subBuilder: CloseSound.$_createMessage)
    ..aOM<Edit>(16, _omitFieldNames ? '' : 'edit',
        subBuilder: Edit.$_createMessage)
    ..aOM<GetSoundXml>(17, _omitFieldNames ? '' : 'getSoundXml',
        subBuilder: GetSoundXml.$_createMessage)
    ..aOM<SaveSound>(18, _omitFieldNames ? '' : 'saveSound',
        subBuilder: SaveSound.$_createMessage)
    ..aOM<SendToDeluge>(19, _omitFieldNames ? '' : 'sendToDeluge',
        subBuilder: SendToDeluge.$_createMessage)
    ..aOM<CancelSend>(20, _omitFieldNames ? '' : 'cancelSend',
        subBuilder: CancelSend.$_createMessage)
    ..aOM<Roll>(21, _omitFieldNames ? '' : 'roll',
        subBuilder: Roll.$_createMessage)
    ..aOM<EditKit>(22, _omitFieldNames ? '' : 'editKit',
        subBuilder: EditKit.$_createMessage)
    ..aOM<ListFolder>(23, _omitFieldNames ? '' : 'listFolder',
        subBuilder: ListFolder.$_createMessage)
    ..aOM<GetWaveform>(24, _omitFieldNames ? '' : 'getWaveform',
        subBuilder: GetWaveform.$_createMessage)
    ..aOM<ImportSample>(25, _omitFieldNames ? '' : 'importSample',
        subBuilder: ImportSample.$_createMessage)
    ..aOM<SliceSample>(26, _omitFieldNames ? '' : 'sliceSample',
        subBuilder: SliceSample.$_createMessage)
    ..aOM<ListDx7Bank>(27, _omitFieldNames ? '' : 'listDx7Bank',
        subBuilder: ListDx7Bank.$_createMessage)
    ..aOM<LoadDx7Patch>(28, _omitFieldNames ? '' : 'loadDx7Patch',
        subBuilder: LoadDx7Patch.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ToEngine clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ToEngine copyWith(void Function(ToEngine) updates) =>
      super.copyWith((message) => updates(message as ToEngine)) as ToEngine;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ToEngine() / ToEngine.new instead')
  static ToEngine create() => ToEngine._();
  static $pb.GeneratedMessage $_createMessage() => ToEngine._();
  @$core.override
  ToEngine createEmptyInstance() => ToEngine._();
  @$core.pragma('dart2js:noInline')
  static ToEngine getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ToEngine>(ToEngine.$_createMessage);
  static ToEngine? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  @$pb.TagNumber(7)
  @$pb.TagNumber(8)
  @$pb.TagNumber(9)
  @$pb.TagNumber(10)
  @$pb.TagNumber(11)
  @$pb.TagNumber(12)
  @$pb.TagNumber(13)
  @$pb.TagNumber(14)
  @$pb.TagNumber(15)
  @$pb.TagNumber(16)
  @$pb.TagNumber(17)
  @$pb.TagNumber(18)
  @$pb.TagNumber(19)
  @$pb.TagNumber(20)
  @$pb.TagNumber(21)
  @$pb.TagNumber(22)
  @$pb.TagNumber(23)
  @$pb.TagNumber(24)
  @$pb.TagNumber(25)
  @$pb.TagNumber(26)
  @$pb.TagNumber(27)
  @$pb.TagNumber(28)
  ToEngine_Kind whichKind() => _ToEngine_KindByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  @$pb.TagNumber(7)
  @$pb.TagNumber(8)
  @$pb.TagNumber(9)
  @$pb.TagNumber(10)
  @$pb.TagNumber(11)
  @$pb.TagNumber(12)
  @$pb.TagNumber(13)
  @$pb.TagNumber(14)
  @$pb.TagNumber(15)
  @$pb.TagNumber(16)
  @$pb.TagNumber(17)
  @$pb.TagNumber(18)
  @$pb.TagNumber(19)
  @$pb.TagNumber(20)
  @$pb.TagNumber(21)
  @$pb.TagNumber(22)
  @$pb.TagNumber(23)
  @$pb.TagNumber(24)
  @$pb.TagNumber(25)
  @$pb.TagNumber(26)
  @$pb.TagNumber(27)
  @$pb.TagNumber(28)
  void clearKind() => $_clearField($_whichOneof(0));

  /// Card, Setup, devices, lifecycle (spec §7.4)
  @$pb.TagNumber(1)
  SetCard get setCard => $_getN(0);
  @$pb.TagNumber(1)
  set setCard(SetCard value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasSetCard() => $_has(0);
  @$pb.TagNumber(1)
  void clearSetCard() => $_clearField(1);
  @$pb.TagNumber(1)
  SetCard ensureSetCard() => $_ensure(0);

  @$pb.TagNumber(2)
  SetSetup get setSetup => $_getN(1);
  @$pb.TagNumber(2)
  set setSetup(SetSetup value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasSetSetup() => $_has(1);
  @$pb.TagNumber(2)
  void clearSetSetup() => $_clearField(2);
  @$pb.TagNumber(2)
  SetSetup ensureSetSetup() => $_ensure(1);

  @$pb.TagNumber(3)
  Audition get audition => $_getN(2);
  @$pb.TagNumber(3)
  set audition(Audition value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasAudition() => $_has(2);
  @$pb.TagNumber(3)
  void clearAudition() => $_clearField(3);
  @$pb.TagNumber(3)
  Audition ensureAudition() => $_ensure(2);

  @$pb.TagNumber(4)
  Note get note => $_getN(3);
  @$pb.TagNumber(4)
  set note(Note value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasNote() => $_has(3);
  @$pb.TagNumber(4)
  void clearNote() => $_clearField(4);
  @$pb.TagNumber(4)
  Note ensureNote() => $_ensure(3);

  @$pb.TagNumber(5)
  SetDevices get setDevices => $_getN(4);
  @$pb.TagNumber(5)
  set setDevices(SetDevices value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasSetDevices() => $_has(4);
  @$pb.TagNumber(5)
  void clearSetDevices() => $_clearField(5);
  @$pb.TagNumber(5)
  SetDevices ensureSetDevices() => $_ensure(4);

  @$pb.TagNumber(6)
  Shutdown get shutdown => $_getN(5);
  @$pb.TagNumber(6)
  set shutdown(Shutdown value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasShutdown() => $_has(5);
  @$pb.TagNumber(6)
  void clearShutdown() => $_clearField(6);
  @$pb.TagNumber(6)
  Shutdown ensureShutdown() => $_ensure(5);

  /// Pieces and Renders (spec §7.5)
  @$pb.TagNumber(7)
  RenderPiece get renderPiece => $_getN(6);
  @$pb.TagNumber(7)
  set renderPiece(RenderPiece value) => $_setField(7, value);
  @$pb.TagNumber(7)
  $core.bool hasRenderPiece() => $_has(6);
  @$pb.TagNumber(7)
  void clearRenderPiece() => $_clearField(7);
  @$pb.TagNumber(7)
  RenderPiece ensureRenderPiece() => $_ensure(6);

  @$pb.TagNumber(8)
  CancelRender get cancelRender => $_getN(7);
  @$pb.TagNumber(8)
  set cancelRender(CancelRender value) => $_setField(8, value);
  @$pb.TagNumber(8)
  $core.bool hasCancelRender() => $_has(7);
  @$pb.TagNumber(8)
  void clearCancelRender() => $_clearField(8);
  @$pb.TagNumber(8)
  CancelRender ensureCancelRender() => $_ensure(7);

  @$pb.TagNumber(9)
  Play get play => $_getN(8);
  @$pb.TagNumber(9)
  set play(Play value) => $_setField(9, value);
  @$pb.TagNumber(9)
  $core.bool hasPlay() => $_has(8);
  @$pb.TagNumber(9)
  void clearPlay() => $_clearField(9);
  @$pb.TagNumber(9)
  Play ensurePlay() => $_ensure(8);

  @$pb.TagNumber(10)
  Seek get seek => $_getN(9);
  @$pb.TagNumber(10)
  set seek(Seek value) => $_setField(10, value);
  @$pb.TagNumber(10)
  $core.bool hasSeek() => $_has(9);
  @$pb.TagNumber(10)
  void clearSeek() => $_clearField(10);
  @$pb.TagNumber(10)
  Seek ensureSeek() => $_ensure(9);

  @$pb.TagNumber(11)
  Stop get stop => $_getN(10);
  @$pb.TagNumber(11)
  set stop(Stop value) => $_setField(11, value);
  @$pb.TagNumber(11)
  $core.bool hasStop() => $_has(10);
  @$pb.TagNumber(11)
  void clearStop() => $_clearField(11);
  @$pb.TagNumber(11)
  Stop ensureStop() => $_ensure(10);

  @$pb.TagNumber(12)
  PlayPiece get playPiece => $_getN(11);
  @$pb.TagNumber(12)
  set playPiece(PlayPiece value) => $_setField(12, value);
  @$pb.TagNumber(12)
  $core.bool hasPlayPiece() => $_has(11);
  @$pb.TagNumber(12)
  void clearPlayPiece() => $_clearField(12);
  @$pb.TagNumber(12)
  PlayPiece ensurePlayPiece() => $_ensure(11);

  @$pb.TagNumber(13)
  StopPiece get stopPiece => $_getN(12);
  @$pb.TagNumber(13)
  set stopPiece(StopPiece value) => $_setField(13, value);
  @$pb.TagNumber(13)
  $core.bool hasStopPiece() => $_has(12);
  @$pb.TagNumber(13)
  void clearStopPiece() => $_clearField(13);
  @$pb.TagNumber(13)
  StopPiece ensureStopPiece() => $_ensure(12);

  /// Editor (spec-v2 §10.3)
  @$pb.TagNumber(14)
  OpenSound get openSound => $_getN(13);
  @$pb.TagNumber(14)
  set openSound(OpenSound value) => $_setField(14, value);
  @$pb.TagNumber(14)
  $core.bool hasOpenSound() => $_has(13);
  @$pb.TagNumber(14)
  void clearOpenSound() => $_clearField(14);
  @$pb.TagNumber(14)
  OpenSound ensureOpenSound() => $_ensure(13);

  @$pb.TagNumber(15)
  CloseSound get closeSound => $_getN(14);
  @$pb.TagNumber(15)
  set closeSound(CloseSound value) => $_setField(15, value);
  @$pb.TagNumber(15)
  $core.bool hasCloseSound() => $_has(14);
  @$pb.TagNumber(15)
  void clearCloseSound() => $_clearField(15);
  @$pb.TagNumber(15)
  CloseSound ensureCloseSound() => $_ensure(14);

  @$pb.TagNumber(16)
  Edit get edit => $_getN(15);
  @$pb.TagNumber(16)
  set edit(Edit value) => $_setField(16, value);
  @$pb.TagNumber(16)
  $core.bool hasEdit() => $_has(15);
  @$pb.TagNumber(16)
  void clearEdit() => $_clearField(16);
  @$pb.TagNumber(16)
  Edit ensureEdit() => $_ensure(15);

  @$pb.TagNumber(17)
  GetSoundXml get getSoundXml => $_getN(16);
  @$pb.TagNumber(17)
  set getSoundXml(GetSoundXml value) => $_setField(17, value);
  @$pb.TagNumber(17)
  $core.bool hasGetSoundXml() => $_has(16);
  @$pb.TagNumber(17)
  void clearGetSoundXml() => $_clearField(17);
  @$pb.TagNumber(17)
  GetSoundXml ensureGetSoundXml() => $_ensure(16);

  /// Saving and sending (spec-v2 §10.4)
  @$pb.TagNumber(18)
  SaveSound get saveSound => $_getN(17);
  @$pb.TagNumber(18)
  set saveSound(SaveSound value) => $_setField(18, value);
  @$pb.TagNumber(18)
  $core.bool hasSaveSound() => $_has(17);
  @$pb.TagNumber(18)
  void clearSaveSound() => $_clearField(18);
  @$pb.TagNumber(18)
  SaveSound ensureSaveSound() => $_ensure(17);

  @$pb.TagNumber(19)
  SendToDeluge get sendToDeluge => $_getN(18);
  @$pb.TagNumber(19)
  set sendToDeluge(SendToDeluge value) => $_setField(19, value);
  @$pb.TagNumber(19)
  $core.bool hasSendToDeluge() => $_has(18);
  @$pb.TagNumber(19)
  void clearSendToDeluge() => $_clearField(19);
  @$pb.TagNumber(19)
  SendToDeluge ensureSendToDeluge() => $_ensure(18);

  @$pb.TagNumber(20)
  CancelSend get cancelSend => $_getN(19);
  @$pb.TagNumber(20)
  set cancelSend(CancelSend value) => $_setField(20, value);
  @$pb.TagNumber(20)
  $core.bool hasCancelSend() => $_has(19);
  @$pb.TagNumber(20)
  void clearCancelSend() => $_clearField(20);
  @$pb.TagNumber(20)
  CancelSend ensureCancelSend() => $_ensure(19);

  /// Starting sounds (spec-v2 §10.5)
  @$pb.TagNumber(21)
  Roll get roll => $_getN(20);
  @$pb.TagNumber(21)
  set roll(Roll value) => $_setField(21, value);
  @$pb.TagNumber(21)
  $core.bool hasRoll() => $_has(20);
  @$pb.TagNumber(21)
  void clearRoll() => $_clearField(21);
  @$pb.TagNumber(21)
  Roll ensureRoll() => $_ensure(20);

  /// Kits (spec-v2 §13.1)
  @$pb.TagNumber(22)
  EditKit get editKit => $_getN(21);
  @$pb.TagNumber(22)
  set editKit(EditKit value) => $_setField(22, value);
  @$pb.TagNumber(22)
  $core.bool hasEditKit() => $_has(21);
  @$pb.TagNumber(22)
  void clearEditKit() => $_clearField(22);
  @$pb.TagNumber(22)
  EditKit ensureEditKit() => $_ensure(21);

  /// Samples (spec-v2 §13.2, §13.3)
  @$pb.TagNumber(23)
  ListFolder get listFolder => $_getN(22);
  @$pb.TagNumber(23)
  set listFolder(ListFolder value) => $_setField(23, value);
  @$pb.TagNumber(23)
  $core.bool hasListFolder() => $_has(22);
  @$pb.TagNumber(23)
  void clearListFolder() => $_clearField(23);
  @$pb.TagNumber(23)
  ListFolder ensureListFolder() => $_ensure(22);

  @$pb.TagNumber(24)
  GetWaveform get getWaveform => $_getN(23);
  @$pb.TagNumber(24)
  set getWaveform(GetWaveform value) => $_setField(24, value);
  @$pb.TagNumber(24)
  $core.bool hasGetWaveform() => $_has(23);
  @$pb.TagNumber(24)
  void clearGetWaveform() => $_clearField(24);
  @$pb.TagNumber(24)
  GetWaveform ensureGetWaveform() => $_ensure(23);

  @$pb.TagNumber(25)
  ImportSample get importSample => $_getN(24);
  @$pb.TagNumber(25)
  set importSample(ImportSample value) => $_setField(25, value);
  @$pb.TagNumber(25)
  $core.bool hasImportSample() => $_has(24);
  @$pb.TagNumber(25)
  void clearImportSample() => $_clearField(25);
  @$pb.TagNumber(25)
  ImportSample ensureImportSample() => $_ensure(24);

  /// The slicer (spec-v2 §13.6)
  @$pb.TagNumber(26)
  SliceSample get sliceSample => $_getN(25);
  @$pb.TagNumber(26)
  set sliceSample(SliceSample value) => $_setField(26, value);
  @$pb.TagNumber(26)
  $core.bool hasSliceSample() => $_has(25);
  @$pb.TagNumber(26)
  void clearSliceSample() => $_clearField(26);
  @$pb.TagNumber(26)
  SliceSample ensureSliceSample() => $_ensure(25);

  /// DX7 banks (spec-v2 §13.4, §10.9; E54). 26 is E58's SliceSample.
  @$pb.TagNumber(27)
  ListDx7Bank get listDx7Bank => $_getN(26);
  @$pb.TagNumber(27)
  set listDx7Bank(ListDx7Bank value) => $_setField(27, value);
  @$pb.TagNumber(27)
  $core.bool hasListDx7Bank() => $_has(26);
  @$pb.TagNumber(27)
  void clearListDx7Bank() => $_clearField(27);
  @$pb.TagNumber(27)
  ListDx7Bank ensureListDx7Bank() => $_ensure(26);

  @$pb.TagNumber(28)
  LoadDx7Patch get loadDx7Patch => $_getN(27);
  @$pb.TagNumber(28)
  set loadDx7Patch(LoadDx7Patch value) => $_setField(28, value);
  @$pb.TagNumber(28)
  $core.bool hasLoadDx7Patch() => $_has(27);
  @$pb.TagNumber(28)
  void clearLoadDx7Patch() => $_clearField(28);
  @$pb.TagNumber(28)
  LoadDx7Patch ensureLoadDx7Patch() => $_ensure(27);
}

enum FromEngine_Kind {
  hello,
  heartbeat,
  cardStatus,
  catalog,
  genres,
  setupApplied,
  midiActivity,
  devices,
  freeze_9,
  renderProgress,
  renderDone,
  renderFailed,
  position,
  error,
  soundOpened,
  soundChanged,
  soundXml,
  soundSaved,
  sendProgress,
  sendClash,
  sendDone,
  templates,
  rollDone,
  rollFailed,
  kitChanged,
  folderListing,
  waveform,
  sampleImported,
  dx7Bank,
  notSet
}

class FromEngine extends $pb.GeneratedMessage {
  factory FromEngine({
    Hello? hello,
    Heartbeat? heartbeat,
    CardStatus? cardStatus,
    Catalog? catalog,
    Genres? genres,
    SetupApplied? setupApplied,
    MidiActivity? midiActivity,
    Devices? devices,
    Freeze? freeze_9,
    RenderProgress? renderProgress,
    RenderDone? renderDone,
    RenderFailed? renderFailed,
    Position? position,
    ErrorReply? error,
    SoundOpened? soundOpened,
    SoundChanged? soundChanged,
    SoundXml? soundXml,
    SoundSaved? soundSaved,
    SendProgress? sendProgress,
    SendClash? sendClash,
    SendDone? sendDone,
    Templates? templates,
    RollDone? rollDone,
    RollFailed? rollFailed,
    KitChanged? kitChanged,
    FolderListing? folderListing,
    Waveform? waveform,
    SampleImported? sampleImported,
    Dx7Bank? dx7Bank,
  }) {
    final result = FromEngine._();
    if (hello != null) result.hello = hello;
    if (heartbeat != null) result.heartbeat = heartbeat;
    if (cardStatus != null) result.cardStatus = cardStatus;
    if (catalog != null) result.catalog = catalog;
    if (genres != null) result.genres = genres;
    if (setupApplied != null) result.setupApplied = setupApplied;
    if (midiActivity != null) result.midiActivity = midiActivity;
    if (devices != null) result.devices = devices;
    if (freeze_9 != null) result.freeze_9 = freeze_9;
    if (renderProgress != null) result.renderProgress = renderProgress;
    if (renderDone != null) result.renderDone = renderDone;
    if (renderFailed != null) result.renderFailed = renderFailed;
    if (position != null) result.position = position;
    if (error != null) result.error = error;
    if (soundOpened != null) result.soundOpened = soundOpened;
    if (soundChanged != null) result.soundChanged = soundChanged;
    if (soundXml != null) result.soundXml = soundXml;
    if (soundSaved != null) result.soundSaved = soundSaved;
    if (sendProgress != null) result.sendProgress = sendProgress;
    if (sendClash != null) result.sendClash = sendClash;
    if (sendDone != null) result.sendDone = sendDone;
    if (templates != null) result.templates = templates;
    if (rollDone != null) result.rollDone = rollDone;
    if (rollFailed != null) result.rollFailed = rollFailed;
    if (kitChanged != null) result.kitChanged = kitChanged;
    if (folderListing != null) result.folderListing = folderListing;
    if (waveform != null) result.waveform = waveform;
    if (sampleImported != null) result.sampleImported = sampleImported;
    if (dx7Bank != null) result.dx7Bank = dx7Bank;
    return result;
  }

  FromEngine._();

  factory FromEngine.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FromEngine()..mergeFromBuffer(data, registry);
  factory FromEngine.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FromEngine()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, FromEngine_Kind> _FromEngine_KindByTag = {
    1: FromEngine_Kind.hello,
    2: FromEngine_Kind.heartbeat,
    3: FromEngine_Kind.cardStatus,
    4: FromEngine_Kind.catalog,
    5: FromEngine_Kind.genres,
    6: FromEngine_Kind.setupApplied,
    7: FromEngine_Kind.midiActivity,
    8: FromEngine_Kind.devices,
    9: FromEngine_Kind.freeze_9,
    10: FromEngine_Kind.renderProgress,
    11: FromEngine_Kind.renderDone,
    12: FromEngine_Kind.renderFailed,
    13: FromEngine_Kind.position,
    14: FromEngine_Kind.error,
    15: FromEngine_Kind.soundOpened,
    16: FromEngine_Kind.soundChanged,
    17: FromEngine_Kind.soundXml,
    18: FromEngine_Kind.soundSaved,
    19: FromEngine_Kind.sendProgress,
    20: FromEngine_Kind.sendClash,
    21: FromEngine_Kind.sendDone,
    22: FromEngine_Kind.templates,
    23: FromEngine_Kind.rollDone,
    24: FromEngine_Kind.rollFailed,
    25: FromEngine_Kind.kitChanged,
    26: FromEngine_Kind.folderListing,
    27: FromEngine_Kind.waveform,
    28: FromEngine_Kind.sampleImported,
    29: FromEngine_Kind.dx7Bank,
    0: FromEngine_Kind.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FromEngine',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: FromEngine.$_createMessage)
    ..oo(0, [
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
      11,
      12,
      13,
      14,
      15,
      16,
      17,
      18,
      19,
      20,
      21,
      22,
      23,
      24,
      25,
      26,
      27,
      28,
      29
    ])
    ..aOM<Hello>(1, _omitFieldNames ? '' : 'hello',
        subBuilder: Hello.$_createMessage)
    ..aOM<Heartbeat>(2, _omitFieldNames ? '' : 'heartbeat',
        subBuilder: Heartbeat.$_createMessage)
    ..aOM<CardStatus>(3, _omitFieldNames ? '' : 'cardStatus',
        subBuilder: CardStatus.$_createMessage)
    ..aOM<Catalog>(4, _omitFieldNames ? '' : 'catalog',
        subBuilder: Catalog.$_createMessage)
    ..aOM<Genres>(5, _omitFieldNames ? '' : 'genres',
        subBuilder: Genres.$_createMessage)
    ..aOM<SetupApplied>(6, _omitFieldNames ? '' : 'setupApplied',
        subBuilder: SetupApplied.$_createMessage)
    ..aOM<MidiActivity>(7, _omitFieldNames ? '' : 'midiActivity',
        subBuilder: MidiActivity.$_createMessage)
    ..aOM<Devices>(8, _omitFieldNames ? '' : 'devices',
        subBuilder: Devices.$_createMessage)
    ..aOM<Freeze>(9, _omitFieldNames ? '' : 'freeze',
        subBuilder: Freeze.$_createMessage)
    ..aOM<RenderProgress>(10, _omitFieldNames ? '' : 'renderProgress',
        subBuilder: RenderProgress.$_createMessage)
    ..aOM<RenderDone>(11, _omitFieldNames ? '' : 'renderDone',
        subBuilder: RenderDone.$_createMessage)
    ..aOM<RenderFailed>(12, _omitFieldNames ? '' : 'renderFailed',
        subBuilder: RenderFailed.$_createMessage)
    ..aOM<Position>(13, _omitFieldNames ? '' : 'position',
        subBuilder: Position.$_createMessage)
    ..aOM<ErrorReply>(14, _omitFieldNames ? '' : 'error',
        subBuilder: ErrorReply.$_createMessage)
    ..aOM<SoundOpened>(15, _omitFieldNames ? '' : 'soundOpened',
        subBuilder: SoundOpened.$_createMessage)
    ..aOM<SoundChanged>(16, _omitFieldNames ? '' : 'soundChanged',
        subBuilder: SoundChanged.$_createMessage)
    ..aOM<SoundXml>(17, _omitFieldNames ? '' : 'soundXml',
        subBuilder: SoundXml.$_createMessage)
    ..aOM<SoundSaved>(18, _omitFieldNames ? '' : 'soundSaved',
        subBuilder: SoundSaved.$_createMessage)
    ..aOM<SendProgress>(19, _omitFieldNames ? '' : 'sendProgress',
        subBuilder: SendProgress.$_createMessage)
    ..aOM<SendClash>(20, _omitFieldNames ? '' : 'sendClash',
        subBuilder: SendClash.$_createMessage)
    ..aOM<SendDone>(21, _omitFieldNames ? '' : 'sendDone',
        subBuilder: SendDone.$_createMessage)
    ..aOM<Templates>(22, _omitFieldNames ? '' : 'templates',
        subBuilder: Templates.$_createMessage)
    ..aOM<RollDone>(23, _omitFieldNames ? '' : 'rollDone',
        subBuilder: RollDone.$_createMessage)
    ..aOM<RollFailed>(24, _omitFieldNames ? '' : 'rollFailed',
        subBuilder: RollFailed.$_createMessage)
    ..aOM<KitChanged>(25, _omitFieldNames ? '' : 'kitChanged',
        subBuilder: KitChanged.$_createMessage)
    ..aOM<FolderListing>(26, _omitFieldNames ? '' : 'folderListing',
        subBuilder: FolderListing.$_createMessage)
    ..aOM<Waveform>(27, _omitFieldNames ? '' : 'waveform',
        subBuilder: Waveform.$_createMessage)
    ..aOM<SampleImported>(28, _omitFieldNames ? '' : 'sampleImported',
        subBuilder: SampleImported.$_createMessage)
    ..aOM<Dx7Bank>(29, _omitFieldNames ? '' : 'dx7Bank',
        subBuilder: Dx7Bank.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FromEngine clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FromEngine copyWith(void Function(FromEngine) updates) =>
      super.copyWith((message) => updates(message as FromEngine)) as FromEngine;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FromEngine() / FromEngine.new instead')
  static FromEngine create() => FromEngine._();
  static $pb.GeneratedMessage $_createMessage() => FromEngine._();
  @$core.override
  FromEngine createEmptyInstance() => FromEngine._();
  @$core.pragma('dart2js:noInline')
  static FromEngine getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FromEngine>(FromEngine.$_createMessage);
  static FromEngine? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  @$pb.TagNumber(7)
  @$pb.TagNumber(8)
  @$pb.TagNumber(9)
  @$pb.TagNumber(10)
  @$pb.TagNumber(11)
  @$pb.TagNumber(12)
  @$pb.TagNumber(13)
  @$pb.TagNumber(14)
  @$pb.TagNumber(15)
  @$pb.TagNumber(16)
  @$pb.TagNumber(17)
  @$pb.TagNumber(18)
  @$pb.TagNumber(19)
  @$pb.TagNumber(20)
  @$pb.TagNumber(21)
  @$pb.TagNumber(22)
  @$pb.TagNumber(23)
  @$pb.TagNumber(24)
  @$pb.TagNumber(25)
  @$pb.TagNumber(26)
  @$pb.TagNumber(27)
  @$pb.TagNumber(28)
  @$pb.TagNumber(29)
  FromEngine_Kind whichKind() => _FromEngine_KindByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  @$pb.TagNumber(7)
  @$pb.TagNumber(8)
  @$pb.TagNumber(9)
  @$pb.TagNumber(10)
  @$pb.TagNumber(11)
  @$pb.TagNumber(12)
  @$pb.TagNumber(13)
  @$pb.TagNumber(14)
  @$pb.TagNumber(15)
  @$pb.TagNumber(16)
  @$pb.TagNumber(17)
  @$pb.TagNumber(18)
  @$pb.TagNumber(19)
  @$pb.TagNumber(20)
  @$pb.TagNumber(21)
  @$pb.TagNumber(22)
  @$pb.TagNumber(23)
  @$pb.TagNumber(24)
  @$pb.TagNumber(25)
  @$pb.TagNumber(26)
  @$pb.TagNumber(27)
  @$pb.TagNumber(28)
  @$pb.TagNumber(29)
  void clearKind() => $_clearField($_whichOneof(0));

  /// Session, card, Setup, devices, status (spec §7.2, §7.4, §7.7)
  @$pb.TagNumber(1)
  Hello get hello => $_getN(0);
  @$pb.TagNumber(1)
  set hello(Hello value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasHello() => $_has(0);
  @$pb.TagNumber(1)
  void clearHello() => $_clearField(1);
  @$pb.TagNumber(1)
  Hello ensureHello() => $_ensure(0);

  @$pb.TagNumber(2)
  Heartbeat get heartbeat => $_getN(1);
  @$pb.TagNumber(2)
  set heartbeat(Heartbeat value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasHeartbeat() => $_has(1);
  @$pb.TagNumber(2)
  void clearHeartbeat() => $_clearField(2);
  @$pb.TagNumber(2)
  Heartbeat ensureHeartbeat() => $_ensure(1);

  @$pb.TagNumber(3)
  CardStatus get cardStatus => $_getN(2);
  @$pb.TagNumber(3)
  set cardStatus(CardStatus value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasCardStatus() => $_has(2);
  @$pb.TagNumber(3)
  void clearCardStatus() => $_clearField(3);
  @$pb.TagNumber(3)
  CardStatus ensureCardStatus() => $_ensure(2);

  @$pb.TagNumber(4)
  Catalog get catalog => $_getN(3);
  @$pb.TagNumber(4)
  set catalog(Catalog value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasCatalog() => $_has(3);
  @$pb.TagNumber(4)
  void clearCatalog() => $_clearField(4);
  @$pb.TagNumber(4)
  Catalog ensureCatalog() => $_ensure(3);

  @$pb.TagNumber(5)
  Genres get genres => $_getN(4);
  @$pb.TagNumber(5)
  set genres(Genres value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasGenres() => $_has(4);
  @$pb.TagNumber(5)
  void clearGenres() => $_clearField(5);
  @$pb.TagNumber(5)
  Genres ensureGenres() => $_ensure(4);

  @$pb.TagNumber(6)
  SetupApplied get setupApplied => $_getN(5);
  @$pb.TagNumber(6)
  set setupApplied(SetupApplied value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasSetupApplied() => $_has(5);
  @$pb.TagNumber(6)
  void clearSetupApplied() => $_clearField(6);
  @$pb.TagNumber(6)
  SetupApplied ensureSetupApplied() => $_ensure(5);

  @$pb.TagNumber(7)
  MidiActivity get midiActivity => $_getN(6);
  @$pb.TagNumber(7)
  set midiActivity(MidiActivity value) => $_setField(7, value);
  @$pb.TagNumber(7)
  $core.bool hasMidiActivity() => $_has(6);
  @$pb.TagNumber(7)
  void clearMidiActivity() => $_clearField(7);
  @$pb.TagNumber(7)
  MidiActivity ensureMidiActivity() => $_ensure(6);

  @$pb.TagNumber(8)
  Devices get devices => $_getN(7);
  @$pb.TagNumber(8)
  set devices(Devices value) => $_setField(8, value);
  @$pb.TagNumber(8)
  $core.bool hasDevices() => $_has(7);
  @$pb.TagNumber(8)
  void clearDevices() => $_clearField(8);
  @$pb.TagNumber(8)
  Devices ensureDevices() => $_ensure(7);

  @$pb.TagNumber(9)
  Freeze get freeze_9 => $_getN(8);
  @$pb.TagNumber(9)
  set freeze_9(Freeze value) => $_setField(9, value);
  @$pb.TagNumber(9)
  $core.bool hasFreeze_9() => $_has(8);
  @$pb.TagNumber(9)
  void clearFreeze_9() => $_clearField(9);
  @$pb.TagNumber(9)
  Freeze ensureFreeze_9() => $_ensure(8);

  /// Pieces and Renders (spec §7.5)
  @$pb.TagNumber(10)
  RenderProgress get renderProgress => $_getN(9);
  @$pb.TagNumber(10)
  set renderProgress(RenderProgress value) => $_setField(10, value);
  @$pb.TagNumber(10)
  $core.bool hasRenderProgress() => $_has(9);
  @$pb.TagNumber(10)
  void clearRenderProgress() => $_clearField(10);
  @$pb.TagNumber(10)
  RenderProgress ensureRenderProgress() => $_ensure(9);

  @$pb.TagNumber(11)
  RenderDone get renderDone => $_getN(10);
  @$pb.TagNumber(11)
  set renderDone(RenderDone value) => $_setField(11, value);
  @$pb.TagNumber(11)
  $core.bool hasRenderDone() => $_has(10);
  @$pb.TagNumber(11)
  void clearRenderDone() => $_clearField(11);
  @$pb.TagNumber(11)
  RenderDone ensureRenderDone() => $_ensure(10);

  @$pb.TagNumber(12)
  RenderFailed get renderFailed => $_getN(11);
  @$pb.TagNumber(12)
  set renderFailed(RenderFailed value) => $_setField(12, value);
  @$pb.TagNumber(12)
  $core.bool hasRenderFailed() => $_has(11);
  @$pb.TagNumber(12)
  void clearRenderFailed() => $_clearField(12);
  @$pb.TagNumber(12)
  RenderFailed ensureRenderFailed() => $_ensure(11);

  @$pb.TagNumber(13)
  Position get position => $_getN(12);
  @$pb.TagNumber(13)
  set position(Position value) => $_setField(13, value);
  @$pb.TagNumber(13)
  $core.bool hasPosition() => $_has(12);
  @$pb.TagNumber(13)
  void clearPosition() => $_clearField(13);
  @$pb.TagNumber(13)
  Position ensurePosition() => $_ensure(12);

  /// Generic command/playback error reply (unimplemented command, audition full, missing WAV)
  @$pb.TagNumber(14)
  ErrorReply get error => $_getN(13);
  @$pb.TagNumber(14)
  set error(ErrorReply value) => $_setField(14, value);
  @$pb.TagNumber(14)
  $core.bool hasError() => $_has(13);
  @$pb.TagNumber(14)
  void clearError() => $_clearField(14);
  @$pb.TagNumber(14)
  ErrorReply ensureError() => $_ensure(13);

  /// Editor (spec-v2 §10.3)
  @$pb.TagNumber(15)
  SoundOpened get soundOpened => $_getN(14);
  @$pb.TagNumber(15)
  set soundOpened(SoundOpened value) => $_setField(15, value);
  @$pb.TagNumber(15)
  $core.bool hasSoundOpened() => $_has(14);
  @$pb.TagNumber(15)
  void clearSoundOpened() => $_clearField(15);
  @$pb.TagNumber(15)
  SoundOpened ensureSoundOpened() => $_ensure(14);

  @$pb.TagNumber(16)
  SoundChanged get soundChanged => $_getN(15);
  @$pb.TagNumber(16)
  set soundChanged(SoundChanged value) => $_setField(16, value);
  @$pb.TagNumber(16)
  $core.bool hasSoundChanged() => $_has(15);
  @$pb.TagNumber(16)
  void clearSoundChanged() => $_clearField(16);
  @$pb.TagNumber(16)
  SoundChanged ensureSoundChanged() => $_ensure(15);

  @$pb.TagNumber(17)
  SoundXml get soundXml => $_getN(16);
  @$pb.TagNumber(17)
  set soundXml(SoundXml value) => $_setField(17, value);
  @$pb.TagNumber(17)
  $core.bool hasSoundXml() => $_has(16);
  @$pb.TagNumber(17)
  void clearSoundXml() => $_clearField(17);
  @$pb.TagNumber(17)
  SoundXml ensureSoundXml() => $_ensure(16);

  /// Saving and sending (spec-v2 §10.4)
  @$pb.TagNumber(18)
  SoundSaved get soundSaved => $_getN(17);
  @$pb.TagNumber(18)
  set soundSaved(SoundSaved value) => $_setField(18, value);
  @$pb.TagNumber(18)
  $core.bool hasSoundSaved() => $_has(17);
  @$pb.TagNumber(18)
  void clearSoundSaved() => $_clearField(18);
  @$pb.TagNumber(18)
  SoundSaved ensureSoundSaved() => $_ensure(17);

  @$pb.TagNumber(19)
  SendProgress get sendProgress => $_getN(18);
  @$pb.TagNumber(19)
  set sendProgress(SendProgress value) => $_setField(19, value);
  @$pb.TagNumber(19)
  $core.bool hasSendProgress() => $_has(18);
  @$pb.TagNumber(19)
  void clearSendProgress() => $_clearField(19);
  @$pb.TagNumber(19)
  SendProgress ensureSendProgress() => $_ensure(18);

  @$pb.TagNumber(20)
  SendClash get sendClash => $_getN(19);
  @$pb.TagNumber(20)
  set sendClash(SendClash value) => $_setField(20, value);
  @$pb.TagNumber(20)
  $core.bool hasSendClash() => $_has(19);
  @$pb.TagNumber(20)
  void clearSendClash() => $_clearField(20);
  @$pb.TagNumber(20)
  SendClash ensureSendClash() => $_ensure(19);

  @$pb.TagNumber(21)
  SendDone get sendDone => $_getN(20);
  @$pb.TagNumber(21)
  set sendDone(SendDone value) => $_setField(21, value);
  @$pb.TagNumber(21)
  $core.bool hasSendDone() => $_has(20);
  @$pb.TagNumber(21)
  void clearSendDone() => $_clearField(21);
  @$pb.TagNumber(21)
  SendDone ensureSendDone() => $_ensure(20);

  /// Starting sounds (spec-v2 §10.5)
  @$pb.TagNumber(22)
  Templates get templates => $_getN(21);
  @$pb.TagNumber(22)
  set templates(Templates value) => $_setField(22, value);
  @$pb.TagNumber(22)
  $core.bool hasTemplates() => $_has(21);
  @$pb.TagNumber(22)
  void clearTemplates() => $_clearField(22);
  @$pb.TagNumber(22)
  Templates ensureTemplates() => $_ensure(21);

  @$pb.TagNumber(23)
  RollDone get rollDone => $_getN(22);
  @$pb.TagNumber(23)
  set rollDone(RollDone value) => $_setField(23, value);
  @$pb.TagNumber(23)
  $core.bool hasRollDone() => $_has(22);
  @$pb.TagNumber(23)
  void clearRollDone() => $_clearField(23);
  @$pb.TagNumber(23)
  RollDone ensureRollDone() => $_ensure(22);

  @$pb.TagNumber(24)
  RollFailed get rollFailed => $_getN(23);
  @$pb.TagNumber(24)
  set rollFailed(RollFailed value) => $_setField(24, value);
  @$pb.TagNumber(24)
  $core.bool hasRollFailed() => $_has(23);
  @$pb.TagNumber(24)
  void clearRollFailed() => $_clearField(24);
  @$pb.TagNumber(24)
  RollFailed ensureRollFailed() => $_ensure(23);

  /// Kits (spec-v2 §13.1)
  @$pb.TagNumber(25)
  KitChanged get kitChanged => $_getN(24);
  @$pb.TagNumber(25)
  set kitChanged(KitChanged value) => $_setField(25, value);
  @$pb.TagNumber(25)
  $core.bool hasKitChanged() => $_has(24);
  @$pb.TagNumber(25)
  void clearKitChanged() => $_clearField(25);
  @$pb.TagNumber(25)
  KitChanged ensureKitChanged() => $_ensure(24);

  /// Samples (spec-v2 §13.2, §13.3)
  @$pb.TagNumber(26)
  FolderListing get folderListing => $_getN(25);
  @$pb.TagNumber(26)
  set folderListing(FolderListing value) => $_setField(26, value);
  @$pb.TagNumber(26)
  $core.bool hasFolderListing() => $_has(25);
  @$pb.TagNumber(26)
  void clearFolderListing() => $_clearField(26);
  @$pb.TagNumber(26)
  FolderListing ensureFolderListing() => $_ensure(25);

  @$pb.TagNumber(27)
  Waveform get waveform => $_getN(26);
  @$pb.TagNumber(27)
  set waveform(Waveform value) => $_setField(27, value);
  @$pb.TagNumber(27)
  $core.bool hasWaveform() => $_has(26);
  @$pb.TagNumber(27)
  void clearWaveform() => $_clearField(27);
  @$pb.TagNumber(27)
  Waveform ensureWaveform() => $_ensure(26);

  @$pb.TagNumber(28)
  SampleImported get sampleImported => $_getN(27);
  @$pb.TagNumber(28)
  set sampleImported(SampleImported value) => $_setField(28, value);
  @$pb.TagNumber(28)
  $core.bool hasSampleImported() => $_has(27);
  @$pb.TagNumber(28)
  void clearSampleImported() => $_clearField(28);
  @$pb.TagNumber(28)
  SampleImported ensureSampleImported() => $_ensure(27);

  /// DX7 banks (spec-v2 §13.4, §10.9; E54)
  @$pb.TagNumber(29)
  Dx7Bank get dx7Bank => $_getN(28);
  @$pb.TagNumber(29)
  set dx7Bank(Dx7Bank value) => $_setField(29, value);
  @$pb.TagNumber(29)
  $core.bool hasDx7Bank() => $_has(28);
  @$pb.TagNumber(29)
  void clearDx7Bank() => $_clearField(29);
  @$pb.TagNumber(29)
  Dx7Bank ensureDx7Bank() => $_ensure(28);
}

class SetCard extends $pb.GeneratedMessage {
  factory SetCard({
    $core.String? folder,
  }) {
    final result = SetCard._();
    if (folder != null) result.folder = folder;
    return result;
  }

  SetCard._();

  factory SetCard.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetCard()..mergeFromBuffer(data, registry);
  factory SetCard.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetCard()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetCard',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SetCard.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'folder')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetCard clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetCard copyWith(void Function(SetCard) updates) =>
      super.copyWith((message) => updates(message as SetCard)) as SetCard;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SetCard() / SetCard.new instead')
  static SetCard create() => SetCard._();
  static $pb.GeneratedMessage $_createMessage() => SetCard._();
  @$core.override
  SetCard createEmptyInstance() => SetCard._();
  @$core.pragma('dart2js:noInline')
  static SetCard getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetCard>(SetCard.$_createMessage);
  static SetCard? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get folder => $_getSZ(0);
  @$pb.TagNumber(1)
  set folder($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFolder() => $_has(0);
  @$pb.TagNumber(1)
  void clearFolder() => $_clearField(1);
}

class SetupBinding extends $pb.GeneratedMessage {
  factory SetupBinding({
    $core.int? channel,
    $core.String? path,
  }) {
    final result = SetupBinding._();
    if (channel != null) result.channel = channel;
    if (path != null) result.path = path;
    return result;
  }

  SetupBinding._();

  factory SetupBinding.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetupBinding()..mergeFromBuffer(data, registry);
  factory SetupBinding.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetupBinding()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetupBinding',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SetupBinding.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'channel', fieldType: $pb.PbFieldType.OU3)
    ..aOS(2, _omitFieldNames ? '' : 'path')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetupBinding clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetupBinding copyWith(void Function(SetupBinding) updates) =>
      super.copyWith((message) => updates(message as SetupBinding))
          as SetupBinding;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SetupBinding() / SetupBinding.new instead')
  static SetupBinding create() => SetupBinding._();
  static $pb.GeneratedMessage $_createMessage() => SetupBinding._();
  @$core.override
  SetupBinding createEmptyInstance() => SetupBinding._();
  @$core.pragma('dart2js:noInline')
  static SetupBinding getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SetupBinding>(
          SetupBinding.$_createMessage);
  static SetupBinding? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get channel => $_getIZ(0);
  @$pb.TagNumber(1)
  set channel($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannel() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannel() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get path => $_getSZ(1);
  @$pb.TagNumber(2)
  set path($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPath() => $_has(1);
  @$pb.TagNumber(2)
  void clearPath() => $_clearField(2);
}

class SetSetup extends $pb.GeneratedMessage {
  factory SetSetup({
    $core.Iterable<SetupBinding>? bindings,
    $core.String? fxSong,
    $core.int? editorChannel,
  }) {
    final result = SetSetup._();
    if (bindings != null) result.bindings.addAll(bindings);
    if (fxSong != null) result.fxSong = fxSong;
    if (editorChannel != null) result.editorChannel = editorChannel;
    return result;
  }

  SetSetup._();

  factory SetSetup.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetSetup()..mergeFromBuffer(data, registry);
  factory SetSetup.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetSetup()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetSetup',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SetSetup.$_createMessage)
    ..pPM<SetupBinding>(1, _omitFieldNames ? '' : 'bindings',
        subBuilder: SetupBinding.$_createMessage)
    ..aOS(2, _omitFieldNames ? '' : 'fxSong')
    ..aI(3, _omitFieldNames ? '' : 'editorChannel',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetSetup clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetSetup copyWith(void Function(SetSetup) updates) =>
      super.copyWith((message) => updates(message as SetSetup)) as SetSetup;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SetSetup() / SetSetup.new instead')
  static SetSetup create() => SetSetup._();
  static $pb.GeneratedMessage $_createMessage() => SetSetup._();
  @$core.override
  SetSetup createEmptyInstance() => SetSetup._();
  @$core.pragma('dart2js:noInline')
  static SetSetup getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetSetup>(SetSetup.$_createMessage);
  static SetSetup? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<SetupBinding> get bindings => $_getList(0);

  /// The Setup's FX song (E36, spec §5): a card path such as "SONGS/MY SONG.XML" whose Song FX and tempo the Setup
  /// plays under. Empty: None, the blank song's defaults.
  @$pb.TagNumber(2)
  $core.String get fxSong => $_getSZ(1);
  @$pb.TagNumber(2)
  set fxSong($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasFxSong() => $_has(1);
  @$pb.TagNumber(2)
  void clearFxSong() => $_clearField(2);

  /// Editor channel (spec-v2 §5.2, §10.3): 0 = Auto (highest unbound channel), 1..16 = explicit MIDI channel.
  @$pb.TagNumber(3)
  $core.int get editorChannel => $_getIZ(2);
  @$pb.TagNumber(3)
  set editorChannel($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasEditorChannel() => $_has(2);
  @$pb.TagNumber(3)
  void clearEditorChannel() => $_clearField(3);
}

class Audition extends $pb.GeneratedMessage {
  factory Audition({
    $core.String? path,
    $core.int? note,
    $core.int? velocity,
    $core.int? ms,
    $core.int? startFrame,
    $core.int? endFrame,
  }) {
    final result = Audition._();
    if (path != null) result.path = path;
    if (note != null) result.note = note;
    if (velocity != null) result.velocity = velocity;
    if (ms != null) result.ms = ms;
    if (startFrame != null) result.startFrame = startFrame;
    if (endFrame != null) result.endFrame = endFrame;
    return result;
  }

  Audition._();

  factory Audition.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Audition()..mergeFromBuffer(data, registry);
  factory Audition.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Audition()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Audition',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Audition.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..aI(2, _omitFieldNames ? '' : 'note', fieldType: $pb.PbFieldType.OU3)
    ..aI(3, _omitFieldNames ? '' : 'velocity', fieldType: $pb.PbFieldType.OU3)
    ..aI(4, _omitFieldNames ? '' : 'ms', fieldType: $pb.PbFieldType.OU3)
    ..aI(5, _omitFieldNames ? '' : 'startFrame', fieldType: $pb.PbFieldType.OU3)
    ..aI(6, _omitFieldNames ? '' : 'endFrame', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Audition clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Audition copyWith(void Function(Audition) updates) =>
      super.copyWith((message) => updates(message as Audition)) as Audition;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Audition() / Audition.new instead')
  static Audition create() => Audition._();
  static $pb.GeneratedMessage $_createMessage() => Audition._();
  @$core.override
  Audition createEmptyInstance() => Audition._();
  @$core.pragma('dart2js:noInline')
  static Audition getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Audition>(Audition.$_createMessage);
  static Audition? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get note => $_getIZ(1);
  @$pb.TagNumber(2)
  set note($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasNote() => $_has(1);
  @$pb.TagNumber(2)
  void clearNote() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get velocity => $_getIZ(2);
  @$pb.TagNumber(3)
  set velocity($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasVelocity() => $_has(2);
  @$pb.TagNumber(3)
  void clearVelocity() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.int get ms => $_getIZ(3);
  @$pb.TagNumber(4)
  set ms($core.int value) => $_setUnsignedInt32(3, value);
  @$pb.TagNumber(4)
  $core.bool hasMs() => $_has(3);
  @$pb.TagNumber(4)
  void clearMs() => $_clearField(4);

  /// A .wav's frame range, in the file's own frames (spec-v2 §13.6: hearing a slice before slicing). Both 0: the whole
  /// file, as before; end_frame 0: to the file's end. Refused (ErrorReply{audition}) when start_frame >= end_frame or
  /// the range passes the file's end. Ignored for a preset path. `ms` still caps how long it plays (0: the whole range).
  @$pb.TagNumber(5)
  $core.int get startFrame => $_getIZ(4);
  @$pb.TagNumber(5)
  set startFrame($core.int value) => $_setUnsignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasStartFrame() => $_has(4);
  @$pb.TagNumber(5)
  void clearStartFrame() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.int get endFrame => $_getIZ(5);
  @$pb.TagNumber(6)
  set endFrame($core.int value) => $_setUnsignedInt32(5, value);
  @$pb.TagNumber(6)
  $core.bool hasEndFrame() => $_has(5);
  @$pb.TagNumber(6)
  void clearEndFrame() => $_clearField(6);
}

class Note extends $pb.GeneratedMessage {
  factory Note({
    $core.int? channel,
    $core.int? note,
    $core.int? velocity,
    $core.bool? on,
  }) {
    final result = Note._();
    if (channel != null) result.channel = channel;
    if (note != null) result.note = note;
    if (velocity != null) result.velocity = velocity;
    if (on != null) result.on = on;
    return result;
  }

  Note._();

  factory Note.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Note()..mergeFromBuffer(data, registry);
  factory Note.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Note()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Note',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Note.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'channel', fieldType: $pb.PbFieldType.OU3)
    ..aI(2, _omitFieldNames ? '' : 'note', fieldType: $pb.PbFieldType.OU3)
    ..aI(3, _omitFieldNames ? '' : 'velocity', fieldType: $pb.PbFieldType.OU3)
    ..aOB(4, _omitFieldNames ? '' : 'on')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Note clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Note copyWith(void Function(Note) updates) =>
      super.copyWith((message) => updates(message as Note)) as Note;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Note() / Note.new instead')
  static Note create() => Note._();
  static $pb.GeneratedMessage $_createMessage() => Note._();
  @$core.override
  Note createEmptyInstance() => Note._();
  @$core.pragma('dart2js:noInline')
  static Note getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Note>(Note.$_createMessage);
  static Note? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get channel => $_getIZ(0);
  @$pb.TagNumber(1)
  set channel($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannel() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannel() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get note => $_getIZ(1);
  @$pb.TagNumber(2)
  set note($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasNote() => $_has(1);
  @$pb.TagNumber(2)
  void clearNote() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get velocity => $_getIZ(2);
  @$pb.TagNumber(3)
  set velocity($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasVelocity() => $_has(2);
  @$pb.TagNumber(3)
  void clearVelocity() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.bool get on => $_getBF(3);
  @$pb.TagNumber(4)
  set on($core.bool value) => $_setBool(3, value);
  @$pb.TagNumber(4)
  $core.bool hasOn() => $_has(3);
  @$pb.TagNumber(4)
  void clearOn() => $_clearField(4);
}

class SetDevices extends $pb.GeneratedMessage {
  factory SetDevices({
    $core.String? audioOutput,
    $core.Iterable<$core.String>? midiInputs,
    $core.String? delugePort,
  }) {
    final result = SetDevices._();
    if (audioOutput != null) result.audioOutput = audioOutput;
    if (midiInputs != null) result.midiInputs.addAll(midiInputs);
    if (delugePort != null) result.delugePort = delugePort;
    return result;
  }

  SetDevices._();

  factory SetDevices.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetDevices()..mergeFromBuffer(data, registry);
  factory SetDevices.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetDevices()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetDevices',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SetDevices.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'audioOutput')
    ..pPS(2, _omitFieldNames ? '' : 'midiInputs')
    ..aOS(3, _omitFieldNames ? '' : 'delugePort')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetDevices clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetDevices copyWith(void Function(SetDevices) updates) =>
      super.copyWith((message) => updates(message as SetDevices)) as SetDevices;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SetDevices() / SetDevices.new instead')
  static SetDevices create() => SetDevices._();
  static $pb.GeneratedMessage $_createMessage() => SetDevices._();
  @$core.override
  SetDevices createEmptyInstance() => SetDevices._();
  @$core.pragma('dart2js:noInline')
  static SetDevices getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetDevices>(SetDevices.$_createMessage);
  static SetDevices? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get audioOutput => $_getSZ(0);
  @$pb.TagNumber(1)
  set audioOutput($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAudioOutput() => $_has(0);
  @$pb.TagNumber(1)
  void clearAudioOutput() => $_clearField(1);

  @$pb.TagNumber(2)
  $pb.PbList<$core.String> get midiInputs => $_getList(1);

  @$pb.TagNumber(3)
  $core.String get delugePort => $_getSZ(2);
  @$pb.TagNumber(3)
  set delugePort($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDelugePort() => $_has(2);
  @$pb.TagNumber(3)
  void clearDelugePort() => $_clearField(3);
}

class Shutdown extends $pb.GeneratedMessage {
  factory Shutdown() => Shutdown._();

  Shutdown._();

  factory Shutdown.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Shutdown()..mergeFromBuffer(data, registry);
  factory Shutdown.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Shutdown()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Shutdown',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Shutdown.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Shutdown clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Shutdown copyWith(void Function(Shutdown) updates) =>
      super.copyWith((message) => updates(message as Shutdown)) as Shutdown;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Shutdown() / Shutdown.new instead')
  static Shutdown create() => Shutdown._();
  static $pb.GeneratedMessage $_createMessage() => Shutdown._();
  @$core.override
  Shutdown createEmptyInstance() => Shutdown._();
  @$core.pragma('dart2js:noInline')
  static Shutdown getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Shutdown>(Shutdown.$_createMessage);
  static Shutdown? _defaultInstance;
}

class SoundPickXml extends $pb.GeneratedMessage {
  factory SoundPickXml({
    $core.String? name,
    $core.String? xml,
  }) {
    final result = SoundPickXml._();
    if (name != null) result.name = name;
    if (xml != null) result.xml = xml;
    return result;
  }

  SoundPickXml._();

  factory SoundPickXml.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundPickXml()..mergeFromBuffer(data, registry);
  factory SoundPickXml.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundPickXml()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SoundPickXml',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SoundPickXml.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..aOS(2, _omitFieldNames ? '' : 'xml')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundPickXml clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundPickXml copyWith(void Function(SoundPickXml) updates) =>
      super.copyWith((message) => updates(message as SoundPickXml))
          as SoundPickXml;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SoundPickXml() / SoundPickXml.new instead')
  static SoundPickXml create() => SoundPickXml._();
  static $pb.GeneratedMessage $_createMessage() => SoundPickXml._();
  @$core.override
  SoundPickXml createEmptyInstance() => SoundPickXml._();
  @$core.pragma('dart2js:noInline')
  static SoundPickXml getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SoundPickXml>(
          SoundPickXml.$_createMessage);
  static SoundPickXml? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get xml => $_getSZ(1);
  @$pb.TagNumber(2)
  set xml($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasXml() => $_has(1);
  @$pb.TagNumber(2)
  void clearXml() => $_clearField(2);
}

class SoundPickEditor extends $pb.GeneratedMessage {
  factory SoundPickEditor() => SoundPickEditor._();

  SoundPickEditor._();

  factory SoundPickEditor.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundPickEditor()..mergeFromBuffer(data, registry);
  factory SoundPickEditor.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundPickEditor()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SoundPickEditor',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SoundPickEditor.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundPickEditor clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundPickEditor copyWith(void Function(SoundPickEditor) updates) =>
      super.copyWith((message) => updates(message as SoundPickEditor))
          as SoundPickEditor;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SoundPickEditor() / SoundPickEditor.new instead')
  static SoundPickEditor create() => SoundPickEditor._();
  static $pb.GeneratedMessage $_createMessage() => SoundPickEditor._();
  @$core.override
  SoundPickEditor createEmptyInstance() => SoundPickEditor._();
  @$core.pragma('dart2js:noInline')
  static SoundPickEditor getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SoundPickEditor>(
          SoundPickEditor.$_createMessage);
  static SoundPickEditor? _defaultInstance;
}

enum SoundPick_Target { part, lane, notSet }

enum SoundPick_Sound { path, xml, editor, notSet }

class SoundPick extends $pb.GeneratedMessage {
  factory SoundPick({
    $core.int? part,
    $core.int? lane,
    $core.String? path,
    SoundPickXml? xml,
    SoundPickEditor? editor,
  }) {
    final result = SoundPick._();
    if (part != null) result.part = part;
    if (lane != null) result.lane = lane;
    if (path != null) result.path = path;
    if (xml != null) result.xml = xml;
    if (editor != null) result.editor = editor;
    return result;
  }

  SoundPick._();

  factory SoundPick.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundPick()..mergeFromBuffer(data, registry);
  factory SoundPick.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundPick()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, SoundPick_Target> _SoundPick_TargetByTag = {
    1: SoundPick_Target.part,
    2: SoundPick_Target.lane,
    0: SoundPick_Target.notSet
  };
  static const $core.Map<$core.int, SoundPick_Sound> _SoundPick_SoundByTag = {
    3: SoundPick_Sound.path,
    4: SoundPick_Sound.xml,
    5: SoundPick_Sound.editor,
    0: SoundPick_Sound.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SoundPick',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SoundPick.$_createMessage)
    ..oo(0, [1, 2])
    ..oo(1, [3, 4, 5])
    ..aI(1, _omitFieldNames ? '' : 'part', fieldType: $pb.PbFieldType.OU3)
    ..aI(2, _omitFieldNames ? '' : 'lane', fieldType: $pb.PbFieldType.OU3)
    ..aOS(3, _omitFieldNames ? '' : 'path')
    ..aOM<SoundPickXml>(4, _omitFieldNames ? '' : 'xml',
        subBuilder: SoundPickXml.$_createMessage)
    ..aOM<SoundPickEditor>(5, _omitFieldNames ? '' : 'editor',
        subBuilder: SoundPickEditor.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundPick clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundPick copyWith(void Function(SoundPick) updates) =>
      super.copyWith((message) => updates(message as SoundPick)) as SoundPick;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SoundPick() / SoundPick.new instead')
  static SoundPick create() => SoundPick._();
  static $pb.GeneratedMessage $_createMessage() => SoundPick._();
  @$core.override
  SoundPick createEmptyInstance() => SoundPick._();
  @$core.pragma('dart2js:noInline')
  static SoundPick getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SoundPick>(SoundPick.$_createMessage);
  static SoundPick? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  SoundPick_Target whichTarget() => _SoundPick_TargetByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  void clearTarget() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  SoundPick_Sound whichSound() => _SoundPick_SoundByTag[$_whichOneof(1)]!;
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  void clearSound() => $_clearField($_whichOneof(1));

  @$pb.TagNumber(1)
  $core.int get part => $_getIZ(0);
  @$pb.TagNumber(1)
  set part($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPart() => $_has(0);
  @$pb.TagNumber(1)
  void clearPart() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get lane => $_getIZ(1);
  @$pb.TagNumber(2)
  set lane($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasLane() => $_has(1);
  @$pb.TagNumber(2)
  void clearLane() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get path => $_getSZ(2);
  @$pb.TagNumber(3)
  set path($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPath() => $_has(2);
  @$pb.TagNumber(3)
  void clearPath() => $_clearField(3);

  @$pb.TagNumber(4)
  SoundPickXml get xml => $_getN(3);
  @$pb.TagNumber(4)
  set xml(SoundPickXml value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasXml() => $_has(3);
  @$pb.TagNumber(4)
  void clearXml() => $_clearField(4);
  @$pb.TagNumber(4)
  SoundPickXml ensureXml() => $_ensure(3);

  @$pb.TagNumber(5)
  SoundPickEditor get editor => $_getN(4);
  @$pb.TagNumber(5)
  set editor(SoundPickEditor value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasEditor() => $_has(4);
  @$pb.TagNumber(5)
  void clearEditor() => $_clearField(5);
  @$pb.TagNumber(5)
  SoundPickEditor ensureEditor() => $_ensure(4);
}

class Recipe extends $pb.GeneratedMessage {
  factory Recipe({
    $core.String? genre,
    $core.int? seed,
    $core.int? entropy,
    $core.Iterable<$core.int>? macros,
    $core.double? tempo,
    $core.int? key,
    $core.int? scale,
    $core.int? swing,
    $core.Iterable<SoundPick>? picks,
    $core.String? scaleName,
  }) {
    final result = Recipe._();
    if (genre != null) result.genre = genre;
    if (seed != null) result.seed = seed;
    if (entropy != null) result.entropy = entropy;
    if (macros != null) result.macros.addAll(macros);
    if (tempo != null) result.tempo = tempo;
    if (key != null) result.key = key;
    if (scale != null) result.scale = scale;
    if (swing != null) result.swing = swing;
    if (picks != null) result.picks.addAll(picks);
    if (scaleName != null) result.scaleName = scaleName;
    return result;
  }

  Recipe._();

  factory Recipe.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Recipe()..mergeFromBuffer(data, registry);
  factory Recipe.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Recipe()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Recipe',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Recipe.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'genre')
    ..aI(2, _omitFieldNames ? '' : 'seed', fieldType: $pb.PbFieldType.OU3)
    ..aI(3, _omitFieldNames ? '' : 'entropy', fieldType: $pb.PbFieldType.OU3)
    ..p<$core.int>(4, _omitFieldNames ? '' : 'macros', $pb.PbFieldType.K3)
    ..aD(5, _omitFieldNames ? '' : 'tempo')
    ..aI(6, _omitFieldNames ? '' : 'key', fieldType: $pb.PbFieldType.OU3)
    ..aI(7, _omitFieldNames ? '' : 'scale', fieldType: $pb.PbFieldType.OU3)
    ..aI(8, _omitFieldNames ? '' : 'swing')
    ..pPM<SoundPick>(9, _omitFieldNames ? '' : 'picks',
        subBuilder: SoundPick.$_createMessage)
    ..aOS(10, _omitFieldNames ? '' : 'scaleName')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Recipe clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Recipe copyWith(void Function(Recipe) updates) =>
      super.copyWith((message) => updates(message as Recipe)) as Recipe;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Recipe() / Recipe.new instead')
  static Recipe create() => Recipe._();
  static $pb.GeneratedMessage $_createMessage() => Recipe._();
  @$core.override
  Recipe createEmptyInstance() => Recipe._();
  @$core.pragma('dart2js:noInline')
  static Recipe getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Recipe>(Recipe.$_createMessage);
  static Recipe? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get genre => $_getSZ(0);
  @$pb.TagNumber(1)
  set genre($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasGenre() => $_has(0);
  @$pb.TagNumber(1)
  void clearGenre() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get seed => $_getIZ(1);
  @$pb.TagNumber(2)
  set seed($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSeed() => $_has(1);
  @$pb.TagNumber(2)
  void clearSeed() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get entropy => $_getIZ(2);
  @$pb.TagNumber(3)
  set entropy($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasEntropy() => $_has(2);
  @$pb.TagNumber(3)
  void clearEntropy() => $_clearField(3);

  @$pb.TagNumber(4)
  $pb.PbList<$core.int> get macros => $_getList(3);

  @$pb.TagNumber(5)
  $core.double get tempo => $_getN(4);
  @$pb.TagNumber(5)
  set tempo($core.double value) => $_setDouble(4, value);
  @$pb.TagNumber(5)
  $core.bool hasTempo() => $_has(4);
  @$pb.TagNumber(5)
  void clearTempo() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.int get key => $_getIZ(5);
  @$pb.TagNumber(6)
  set key($core.int value) => $_setUnsignedInt32(5, value);
  @$pb.TagNumber(6)
  $core.bool hasKey() => $_has(5);
  @$pb.TagNumber(6)
  void clearKey() => $_clearField(6);

  @$pb.TagNumber(7)
  $core.int get scale => $_getIZ(6);
  @$pb.TagNumber(7)
  set scale($core.int value) => $_setUnsignedInt32(6, value);
  @$pb.TagNumber(7)
  $core.bool hasScale() => $_has(6);
  @$pb.TagNumber(7)
  void clearScale() => $_clearField(7);

  @$pb.TagNumber(8)
  $core.int get swing => $_getIZ(7);
  @$pb.TagNumber(8)
  set swing($core.int value) => $_setSignedInt32(7, value);
  @$pb.TagNumber(8)
  $core.bool hasSwing() => $_has(7);
  @$pb.TagNumber(8)
  void clearSwing() => $_clearField(8);

  @$pb.TagNumber(9)
  $pb.PbList<SoundPick> get picks => $_getList(8);

  @$pb.TagNumber(10)
  $core.String get scaleName => $_getSZ(9);
  @$pb.TagNumber(10)
  set scaleName($core.String value) => $_setString(9, value);
  @$pb.TagNumber(10)
  $core.bool hasScaleName() => $_has(9);
  @$pb.TagNumber(10)
  void clearScaleName() => $_clearField(10);
}

class RenderPiece extends $pb.GeneratedMessage {
  factory RenderPiece({
    $core.String? id,
    Recipe? recipe,
    $core.double? lengthS,
    $core.String? wavPath,
  }) {
    final result = RenderPiece._();
    if (id != null) result.id = id;
    if (recipe != null) result.recipe = recipe;
    if (lengthS != null) result.lengthS = lengthS;
    if (wavPath != null) result.wavPath = wavPath;
    return result;
  }

  RenderPiece._();

  factory RenderPiece.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenderPiece()..mergeFromBuffer(data, registry);
  factory RenderPiece.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenderPiece()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RenderPiece',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: RenderPiece.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOM<Recipe>(2, _omitFieldNames ? '' : 'recipe',
        subBuilder: Recipe.$_createMessage)
    ..aD(3, _omitFieldNames ? '' : 'lengthS')
    ..aOS(4, _omitFieldNames ? '' : 'wavPath')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenderPiece clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenderPiece copyWith(void Function(RenderPiece) updates) =>
      super.copyWith((message) => updates(message as RenderPiece))
          as RenderPiece;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RenderPiece() / RenderPiece.new instead')
  static RenderPiece create() => RenderPiece._();
  static $pb.GeneratedMessage $_createMessage() => RenderPiece._();
  @$core.override
  RenderPiece createEmptyInstance() => RenderPiece._();
  @$core.pragma('dart2js:noInline')
  static RenderPiece getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<RenderPiece>(
          RenderPiece.$_createMessage);
  static RenderPiece? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  Recipe get recipe => $_getN(1);
  @$pb.TagNumber(2)
  set recipe(Recipe value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasRecipe() => $_has(1);
  @$pb.TagNumber(2)
  void clearRecipe() => $_clearField(2);
  @$pb.TagNumber(2)
  Recipe ensureRecipe() => $_ensure(1);

  @$pb.TagNumber(3)
  $core.double get lengthS => $_getN(2);
  @$pb.TagNumber(3)
  set lengthS($core.double value) => $_setDouble(2, value);
  @$pb.TagNumber(3)
  $core.bool hasLengthS() => $_has(2);
  @$pb.TagNumber(3)
  void clearLengthS() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get wavPath => $_getSZ(3);
  @$pb.TagNumber(4)
  set wavPath($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasWavPath() => $_has(3);
  @$pb.TagNumber(4)
  void clearWavPath() => $_clearField(4);
}

class CancelRender extends $pb.GeneratedMessage {
  factory CancelRender({
    $core.String? id,
  }) {
    final result = CancelRender._();
    if (id != null) result.id = id;
    return result;
  }

  CancelRender._();

  factory CancelRender.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CancelRender()..mergeFromBuffer(data, registry);
  factory CancelRender.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CancelRender()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CancelRender',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: CancelRender.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CancelRender clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CancelRender copyWith(void Function(CancelRender) updates) =>
      super.copyWith((message) => updates(message as CancelRender))
          as CancelRender;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CancelRender() / CancelRender.new instead')
  static CancelRender create() => CancelRender._();
  static $pb.GeneratedMessage $_createMessage() => CancelRender._();
  @$core.override
  CancelRender createEmptyInstance() => CancelRender._();
  @$core.pragma('dart2js:noInline')
  static CancelRender getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<CancelRender>(
          CancelRender.$_createMessage);
  static CancelRender? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);
}

class Play extends $pb.GeneratedMessage {
  factory Play({
    $core.String? wavPath,
    $core.double? positionS,
  }) {
    final result = Play._();
    if (wavPath != null) result.wavPath = wavPath;
    if (positionS != null) result.positionS = positionS;
    return result;
  }

  Play._();

  factory Play.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Play()..mergeFromBuffer(data, registry);
  factory Play.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Play()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Play',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Play.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'wavPath')
    ..aD(2, _omitFieldNames ? '' : 'positionS')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Play clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Play copyWith(void Function(Play) updates) =>
      super.copyWith((message) => updates(message as Play)) as Play;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Play() / Play.new instead')
  static Play create() => Play._();
  static $pb.GeneratedMessage $_createMessage() => Play._();
  @$core.override
  Play createEmptyInstance() => Play._();
  @$core.pragma('dart2js:noInline')
  static Play getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Play>(Play.$_createMessage);
  static Play? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get wavPath => $_getSZ(0);
  @$pb.TagNumber(1)
  set wavPath($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasWavPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearWavPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.double get positionS => $_getN(1);
  @$pb.TagNumber(2)
  set positionS($core.double value) => $_setDouble(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPositionS() => $_has(1);
  @$pb.TagNumber(2)
  void clearPositionS() => $_clearField(2);
}

class Seek extends $pb.GeneratedMessage {
  factory Seek({
    $core.double? positionS,
  }) {
    final result = Seek._();
    if (positionS != null) result.positionS = positionS;
    return result;
  }

  Seek._();

  factory Seek.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Seek()..mergeFromBuffer(data, registry);
  factory Seek.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Seek()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Seek',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Seek.$_createMessage)
    ..aD(1, _omitFieldNames ? '' : 'positionS')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Seek clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Seek copyWith(void Function(Seek) updates) =>
      super.copyWith((message) => updates(message as Seek)) as Seek;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Seek() / Seek.new instead')
  static Seek create() => Seek._();
  static $pb.GeneratedMessage $_createMessage() => Seek._();
  @$core.override
  Seek createEmptyInstance() => Seek._();
  @$core.pragma('dart2js:noInline')
  static Seek getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Seek>(Seek.$_createMessage);
  static Seek? _defaultInstance;

  @$pb.TagNumber(1)
  $core.double get positionS => $_getN(0);
  @$pb.TagNumber(1)
  set positionS($core.double value) => $_setDouble(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPositionS() => $_has(0);
  @$pb.TagNumber(1)
  void clearPositionS() => $_clearField(1);
}

class Stop extends $pb.GeneratedMessage {
  factory Stop() => Stop._();

  Stop._();

  factory Stop.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Stop()..mergeFromBuffer(data, registry);
  factory Stop.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Stop()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Stop',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Stop.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Stop clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Stop copyWith(void Function(Stop) updates) =>
      super.copyWith((message) => updates(message as Stop)) as Stop;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Stop() / Stop.new instead')
  static Stop create() => Stop._();
  static $pb.GeneratedMessage $_createMessage() => Stop._();
  @$core.override
  Stop createEmptyInstance() => Stop._();
  @$core.pragma('dart2js:noInline')
  static Stop getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Stop>(Stop.$_createMessage);
  static Stop? _defaultInstance;
}

class PlayPiece extends $pb.GeneratedMessage {
  factory PlayPiece({
    Recipe? recipe,
  }) {
    final result = PlayPiece._();
    if (recipe != null) result.recipe = recipe;
    return result;
  }

  PlayPiece._();

  factory PlayPiece.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PlayPiece()..mergeFromBuffer(data, registry);
  factory PlayPiece.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PlayPiece()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PlayPiece',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: PlayPiece.$_createMessage)
    ..aOM<Recipe>(1, _omitFieldNames ? '' : 'recipe',
        subBuilder: Recipe.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PlayPiece clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PlayPiece copyWith(void Function(PlayPiece) updates) =>
      super.copyWith((message) => updates(message as PlayPiece)) as PlayPiece;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PlayPiece() / PlayPiece.new instead')
  static PlayPiece create() => PlayPiece._();
  static $pb.GeneratedMessage $_createMessage() => PlayPiece._();
  @$core.override
  PlayPiece createEmptyInstance() => PlayPiece._();
  @$core.pragma('dart2js:noInline')
  static PlayPiece getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PlayPiece>(PlayPiece.$_createMessage);
  static PlayPiece? _defaultInstance;

  @$pb.TagNumber(1)
  Recipe get recipe => $_getN(0);
  @$pb.TagNumber(1)
  set recipe(Recipe value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasRecipe() => $_has(0);
  @$pb.TagNumber(1)
  void clearRecipe() => $_clearField(1);
  @$pb.TagNumber(1)
  Recipe ensureRecipe() => $_ensure(0);
}

class StopPiece extends $pb.GeneratedMessage {
  factory StopPiece() => StopPiece._();

  StopPiece._();

  factory StopPiece.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      StopPiece()..mergeFromBuffer(data, registry);
  factory StopPiece.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      StopPiece()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'StopPiece',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: StopPiece.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StopPiece clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StopPiece copyWith(void Function(StopPiece) updates) =>
      super.copyWith((message) => updates(message as StopPiece)) as StopPiece;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use StopPiece() / StopPiece.new instead')
  static StopPiece create() => StopPiece._();
  static $pb.GeneratedMessage $_createMessage() => StopPiece._();
  @$core.override
  StopPiece createEmptyInstance() => StopPiece._();
  @$core.pragma('dart2js:noInline')
  static StopPiece getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<StopPiece>(StopPiece.$_createMessage);
  static StopPiece? _defaultInstance;
}

class Hello extends $pb.GeneratedMessage {
  factory Hello({
    $core.int? protocolVersion,
    $core.String? engineVersion,
    $core.String? firmwareCommit,
    $core.Iterable<$core.String>? capabilities,
  }) {
    final result = Hello._();
    if (protocolVersion != null) result.protocolVersion = protocolVersion;
    if (engineVersion != null) result.engineVersion = engineVersion;
    if (firmwareCommit != null) result.firmwareCommit = firmwareCommit;
    if (capabilities != null) result.capabilities.addAll(capabilities);
    return result;
  }

  Hello._();

  factory Hello.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Hello()..mergeFromBuffer(data, registry);
  factory Hello.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Hello()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Hello',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Hello.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'protocolVersion',
        fieldType: $pb.PbFieldType.OU3)
    ..aOS(2, _omitFieldNames ? '' : 'engineVersion')
    ..aOS(3, _omitFieldNames ? '' : 'firmwareCommit')
    ..pPS(4, _omitFieldNames ? '' : 'capabilities')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Hello clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Hello copyWith(void Function(Hello) updates) =>
      super.copyWith((message) => updates(message as Hello)) as Hello;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Hello() / Hello.new instead')
  static Hello create() => Hello._();
  static $pb.GeneratedMessage $_createMessage() => Hello._();
  @$core.override
  Hello createEmptyInstance() => Hello._();
  @$core.pragma('dart2js:noInline')
  static Hello getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Hello>(Hello.$_createMessage);
  static Hello? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get protocolVersion => $_getIZ(0);
  @$pb.TagNumber(1)
  set protocolVersion($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasProtocolVersion() => $_has(0);
  @$pb.TagNumber(1)
  void clearProtocolVersion() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get engineVersion => $_getSZ(1);
  @$pb.TagNumber(2)
  set engineVersion($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasEngineVersion() => $_has(1);
  @$pb.TagNumber(2)
  void clearEngineVersion() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get firmwareCommit => $_getSZ(2);
  @$pb.TagNumber(3)
  set firmwareCommit($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasFirmwareCommit() => $_has(2);
  @$pb.TagNumber(3)
  void clearFirmwareCommit() => $_clearField(3);

  /// Subset of v1: "setups", "audition", "pieces", "render", "play_live";
  /// v2 (spec-v2 §10.1): "editor", "save", "send_to_deluge", "roll", "try_in_piece", "try_unsaved", "kits".
  @$pb.TagNumber(4)
  $pb.PbList<$core.String> get capabilities => $_getList(3);
}

class Heartbeat extends $pb.GeneratedMessage {
  factory Heartbeat({
    $core.int? voices,
    $core.double? cpuLoad,
    $fixnum.Int64? underruns,
  }) {
    final result = Heartbeat._();
    if (voices != null) result.voices = voices;
    if (cpuLoad != null) result.cpuLoad = cpuLoad;
    if (underruns != null) result.underruns = underruns;
    return result;
  }

  Heartbeat._();

  factory Heartbeat.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Heartbeat()..mergeFromBuffer(data, registry);
  factory Heartbeat.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Heartbeat()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Heartbeat',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Heartbeat.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'voices', fieldType: $pb.PbFieldType.OU3)
    ..aD(2, _omitFieldNames ? '' : 'cpuLoad', fieldType: $pb.PbFieldType.OF)
    ..a<$fixnum.Int64>(
        3, _omitFieldNames ? '' : 'underruns', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Heartbeat clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Heartbeat copyWith(void Function(Heartbeat) updates) =>
      super.copyWith((message) => updates(message as Heartbeat)) as Heartbeat;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Heartbeat() / Heartbeat.new instead')
  static Heartbeat create() => Heartbeat._();
  static $pb.GeneratedMessage $_createMessage() => Heartbeat._();
  @$core.override
  Heartbeat createEmptyInstance() => Heartbeat._();
  @$core.pragma('dart2js:noInline')
  static Heartbeat getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Heartbeat>(Heartbeat.$_createMessage);
  static Heartbeat? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get voices => $_getIZ(0);
  @$pb.TagNumber(1)
  set voices($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasVoices() => $_has(0);
  @$pb.TagNumber(1)
  void clearVoices() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.double get cpuLoad => $_getN(1);
  @$pb.TagNumber(2)
  set cpuLoad($core.double value) => $_setFloat(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCpuLoad() => $_has(1);
  @$pb.TagNumber(2)
  void clearCpuLoad() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get underruns => $_getI64(2);
  @$pb.TagNumber(3)
  set underruns($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasUnderruns() => $_has(2);
  @$pb.TagNumber(3)
  void clearUnderruns() => $_clearField(3);
}

class CardProgress extends $pb.GeneratedMessage {
  factory CardProgress({
    $core.int? done,
    $core.int? total,
  }) {
    final result = CardProgress._();
    if (done != null) result.done = done;
    if (total != null) result.total = total;
    return result;
  }

  CardProgress._();

  factory CardProgress.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CardProgress()..mergeFromBuffer(data, registry);
  factory CardProgress.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CardProgress()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CardProgress',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: CardProgress.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'done', fieldType: $pb.PbFieldType.OU3)
    ..aI(2, _omitFieldNames ? '' : 'total', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CardProgress clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CardProgress copyWith(void Function(CardProgress) updates) =>
      super.copyWith((message) => updates(message as CardProgress))
          as CardProgress;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CardProgress() / CardProgress.new instead')
  static CardProgress create() => CardProgress._();
  static $pb.GeneratedMessage $_createMessage() => CardProgress._();
  @$core.override
  CardProgress createEmptyInstance() => CardProgress._();
  @$core.pragma('dart2js:noInline')
  static CardProgress getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<CardProgress>(
          CardProgress.$_createMessage);
  static CardProgress? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get done => $_getIZ(0);
  @$pb.TagNumber(1)
  set done($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDone() => $_has(0);
  @$pb.TagNumber(1)
  void clearDone() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get total => $_getIZ(1);
  @$pb.TagNumber(2)
  set total($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTotal() => $_has(1);
  @$pb.TagNumber(2)
  void clearTotal() => $_clearField(2);
}

class CardReady extends $pb.GeneratedMessage {
  factory CardReady() => CardReady._();

  CardReady._();

  factory CardReady.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CardReady()..mergeFromBuffer(data, registry);
  factory CardReady.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CardReady()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CardReady',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: CardReady.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CardReady clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CardReady copyWith(void Function(CardReady) updates) =>
      super.copyWith((message) => updates(message as CardReady)) as CardReady;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CardReady() / CardReady.new instead')
  static CardReady create() => CardReady._();
  static $pb.GeneratedMessage $_createMessage() => CardReady._();
  @$core.override
  CardReady createEmptyInstance() => CardReady._();
  @$core.pragma('dart2js:noInline')
  static CardReady getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CardReady>(CardReady.$_createMessage);
  static CardReady? _defaultInstance;
}

class CardError extends $pb.GeneratedMessage {
  factory CardError({
    $core.String? text,
  }) {
    final result = CardError._();
    if (text != null) result.text = text;
    return result;
  }

  CardError._();

  factory CardError.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CardError()..mergeFromBuffer(data, registry);
  factory CardError.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CardError()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CardError',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: CardError.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'text')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CardError clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CardError copyWith(void Function(CardError) updates) =>
      super.copyWith((message) => updates(message as CardError)) as CardError;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CardError() / CardError.new instead')
  static CardError create() => CardError._();
  static $pb.GeneratedMessage $_createMessage() => CardError._();
  @$core.override
  CardError createEmptyInstance() => CardError._();
  @$core.pragma('dart2js:noInline')
  static CardError getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CardError>(CardError.$_createMessage);
  static CardError? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get text => $_getSZ(0);
  @$pb.TagNumber(1)
  set text($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasText() => $_has(0);
  @$pb.TagNumber(1)
  void clearText() => $_clearField(1);
}

enum CardStatus_State { progress, ready, error, notSet }

class CardStatus extends $pb.GeneratedMessage {
  factory CardStatus({
    CardProgress? progress,
    CardReady? ready,
    CardError? error,
  }) {
    final result = CardStatus._();
    if (progress != null) result.progress = progress;
    if (ready != null) result.ready = ready;
    if (error != null) result.error = error;
    return result;
  }

  CardStatus._();

  factory CardStatus.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CardStatus()..mergeFromBuffer(data, registry);
  factory CardStatus.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CardStatus()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, CardStatus_State> _CardStatus_StateByTag = {
    1: CardStatus_State.progress,
    2: CardStatus_State.ready,
    3: CardStatus_State.error,
    0: CardStatus_State.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CardStatus',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: CardStatus.$_createMessage)
    ..oo(0, [1, 2, 3])
    ..aOM<CardProgress>(1, _omitFieldNames ? '' : 'progress',
        subBuilder: CardProgress.$_createMessage)
    ..aOM<CardReady>(2, _omitFieldNames ? '' : 'ready',
        subBuilder: CardReady.$_createMessage)
    ..aOM<CardError>(3, _omitFieldNames ? '' : 'error',
        subBuilder: CardError.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CardStatus clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CardStatus copyWith(void Function(CardStatus) updates) =>
      super.copyWith((message) => updates(message as CardStatus)) as CardStatus;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CardStatus() / CardStatus.new instead')
  static CardStatus create() => CardStatus._();
  static $pb.GeneratedMessage $_createMessage() => CardStatus._();
  @$core.override
  CardStatus createEmptyInstance() => CardStatus._();
  @$core.pragma('dart2js:noInline')
  static CardStatus getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CardStatus>(CardStatus.$_createMessage);
  static CardStatus? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  CardStatus_State whichState() => _CardStatus_StateByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  void clearState() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  CardProgress get progress => $_getN(0);
  @$pb.TagNumber(1)
  set progress(CardProgress value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasProgress() => $_has(0);
  @$pb.TagNumber(1)
  void clearProgress() => $_clearField(1);
  @$pb.TagNumber(1)
  CardProgress ensureProgress() => $_ensure(0);

  @$pb.TagNumber(2)
  CardReady get ready => $_getN(1);
  @$pb.TagNumber(2)
  set ready(CardReady value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasReady() => $_has(1);
  @$pb.TagNumber(2)
  void clearReady() => $_clearField(2);
  @$pb.TagNumber(2)
  CardReady ensureReady() => $_ensure(1);

  @$pb.TagNumber(3)
  CardError get error => $_getN(2);
  @$pb.TagNumber(3)
  set error(CardError value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasError() => $_has(2);
  @$pb.TagNumber(3)
  void clearError() => $_clearField(3);
  @$pb.TagNumber(3)
  CardError ensureError() => $_ensure(2);
}

class PresetEntry extends $pb.GeneratedMessage {
  factory PresetEntry({
    $core.String? path,
    $core.String? name,
  }) {
    final result = PresetEntry._();
    if (path != null) result.path = path;
    if (name != null) result.name = name;
    return result;
  }

  PresetEntry._();

  factory PresetEntry.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PresetEntry()..mergeFromBuffer(data, registry);
  factory PresetEntry.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PresetEntry()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PresetEntry',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: PresetEntry.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PresetEntry clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PresetEntry copyWith(void Function(PresetEntry) updates) =>
      super.copyWith((message) => updates(message as PresetEntry))
          as PresetEntry;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PresetEntry() / PresetEntry.new instead')
  static PresetEntry create() => PresetEntry._();
  static $pb.GeneratedMessage $_createMessage() => PresetEntry._();
  @$core.override
  PresetEntry createEmptyInstance() => PresetEntry._();
  @$core.pragma('dart2js:noInline')
  static PresetEntry getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PresetEntry>(
          PresetEntry.$_createMessage);
  static PresetEntry? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);
}

class Catalog extends $pb.GeneratedMessage {
  factory Catalog({
    $core.Iterable<PresetEntry>? synths,
    $core.Iterable<PresetEntry>? kits,
    $core.Iterable<PresetEntry>? songs,
  }) {
    final result = Catalog._();
    if (synths != null) result.synths.addAll(synths);
    if (kits != null) result.kits.addAll(kits);
    if (songs != null) result.songs.addAll(songs);
    return result;
  }

  Catalog._();

  factory Catalog.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Catalog()..mergeFromBuffer(data, registry);
  factory Catalog.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Catalog()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Catalog',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Catalog.$_createMessage)
    ..pPM<PresetEntry>(1, _omitFieldNames ? '' : 'synths',
        subBuilder: PresetEntry.$_createMessage)
    ..pPM<PresetEntry>(2, _omitFieldNames ? '' : 'kits',
        subBuilder: PresetEntry.$_createMessage)
    ..pPM<PresetEntry>(3, _omitFieldNames ? '' : 'songs',
        subBuilder: PresetEntry.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Catalog clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Catalog copyWith(void Function(Catalog) updates) =>
      super.copyWith((message) => updates(message as Catalog)) as Catalog;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Catalog() / Catalog.new instead')
  static Catalog create() => Catalog._();
  static $pb.GeneratedMessage $_createMessage() => Catalog._();
  @$core.override
  Catalog createEmptyInstance() => Catalog._();
  @$core.pragma('dart2js:noInline')
  static Catalog getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Catalog>(Catalog.$_createMessage);
  static Catalog? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<PresetEntry> get synths => $_getList(0);

  @$pb.TagNumber(2)
  $pb.PbList<PresetEntry> get kits => $_getList(1);

  @$pb.TagNumber(3)
  $pb.PbList<PresetEntry> get songs => $_getList(2);
}

class PaletteEntry extends $pb.GeneratedMessage {
  factory PaletteEntry({
    $core.String? path,
    $core.int? weight,
  }) {
    final result = PaletteEntry._();
    if (path != null) result.path = path;
    if (weight != null) result.weight = weight;
    return result;
  }

  PaletteEntry._();

  factory PaletteEntry.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PaletteEntry()..mergeFromBuffer(data, registry);
  factory PaletteEntry.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PaletteEntry()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PaletteEntry',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: PaletteEntry.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..aI(2, _omitFieldNames ? '' : 'weight', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PaletteEntry clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PaletteEntry copyWith(void Function(PaletteEntry) updates) =>
      super.copyWith((message) => updates(message as PaletteEntry))
          as PaletteEntry;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PaletteEntry() / PaletteEntry.new instead')
  static PaletteEntry create() => PaletteEntry._();
  static $pb.GeneratedMessage $_createMessage() => PaletteEntry._();
  @$core.override
  PaletteEntry createEmptyInstance() => PaletteEntry._();
  @$core.pragma('dart2js:noInline')
  static PaletteEntry getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PaletteEntry>(
          PaletteEntry.$_createMessage);
  static PaletteEntry? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  /// Relative roll weight; share = weight / sum(weights). A synth part's: its Palette table's weight. A lane's: how many
  /// of 1000 fixed-entropy rolls of the firmware's own sound roll picked it on this card (E15).
  @$pb.TagNumber(2)
  $core.int get weight => $_getIZ(1);
  @$pb.TagNumber(2)
  set weight($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasWeight() => $_has(1);
  @$pb.TagNumber(2)
  void clearWeight() => $_clearField(2);
}

class LaneInfo extends $pb.GeneratedMessage {
  factory LaneInfo({
    $core.int? index,
    $core.String? name,
    $core.Iterable<PaletteEntry>? palette,
  }) {
    final result = LaneInfo._();
    if (index != null) result.index = index;
    if (name != null) result.name = name;
    if (palette != null) result.palette.addAll(palette);
    return result;
  }

  LaneInfo._();

  factory LaneInfo.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LaneInfo()..mergeFromBuffer(data, registry);
  factory LaneInfo.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LaneInfo()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LaneInfo',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: LaneInfo.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'index', fieldType: $pb.PbFieldType.OU3)
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..pPM<PaletteEntry>(3, _omitFieldNames ? '' : 'palette',
        subBuilder: PaletteEntry.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LaneInfo clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LaneInfo copyWith(void Function(LaneInfo) updates) =>
      super.copyWith((message) => updates(message as LaneInfo)) as LaneInfo;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LaneInfo() / LaneInfo.new instead')
  static LaneInfo create() => LaneInfo._();
  static $pb.GeneratedMessage $_createMessage() => LaneInfo._();
  @$core.override
  LaneInfo createEmptyInstance() => LaneInfo._();
  @$core.pragma('dart2js:noInline')
  static LaneInfo getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LaneInfo>(LaneInfo.$_createMessage);
  static LaneInfo? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get index => $_getIZ(0);
  @$pb.TagNumber(1)
  set index($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasIndex() => $_has(0);
  @$pb.TagNumber(1)
  void clearIndex() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);

  @$pb.TagNumber(3)
  $pb.PbList<PaletteEntry> get palette => $_getList(2);
}

class PartInfo extends $pb.GeneratedMessage {
  factory PartInfo({
    $core.int? index,
    $core.String? name,
    $core.String? role,
    $core.Iterable<PaletteEntry>? palette,
    $core.Iterable<LaneInfo>? lanes,
  }) {
    final result = PartInfo._();
    if (index != null) result.index = index;
    if (name != null) result.name = name;
    if (role != null) result.role = role;
    if (palette != null) result.palette.addAll(palette);
    if (lanes != null) result.lanes.addAll(lanes);
    return result;
  }

  PartInfo._();

  factory PartInfo.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PartInfo()..mergeFromBuffer(data, registry);
  factory PartInfo.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PartInfo()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PartInfo',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: PartInfo.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'index', fieldType: $pb.PbFieldType.OU3)
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..aOS(3, _omitFieldNames ? '' : 'role')
    ..pPM<PaletteEntry>(4, _omitFieldNames ? '' : 'palette',
        subBuilder: PaletteEntry.$_createMessage)
    ..pPM<LaneInfo>(5, _omitFieldNames ? '' : 'lanes',
        subBuilder: LaneInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PartInfo clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PartInfo copyWith(void Function(PartInfo) updates) =>
      super.copyWith((message) => updates(message as PartInfo)) as PartInfo;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PartInfo() / PartInfo.new instead')
  static PartInfo create() => PartInfo._();
  static $pb.GeneratedMessage $_createMessage() => PartInfo._();
  @$core.override
  PartInfo createEmptyInstance() => PartInfo._();
  @$core.pragma('dart2js:noInline')
  static PartInfo getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PartInfo>(PartInfo.$_createMessage);
  static PartInfo? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get index => $_getIZ(0);
  @$pb.TagNumber(1)
  set index($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasIndex() => $_has(0);
  @$pb.TagNumber(1)
  void clearIndex() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get role => $_getSZ(2);
  @$pb.TagNumber(3)
  set role($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasRole() => $_has(2);
  @$pb.TagNumber(3)
  void clearRole() => $_clearField(3);

  @$pb.TagNumber(4)
  $pb.PbList<PaletteEntry> get palette => $_getList(3);

  @$pb.TagNumber(5)
  $pb.PbList<LaneInfo> get lanes => $_getList(4);
}

class GenreInfo extends $pb.GeneratedMessage {
  factory GenreInfo({
    $core.String? id,
    $core.String? name,
    $core.Iterable<PartInfo>? parts,
  }) {
    final result = GenreInfo._();
    if (id != null) result.id = id;
    if (name != null) result.name = name;
    if (parts != null) result.parts.addAll(parts);
    return result;
  }

  GenreInfo._();

  factory GenreInfo.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GenreInfo()..mergeFromBuffer(data, registry);
  factory GenreInfo.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GenreInfo()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GenreInfo',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: GenreInfo.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..pPM<PartInfo>(3, _omitFieldNames ? '' : 'parts',
        subBuilder: PartInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GenreInfo clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GenreInfo copyWith(void Function(GenreInfo) updates) =>
      super.copyWith((message) => updates(message as GenreInfo)) as GenreInfo;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use GenreInfo() / GenreInfo.new instead')
  static GenreInfo create() => GenreInfo._();
  static $pb.GeneratedMessage $_createMessage() => GenreInfo._();
  @$core.override
  GenreInfo createEmptyInstance() => GenreInfo._();
  @$core.pragma('dart2js:noInline')
  static GenreInfo getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GenreInfo>(GenreInfo.$_createMessage);
  static GenreInfo? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);

  @$pb.TagNumber(3)
  $pb.PbList<PartInfo> get parts => $_getList(2);
}

class Genres extends $pb.GeneratedMessage {
  factory Genres({
    $core.Iterable<GenreInfo>? genres,
  }) {
    final result = Genres._();
    if (genres != null) result.genres.addAll(genres);
    return result;
  }

  Genres._();

  factory Genres.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Genres()..mergeFromBuffer(data, registry);
  factory Genres.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Genres()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Genres',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Genres.$_createMessage)
    ..pPM<GenreInfo>(1, _omitFieldNames ? '' : 'genres',
        subBuilder: GenreInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Genres clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Genres copyWith(void Function(Genres) updates) =>
      super.copyWith((message) => updates(message as Genres)) as Genres;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Genres() / Genres.new instead')
  static Genres create() => Genres._();
  static $pb.GeneratedMessage $_createMessage() => Genres._();
  @$core.override
  Genres createEmptyInstance() => Genres._();
  @$core.pragma('dart2js:noInline')
  static Genres getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Genres>(Genres.$_createMessage);
  static Genres? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<GenreInfo> get genres => $_getList(0);
}

class BindingResult extends $pb.GeneratedMessage {
  factory BindingResult({
    $core.int? channel,
    $core.bool? ok,
    $core.String? error,
  }) {
    final result = BindingResult._();
    if (channel != null) result.channel = channel;
    if (ok != null) result.ok = ok;
    if (error != null) result.error = error;
    return result;
  }

  BindingResult._();

  factory BindingResult.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BindingResult()..mergeFromBuffer(data, registry);
  factory BindingResult.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BindingResult()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'BindingResult',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: BindingResult.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'channel', fieldType: $pb.PbFieldType.OU3)
    ..aOB(2, _omitFieldNames ? '' : 'ok')
    ..aOS(3, _omitFieldNames ? '' : 'error')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BindingResult clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BindingResult copyWith(void Function(BindingResult) updates) =>
      super.copyWith((message) => updates(message as BindingResult))
          as BindingResult;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use BindingResult() / BindingResult.new instead')
  static BindingResult create() => BindingResult._();
  static $pb.GeneratedMessage $_createMessage() => BindingResult._();
  @$core.override
  BindingResult createEmptyInstance() => BindingResult._();
  @$core.pragma('dart2js:noInline')
  static BindingResult getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<BindingResult>(
          BindingResult.$_createMessage);
  static BindingResult? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get channel => $_getIZ(0);
  @$pb.TagNumber(1)
  set channel($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannel() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannel() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.bool get ok => $_getBF(1);
  @$pb.TagNumber(2)
  set ok($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOk() => $_has(1);
  @$pb.TagNumber(2)
  void clearOk() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get error => $_getSZ(2);
  @$pb.TagNumber(3)
  set error($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasError() => $_has(2);
  @$pb.TagNumber(3)
  void clearError() => $_clearField(3);
}

/// How the Setup's FX song went (E36): ok false with why when it didn't read (the blank song's defaults apply then).
/// None is always ok.
class FxSongResult extends $pb.GeneratedMessage {
  factory FxSongResult({
    $core.bool? ok,
    $core.String? error,
  }) {
    final result = FxSongResult._();
    if (ok != null) result.ok = ok;
    if (error != null) result.error = error;
    return result;
  }

  FxSongResult._();

  factory FxSongResult.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FxSongResult()..mergeFromBuffer(data, registry);
  factory FxSongResult.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FxSongResult()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FxSongResult',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: FxSongResult.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'ok')
    ..aOS(2, _omitFieldNames ? '' : 'error')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FxSongResult clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FxSongResult copyWith(void Function(FxSongResult) updates) =>
      super.copyWith((message) => updates(message as FxSongResult))
          as FxSongResult;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FxSongResult() / FxSongResult.new instead')
  static FxSongResult create() => FxSongResult._();
  static $pb.GeneratedMessage $_createMessage() => FxSongResult._();
  @$core.override
  FxSongResult createEmptyInstance() => FxSongResult._();
  @$core.pragma('dart2js:noInline')
  static FxSongResult getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<FxSongResult>(
          FxSongResult.$_createMessage);
  static FxSongResult? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get ok => $_getBF(0);
  @$pb.TagNumber(1)
  set ok($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOk() => $_has(0);
  @$pb.TagNumber(1)
  void clearOk() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get error => $_getSZ(1);
  @$pb.TagNumber(2)
  set error($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasError() => $_has(1);
  @$pb.TagNumber(2)
  void clearError() => $_clearField(2);
}

class SetupApplied extends $pb.GeneratedMessage {
  factory SetupApplied({
    $core.Iterable<BindingResult>? results,
    FxSongResult? fxSongResult,
    $core.int? editorChannel,
    $core.bool? editorAllChannels,
  }) {
    final result = SetupApplied._();
    if (results != null) result.results.addAll(results);
    if (fxSongResult != null) result.fxSongResult = fxSongResult;
    if (editorChannel != null) result.editorChannel = editorChannel;
    if (editorAllChannels != null) result.editorAllChannels = editorAllChannels;
    return result;
  }

  SetupApplied._();

  factory SetupApplied.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetupApplied()..mergeFromBuffer(data, registry);
  factory SetupApplied.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetupApplied()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetupApplied',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SetupApplied.$_createMessage)
    ..pPM<BindingResult>(1, _omitFieldNames ? '' : 'results',
        subBuilder: BindingResult.$_createMessage)
    ..aOM<FxSongResult>(2, _omitFieldNames ? '' : 'fxSongResult',
        subBuilder: FxSongResult.$_createMessage)
    ..aI(3, _omitFieldNames ? '' : 'editorChannel',
        fieldType: $pb.PbFieldType.OU3)
    ..aOB(4, _omitFieldNames ? '' : 'editorAllChannels')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetupApplied clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetupApplied copyWith(void Function(SetupApplied) updates) =>
      super.copyWith((message) => updates(message as SetupApplied))
          as SetupApplied;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SetupApplied() / SetupApplied.new instead')
  static SetupApplied create() => SetupApplied._();
  static $pb.GeneratedMessage $_createMessage() => SetupApplied._();
  @$core.override
  SetupApplied createEmptyInstance() => SetupApplied._();
  @$core.pragma('dart2js:noInline')
  static SetupApplied getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SetupApplied>(
          SetupApplied.$_createMessage);
  static SetupApplied? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<BindingResult> get results => $_getList(0);

  @$pb.TagNumber(2)
  FxSongResult get fxSongResult => $_getN(1);
  @$pb.TagNumber(2)
  set fxSongResult(FxSongResult value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasFxSongResult() => $_has(1);
  @$pb.TagNumber(2)
  void clearFxSongResult() => $_clearField(2);
  @$pb.TagNumber(2)
  FxSongResult ensureFxSongResult() => $_ensure(1);

  /// Editor channel the Editor sound listens on (spec-v2 §5.2, §10.3): 1..16, or 0 for none (all 16 channels bound).
  @$pb.TagNumber(3)
  $core.int get editorChannel => $_getIZ(2);
  @$pb.TagNumber(3)
  set editorChannel($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasEditorChannel() => $_has(2);
  @$pb.TagNumber(3)
  void clearEditorChannel() => $_clearField(3);

  /// True when Auto has an empty Setup and the host rewrites every external channel to editor_channel (spec-v2 §5.2).
  @$pb.TagNumber(4)
  $core.bool get editorAllChannels => $_getBF(3);
  @$pb.TagNumber(4)
  set editorAllChannels($core.bool value) => $_setBool(3, value);
  @$pb.TagNumber(4)
  $core.bool hasEditorAllChannels() => $_has(3);
  @$pb.TagNumber(4)
  void clearEditorAllChannels() => $_clearField(4);
}

class MidiActivity extends $pb.GeneratedMessage {
  factory MidiActivity({
    $core.int? channel,
  }) {
    final result = MidiActivity._();
    if (channel != null) result.channel = channel;
    return result;
  }

  MidiActivity._();

  factory MidiActivity.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MidiActivity()..mergeFromBuffer(data, registry);
  factory MidiActivity.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MidiActivity()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MidiActivity',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: MidiActivity.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'channel', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MidiActivity clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MidiActivity copyWith(void Function(MidiActivity) updates) =>
      super.copyWith((message) => updates(message as MidiActivity))
          as MidiActivity;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use MidiActivity() / MidiActivity.new instead')
  static MidiActivity create() => MidiActivity._();
  static $pb.GeneratedMessage $_createMessage() => MidiActivity._();
  @$core.override
  MidiActivity createEmptyInstance() => MidiActivity._();
  @$core.pragma('dart2js:noInline')
  static MidiActivity getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<MidiActivity>(
          MidiActivity.$_createMessage);
  static MidiActivity? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get channel => $_getIZ(0);
  @$pb.TagNumber(1)
  set channel($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannel() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannel() => $_clearField(1);
}

class Devices extends $pb.GeneratedMessage {
  factory Devices({
    $core.Iterable<$core.String>? audioOutputs,
    $core.Iterable<$core.String>? midiInputs,
    $core.Iterable<$core.String>? delugePorts,
  }) {
    final result = Devices._();
    if (audioOutputs != null) result.audioOutputs.addAll(audioOutputs);
    if (midiInputs != null) result.midiInputs.addAll(midiInputs);
    if (delugePorts != null) result.delugePorts.addAll(delugePorts);
    return result;
  }

  Devices._();

  factory Devices.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Devices()..mergeFromBuffer(data, registry);
  factory Devices.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Devices()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Devices',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Devices.$_createMessage)
    ..pPS(1, _omitFieldNames ? '' : 'audioOutputs')
    ..pPS(2, _omitFieldNames ? '' : 'midiInputs')
    ..pPS(3, _omitFieldNames ? '' : 'delugePorts')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Devices clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Devices copyWith(void Function(Devices) updates) =>
      super.copyWith((message) => updates(message as Devices)) as Devices;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Devices() / Devices.new instead')
  static Devices create() => Devices._();
  static $pb.GeneratedMessage $_createMessage() => Devices._();
  @$core.override
  Devices createEmptyInstance() => Devices._();
  @$core.pragma('dart2js:noInline')
  static Devices getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Devices>(Devices.$_createMessage);
  static Devices? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<$core.String> get audioOutputs => $_getList(0);

  @$pb.TagNumber(2)
  $pb.PbList<$core.String> get midiInputs => $_getList(1);

  @$pb.TagNumber(3)
  $pb.PbList<$core.String> get delugePorts => $_getList(2);
}

class Freeze extends $pb.GeneratedMessage {
  factory Freeze({
    $core.String? code,
    $core.String? message,
    $core.String? loaded,
  }) {
    final result = Freeze._();
    if (code != null) result.code = code;
    if (message != null) result.message = message;
    if (loaded != null) result.loaded = loaded;
    return result;
  }

  Freeze._();

  factory Freeze.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Freeze()..mergeFromBuffer(data, registry);
  factory Freeze.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Freeze()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Freeze',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Freeze.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'code')
    ..aOS(2, _omitFieldNames ? '' : 'message')
    ..aOS(3, _omitFieldNames ? '' : 'loaded')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Freeze clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Freeze copyWith(void Function(Freeze) updates) =>
      super.copyWith((message) => updates(message as Freeze)) as Freeze;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Freeze() / Freeze.new instead')
  static Freeze create() => Freeze._();
  static $pb.GeneratedMessage $_createMessage() => Freeze._();
  @$core.override
  Freeze createEmptyInstance() => Freeze._();
  @$core.pragma('dart2js:noInline')
  static Freeze getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Freeze>(Freeze.$_createMessage);
  static Freeze? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get code => $_getSZ(0);
  @$pb.TagNumber(1)
  set code($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCode() => $_has(0);
  @$pb.TagNumber(1)
  void clearCode() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get message => $_getSZ(1);
  @$pb.TagNumber(2)
  set message($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessage() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessage() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get loaded => $_getSZ(2);
  @$pb.TagNumber(3)
  set loaded($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasLoaded() => $_has(2);
  @$pb.TagNumber(3)
  void clearLoaded() => $_clearField(3);
}

class ErrorReply extends $pb.GeneratedMessage {
  factory ErrorReply({
    $core.String? command,
    $core.String? message,
    ErrorReply_Reason? reason,
  }) {
    final result = ErrorReply._();
    if (command != null) result.command = command;
    if (message != null) result.message = message;
    if (reason != null) result.reason = reason;
    return result;
  }

  ErrorReply._();

  factory ErrorReply.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ErrorReply()..mergeFromBuffer(data, registry);
  factory ErrorReply.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ErrorReply()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ErrorReply',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: ErrorReply.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'command')
    ..aOS(2, _omitFieldNames ? '' : 'message')
    ..aE<ErrorReply_Reason>(3, _omitFieldNames ? '' : 'reason',
        enumValues: ErrorReply_Reason.values)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ErrorReply clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ErrorReply copyWith(void Function(ErrorReply) updates) =>
      super.copyWith((message) => updates(message as ErrorReply)) as ErrorReply;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ErrorReply() / ErrorReply.new instead')
  static ErrorReply create() => ErrorReply._();
  static $pb.GeneratedMessage $_createMessage() => ErrorReply._();
  @$core.override
  ErrorReply createEmptyInstance() => ErrorReply._();
  @$core.pragma('dart2js:noInline')
  static ErrorReply getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ErrorReply>(ErrorReply.$_createMessage);
  static ErrorReply? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get command => $_getSZ(0);
  @$pb.TagNumber(1)
  set command($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCommand() => $_has(0);
  @$pb.TagNumber(1)
  void clearCommand() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get message => $_getSZ(1);
  @$pb.TagNumber(2)
  set message($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessage() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessage() => $_clearField(2);

  @$pb.TagNumber(3)
  ErrorReply_Reason get reason => $_getN(2);
  @$pb.TagNumber(3)
  set reason(ErrorReply_Reason value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasReason() => $_has(2);
  @$pb.TagNumber(3)
  void clearReason() => $_clearField(3);
}

class RenderProgress extends $pb.GeneratedMessage {
  factory RenderProgress({
    $core.String? id,
    $core.double? doneS,
    $core.double? totalS,
  }) {
    final result = RenderProgress._();
    if (id != null) result.id = id;
    if (doneS != null) result.doneS = doneS;
    if (totalS != null) result.totalS = totalS;
    return result;
  }

  RenderProgress._();

  factory RenderProgress.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenderProgress()..mergeFromBuffer(data, registry);
  factory RenderProgress.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenderProgress()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RenderProgress',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: RenderProgress.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aD(2, _omitFieldNames ? '' : 'doneS')
    ..aD(3, _omitFieldNames ? '' : 'totalS')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenderProgress clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenderProgress copyWith(void Function(RenderProgress) updates) =>
      super.copyWith((message) => updates(message as RenderProgress))
          as RenderProgress;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RenderProgress() / RenderProgress.new instead')
  static RenderProgress create() => RenderProgress._();
  static $pb.GeneratedMessage $_createMessage() => RenderProgress._();
  @$core.override
  RenderProgress createEmptyInstance() => RenderProgress._();
  @$core.pragma('dart2js:noInline')
  static RenderProgress getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<RenderProgress>(
          RenderProgress.$_createMessage);
  static RenderProgress? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.double get doneS => $_getN(1);
  @$pb.TagNumber(2)
  set doneS($core.double value) => $_setDouble(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDoneS() => $_has(1);
  @$pb.TagNumber(2)
  void clearDoneS() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.double get totalS => $_getN(2);
  @$pb.TagNumber(3)
  set totalS($core.double value) => $_setDouble(2, value);
  @$pb.TagNumber(3)
  $core.bool hasTotalS() => $_has(2);
  @$pb.TagNumber(3)
  void clearTotalS() => $_clearField(3);
}

class SectionMarker extends $pb.GeneratedMessage {
  factory SectionMarker({
    $core.String? name,
    $core.double? timeS,
  }) {
    final result = SectionMarker._();
    if (name != null) result.name = name;
    if (timeS != null) result.timeS = timeS;
    return result;
  }

  SectionMarker._();

  factory SectionMarker.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SectionMarker()..mergeFromBuffer(data, registry);
  factory SectionMarker.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SectionMarker()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SectionMarker',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SectionMarker.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..aD(2, _omitFieldNames ? '' : 'timeS')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SectionMarker clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SectionMarker copyWith(void Function(SectionMarker) updates) =>
      super.copyWith((message) => updates(message as SectionMarker))
          as SectionMarker;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SectionMarker() / SectionMarker.new instead')
  static SectionMarker create() => SectionMarker._();
  static $pb.GeneratedMessage $_createMessage() => SectionMarker._();
  @$core.override
  SectionMarker createEmptyInstance() => SectionMarker._();
  @$core.pragma('dart2js:noInline')
  static SectionMarker getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SectionMarker>(
          SectionMarker.$_createMessage);
  static SectionMarker? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.double get timeS => $_getN(1);
  @$pb.TagNumber(2)
  set timeS($core.double value) => $_setDouble(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTimeS() => $_has(1);
  @$pb.TagNumber(2)
  void clearTimeS() => $_clearField(2);
}

class PeakPair extends $pb.GeneratedMessage {
  factory PeakPair({
    $core.double? min,
    $core.double? max,
  }) {
    final result = PeakPair._();
    if (min != null) result.min = min;
    if (max != null) result.max = max;
    return result;
  }

  PeakPair._();

  factory PeakPair.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PeakPair()..mergeFromBuffer(data, registry);
  factory PeakPair.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PeakPair()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PeakPair',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: PeakPair.$_createMessage)
    ..aD(1, _omitFieldNames ? '' : 'min', fieldType: $pb.PbFieldType.OF)
    ..aD(2, _omitFieldNames ? '' : 'max', fieldType: $pb.PbFieldType.OF)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PeakPair clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PeakPair copyWith(void Function(PeakPair) updates) =>
      super.copyWith((message) => updates(message as PeakPair)) as PeakPair;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PeakPair() / PeakPair.new instead')
  static PeakPair create() => PeakPair._();
  static $pb.GeneratedMessage $_createMessage() => PeakPair._();
  @$core.override
  PeakPair createEmptyInstance() => PeakPair._();
  @$core.pragma('dart2js:noInline')
  static PeakPair getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PeakPair>(PeakPair.$_createMessage);
  static PeakPair? _defaultInstance;

  @$pb.TagNumber(1)
  $core.double get min => $_getN(0);
  @$pb.TagNumber(1)
  set min($core.double value) => $_setFloat(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMin() => $_has(0);
  @$pb.TagNumber(1)
  void clearMin() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.double get max => $_getN(1);
  @$pb.TagNumber(2)
  set max($core.double value) => $_setFloat(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMax() => $_has(1);
  @$pb.TagNumber(2)
  void clearMax() => $_clearField(2);
}

enum TimelineNote_Target { part, lane, notSet }

class TimelineNote extends $pb.GeneratedMessage {
  factory TimelineNote({
    $core.int? part,
    $core.int? lane,
    $core.double? startS,
    $core.double? lengthS,
    $core.int? pitch,
    $core.int? velocity,
  }) {
    final result = TimelineNote._();
    if (part != null) result.part = part;
    if (lane != null) result.lane = lane;
    if (startS != null) result.startS = startS;
    if (lengthS != null) result.lengthS = lengthS;
    if (pitch != null) result.pitch = pitch;
    if (velocity != null) result.velocity = velocity;
    return result;
  }

  TimelineNote._();

  factory TimelineNote.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TimelineNote()..mergeFromBuffer(data, registry);
  factory TimelineNote.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TimelineNote()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, TimelineNote_Target>
      _TimelineNote_TargetByTag = {
    1: TimelineNote_Target.part,
    2: TimelineNote_Target.lane,
    0: TimelineNote_Target.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'TimelineNote',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: TimelineNote.$_createMessage)
    ..oo(0, [1, 2])
    ..aI(1, _omitFieldNames ? '' : 'part', fieldType: $pb.PbFieldType.OU3)
    ..aI(2, _omitFieldNames ? '' : 'lane', fieldType: $pb.PbFieldType.OU3)
    ..aD(3, _omitFieldNames ? '' : 'startS')
    ..aD(4, _omitFieldNames ? '' : 'lengthS')
    ..aI(5, _omitFieldNames ? '' : 'pitch', fieldType: $pb.PbFieldType.OU3)
    ..aI(6, _omitFieldNames ? '' : 'velocity', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TimelineNote clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TimelineNote copyWith(void Function(TimelineNote) updates) =>
      super.copyWith((message) => updates(message as TimelineNote))
          as TimelineNote;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use TimelineNote() / TimelineNote.new instead')
  static TimelineNote create() => TimelineNote._();
  static $pb.GeneratedMessage $_createMessage() => TimelineNote._();
  @$core.override
  TimelineNote createEmptyInstance() => TimelineNote._();
  @$core.pragma('dart2js:noInline')
  static TimelineNote getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<TimelineNote>(
          TimelineNote.$_createMessage);
  static TimelineNote? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  TimelineNote_Target whichTarget() =>
      _TimelineNote_TargetByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  void clearTarget() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  $core.int get part => $_getIZ(0);
  @$pb.TagNumber(1)
  set part($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPart() => $_has(0);
  @$pb.TagNumber(1)
  void clearPart() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get lane => $_getIZ(1);
  @$pb.TagNumber(2)
  set lane($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasLane() => $_has(1);
  @$pb.TagNumber(2)
  void clearLane() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.double get startS => $_getN(2);
  @$pb.TagNumber(3)
  set startS($core.double value) => $_setDouble(2, value);
  @$pb.TagNumber(3)
  $core.bool hasStartS() => $_has(2);
  @$pb.TagNumber(3)
  void clearStartS() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.double get lengthS => $_getN(3);
  @$pb.TagNumber(4)
  set lengthS($core.double value) => $_setDouble(3, value);
  @$pb.TagNumber(4)
  $core.bool hasLengthS() => $_has(3);
  @$pb.TagNumber(4)
  void clearLengthS() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.int get pitch => $_getIZ(4);
  @$pb.TagNumber(5)
  set pitch($core.int value) => $_setUnsignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasPitch() => $_has(4);
  @$pb.TagNumber(5)
  void clearPitch() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.int get velocity => $_getIZ(5);
  @$pb.TagNumber(6)
  set velocity($core.int value) => $_setUnsignedInt32(5, value);
  @$pb.TagNumber(6)
  $core.bool hasVelocity() => $_has(5);
  @$pb.TagNumber(6)
  void clearVelocity() => $_clearField(6);
}

class RenderDone extends $pb.GeneratedMessage {
  factory RenderDone({
    $core.String? id,
    $core.String? wavPath,
    $core.double? durationS,
    Recipe? recipe,
    $core.Iterable<SectionMarker>? sections,
    $core.Iterable<PeakPair>? peaks,
    $core.Iterable<TimelineNote>? notes,
    $core.Iterable<$core.String>? warnings,
    $core.int? peakVoices,
  }) {
    final result = RenderDone._();
    if (id != null) result.id = id;
    if (wavPath != null) result.wavPath = wavPath;
    if (durationS != null) result.durationS = durationS;
    if (recipe != null) result.recipe = recipe;
    if (sections != null) result.sections.addAll(sections);
    if (peaks != null) result.peaks.addAll(peaks);
    if (notes != null) result.notes.addAll(notes);
    if (warnings != null) result.warnings.addAll(warnings);
    if (peakVoices != null) result.peakVoices = peakVoices;
    return result;
  }

  RenderDone._();

  factory RenderDone.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenderDone()..mergeFromBuffer(data, registry);
  factory RenderDone.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenderDone()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RenderDone',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: RenderDone.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOS(2, _omitFieldNames ? '' : 'wavPath')
    ..aD(3, _omitFieldNames ? '' : 'durationS')
    ..aOM<Recipe>(4, _omitFieldNames ? '' : 'recipe',
        subBuilder: Recipe.$_createMessage)
    ..pPM<SectionMarker>(5, _omitFieldNames ? '' : 'sections',
        subBuilder: SectionMarker.$_createMessage)
    ..pPM<PeakPair>(6, _omitFieldNames ? '' : 'peaks',
        subBuilder: PeakPair.$_createMessage)
    ..pPM<TimelineNote>(7, _omitFieldNames ? '' : 'notes',
        subBuilder: TimelineNote.$_createMessage)
    ..pPS(8, _omitFieldNames ? '' : 'warnings')
    ..aI(9, _omitFieldNames ? '' : 'peakVoices', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenderDone clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenderDone copyWith(void Function(RenderDone) updates) =>
      super.copyWith((message) => updates(message as RenderDone)) as RenderDone;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RenderDone() / RenderDone.new instead')
  static RenderDone create() => RenderDone._();
  static $pb.GeneratedMessage $_createMessage() => RenderDone._();
  @$core.override
  RenderDone createEmptyInstance() => RenderDone._();
  @$core.pragma('dart2js:noInline')
  static RenderDone getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RenderDone>(RenderDone.$_createMessage);
  static RenderDone? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get wavPath => $_getSZ(1);
  @$pb.TagNumber(2)
  set wavPath($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasWavPath() => $_has(1);
  @$pb.TagNumber(2)
  void clearWavPath() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.double get durationS => $_getN(2);
  @$pb.TagNumber(3)
  set durationS($core.double value) => $_setDouble(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDurationS() => $_has(2);
  @$pb.TagNumber(3)
  void clearDurationS() => $_clearField(3);

  @$pb.TagNumber(4)
  Recipe get recipe => $_getN(3);
  @$pb.TagNumber(4)
  set recipe(Recipe value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasRecipe() => $_has(3);
  @$pb.TagNumber(4)
  void clearRecipe() => $_clearField(4);
  @$pb.TagNumber(4)
  Recipe ensureRecipe() => $_ensure(3);

  @$pb.TagNumber(5)
  $pb.PbList<SectionMarker> get sections => $_getList(4);

  @$pb.TagNumber(6)
  $pb.PbList<PeakPair> get peaks => $_getList(5);

  @$pb.TagNumber(7)
  $pb.PbList<TimelineNote> get notes => $_getList(6);

  @$pb.TagNumber(8)
  $pb.PbList<$core.String> get warnings => $_getList(7);

  @$pb.TagNumber(9)
  $core.int get peakVoices => $_getIZ(8);
  @$pb.TagNumber(9)
  set peakVoices($core.int value) => $_setUnsignedInt32(8, value);
  @$pb.TagNumber(9)
  $core.bool hasPeakVoices() => $_has(8);
  @$pb.TagNumber(9)
  void clearPeakVoices() => $_clearField(9);
}

class RenderFailed extends $pb.GeneratedMessage {
  factory RenderFailed({
    $core.String? id,
    $core.String? error,
    $core.String? freezeCode,
  }) {
    final result = RenderFailed._();
    if (id != null) result.id = id;
    if (error != null) result.error = error;
    if (freezeCode != null) result.freezeCode = freezeCode;
    return result;
  }

  RenderFailed._();

  factory RenderFailed.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenderFailed()..mergeFromBuffer(data, registry);
  factory RenderFailed.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenderFailed()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RenderFailed',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: RenderFailed.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOS(2, _omitFieldNames ? '' : 'error')
    ..aOS(3, _omitFieldNames ? '' : 'freezeCode')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenderFailed clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenderFailed copyWith(void Function(RenderFailed) updates) =>
      super.copyWith((message) => updates(message as RenderFailed))
          as RenderFailed;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RenderFailed() / RenderFailed.new instead')
  static RenderFailed create() => RenderFailed._();
  static $pb.GeneratedMessage $_createMessage() => RenderFailed._();
  @$core.override
  RenderFailed createEmptyInstance() => RenderFailed._();
  @$core.pragma('dart2js:noInline')
  static RenderFailed getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<RenderFailed>(
          RenderFailed.$_createMessage);
  static RenderFailed? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get error => $_getSZ(1);
  @$pb.TagNumber(2)
  set error($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasError() => $_has(1);
  @$pb.TagNumber(2)
  void clearError() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get freezeCode => $_getSZ(2);
  @$pb.TagNumber(3)
  set freezeCode($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasFreezeCode() => $_has(2);
  @$pb.TagNumber(3)
  void clearFreezeCode() => $_clearField(3);
}

class Position extends $pb.GeneratedMessage {
  factory Position({
    $core.String? wavPath,
    $core.double? timeS,
  }) {
    final result = Position._();
    if (wavPath != null) result.wavPath = wavPath;
    if (timeS != null) result.timeS = timeS;
    return result;
  }

  Position._();

  factory Position.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Position()..mergeFromBuffer(data, registry);
  factory Position.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Position()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Position',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Position.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'wavPath')
    ..aD(2, _omitFieldNames ? '' : 'timeS')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Position clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Position copyWith(void Function(Position) updates) =>
      super.copyWith((message) => updates(message as Position)) as Position;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Position() / Position.new instead')
  static Position create() => Position._();
  static $pb.GeneratedMessage $_createMessage() => Position._();
  @$core.override
  Position createEmptyInstance() => Position._();
  @$core.pragma('dart2js:noInline')
  static Position getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Position>(Position.$_createMessage);
  static Position? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get wavPath => $_getSZ(0);
  @$pb.TagNumber(1)
  set wavPath($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasWavPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearWavPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.double get timeS => $_getN(1);
  @$pb.TagNumber(2)
  set timeS($core.double value) => $_setDouble(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTimeS() => $_has(1);
  @$pb.TagNumber(2)
  void clearTimeS() => $_clearField(2);
}

enum Value_Kind { number, text, notSet }

/// Stored Setting value (spec-v2 §5.3, §10.3): raw integer for params/numeric fields, or the file's string for
/// enums/text.
class Value extends $pb.GeneratedMessage {
  factory Value({
    $fixnum.Int64? number,
    $core.String? text,
  }) {
    final result = Value._();
    if (number != null) result.number = number;
    if (text != null) result.text = text;
    return result;
  }

  Value._();

  factory Value.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Value()..mergeFromBuffer(data, registry);
  factory Value.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Value()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, Value_Kind> _Value_KindByTag = {
    1: Value_Kind.number,
    2: Value_Kind.text,
    0: Value_Kind.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Value',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Value.$_createMessage)
    ..oo(0, [1, 2])
    ..aInt64(1, _omitFieldNames ? '' : 'number')
    ..aOS(2, _omitFieldNames ? '' : 'text')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Value clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Value copyWith(void Function(Value) updates) =>
      super.copyWith((message) => updates(message as Value)) as Value;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Value() / Value.new instead')
  static Value create() => Value._();
  static $pb.GeneratedMessage $_createMessage() => Value._();
  @$core.override
  Value createEmptyInstance() => Value._();
  @$core.pragma('dart2js:noInline')
  static Value getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Value>(Value.$_createMessage);
  static Value? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  Value_Kind whichKind() => _Value_KindByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  void clearKind() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  $fixnum.Int64 get number => $_getI64(0);
  @$pb.TagNumber(1)
  set number($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasNumber() => $_has(0);
  @$pb.TagNumber(1)
  void clearNumber() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get text => $_getSZ(1);
  @$pb.TagNumber(2)
  set text($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasText() => $_has(1);
  @$pb.TagNumber(2)
  void clearText() => $_clearField(2);
}

class SettingValue extends $pb.GeneratedMessage {
  factory SettingValue({
    $core.String? name,
    Value? value,
  }) {
    final result = SettingValue._();
    if (name != null) result.name = name;
    if (value != null) result.value = value;
    return result;
  }

  SettingValue._();

  factory SettingValue.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SettingValue()..mergeFromBuffer(data, registry);
  factory SettingValue.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SettingValue()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SettingValue',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SettingValue.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..aOM<Value>(2, _omitFieldNames ? '' : 'value',
        subBuilder: Value.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SettingValue clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SettingValue copyWith(void Function(SettingValue) updates) =>
      super.copyWith((message) => updates(message as SettingValue))
          as SettingValue;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SettingValue() / SettingValue.new instead')
  static SettingValue create() => SettingValue._();
  static $pb.GeneratedMessage $_createMessage() => SettingValue._();
  @$core.override
  SettingValue createEmptyInstance() => SettingValue._();
  @$core.pragma('dart2js:noInline')
  static SettingValue getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SettingValue>(
          SettingValue.$_createMessage);
  static SettingValue? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  @$pb.TagNumber(2)
  Value get value => $_getN(1);
  @$pb.TagNumber(2)
  set value(Value value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasValue() => $_has(1);
  @$pb.TagNumber(2)
  void clearValue() => $_clearField(2);
  @$pb.TagNumber(2)
  Value ensureValue() => $_ensure(1);
}

/// Patch cable identifier (spec-v2 §5.3, §10.3): source as written in the preset file, destination by its catalogue
/// protocol name.
class Cable extends $pb.GeneratedMessage {
  factory Cable({
    $core.String? source,
    $core.String? destination,
  }) {
    final result = Cable._();
    if (source != null) result.source = source;
    if (destination != null) result.destination = destination;
    return result;
  }

  Cable._();

  factory Cable.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Cable()..mergeFromBuffer(data, registry);
  factory Cable.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Cable()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Cable',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Cable.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'source')
    ..aOS(2, _omitFieldNames ? '' : 'destination')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Cable clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Cable copyWith(void Function(Cable) updates) =>
      super.copyWith((message) => updates(message as Cable)) as Cable;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Cable() / Cable.new instead')
  static Cable create() => Cable._();
  static $pb.GeneratedMessage $_createMessage() => Cable._();
  @$core.override
  Cable createEmptyInstance() => Cable._();
  @$core.pragma('dart2js:noInline')
  static Cable getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Cable>(Cable.$_createMessage);
  static Cable? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get source => $_getSZ(0);
  @$pb.TagNumber(1)
  set source($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSource() => $_has(0);
  @$pb.TagNumber(1)
  void clearSource() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get destination => $_getSZ(1);
  @$pb.TagNumber(2)
  set destination($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDestination() => $_has(1);
  @$pb.TagNumber(2)
  void clearDestination() => $_clearField(2);
}

class PatchCable extends $pb.GeneratedMessage {
  factory PatchCable({
    Cable? cable,
    $core.String? depthOf,
    $fixnum.Int64? amount,
    $core.String? polarity,
  }) {
    final result = PatchCable._();
    if (cable != null) result.cable = cable;
    if (depthOf != null) result.depthOf = depthOf;
    if (amount != null) result.amount = amount;
    if (polarity != null) result.polarity = polarity;
    return result;
  }

  PatchCable._();

  factory PatchCable.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PatchCable()..mergeFromBuffer(data, registry);
  factory PatchCable.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PatchCable()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PatchCable',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: PatchCable.$_createMessage)
    ..aOM<Cable>(1, _omitFieldNames ? '' : 'cable',
        subBuilder: Cable.$_createMessage)
    ..aOS(2, _omitFieldNames ? '' : 'depthOf')
    ..aInt64(3, _omitFieldNames ? '' : 'amount')
    ..aOS(4, _omitFieldNames ? '' : 'polarity')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PatchCable clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PatchCable copyWith(void Function(PatchCable) updates) =>
      super.copyWith((message) => updates(message as PatchCable)) as PatchCable;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PatchCable() / PatchCable.new instead')
  static PatchCable create() => PatchCable._();
  static $pb.GeneratedMessage $_createMessage() => PatchCable._();
  @$core.override
  PatchCable createEmptyInstance() => PatchCable._();
  @$core.pragma('dart2js:noInline')
  static PatchCable getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PatchCable>(PatchCable.$_createMessage);
  static PatchCable? _defaultInstance;

  @$pb.TagNumber(1)
  Cable get cable => $_getN(0);
  @$pb.TagNumber(1)
  set cable(Cable value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasCable() => $_has(0);
  @$pb.TagNumber(1)
  void clearCable() => $_clearField(1);
  @$pb.TagNumber(1)
  Cable ensureCable() => $_ensure(0);

  /// When set, this cable controls the depth of the cable (depth_of -> cable.destination) (spec-v2 §5.3).
  @$pb.TagNumber(2)
  $core.String get depthOf => $_getSZ(1);
  @$pb.TagNumber(2)
  set depthOf($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDepthOf() => $_has(1);
  @$pb.TagNumber(2)
  void clearDepthOf() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get amount => $_getI64(2);
  @$pb.TagNumber(3)
  set amount($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasAmount() => $_has(2);
  @$pb.TagNumber(3)
  void clearAmount() => $_clearField(3);

  /// "bipolar" or "unipolar". In an Edit, empty keeps the cable's own polarity, or for a cable the edit makes the
  /// firmware's default for its source (spec-v2 §10.3).
  @$pb.TagNumber(4)
  $core.String get polarity => $_getSZ(3);
  @$pb.TagNumber(4)
  set polarity($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasPolarity() => $_has(3);
  @$pb.TagNumber(4)
  void clearPolarity() => $_clearField(4);
}

enum OpenSound_Source { path, xml, kitFromSample, notSet }

class OpenSound extends $pb.GeneratedMessage {
  factory OpenSound({
    $core.String? path,
    $core.String? xml,
    $core.String? name,
    $core.String? sourcePath,
    $core.String? kitFromSample,
  }) {
    final result = OpenSound._();
    if (path != null) result.path = path;
    if (xml != null) result.xml = xml;
    if (name != null) result.name = name;
    if (sourcePath != null) result.sourcePath = sourcePath;
    if (kitFromSample != null) result.kitFromSample = kitFromSample;
    return result;
  }

  OpenSound._();

  factory OpenSound.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      OpenSound()..mergeFromBuffer(data, registry);
  factory OpenSound.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      OpenSound()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, OpenSound_Source> _OpenSound_SourceByTag = {
    1: OpenSound_Source.path,
    2: OpenSound_Source.xml,
    5: OpenSound_Source.kitFromSample,
    0: OpenSound_Source.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'OpenSound',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: OpenSound.$_createMessage)
    ..oo(0, [1, 2, 5])
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..aOS(2, _omitFieldNames ? '' : 'xml')
    ..aOS(3, _omitFieldNames ? '' : 'name')
    ..aOS(4, _omitFieldNames ? '' : 'sourcePath')
    ..aOS(5, _omitFieldNames ? '' : 'kitFromSample')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  OpenSound clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  OpenSound copyWith(void Function(OpenSound) updates) =>
      super.copyWith((message) => updates(message as OpenSound)) as OpenSound;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use OpenSound() / OpenSound.new instead')
  static OpenSound create() => OpenSound._();
  static $pb.GeneratedMessage $_createMessage() => OpenSound._();
  @$core.override
  OpenSound createEmptyInstance() => OpenSound._();
  @$core.pragma('dart2js:noInline')
  static OpenSound getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<OpenSound>(OpenSound.$_createMessage);
  static OpenSound? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(5)
  OpenSound_Source whichSource() => _OpenSound_SourceByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(5)
  void clearSource() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get xml => $_getSZ(1);
  @$pb.TagNumber(2)
  set xml($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasXml() => $_has(1);
  @$pb.TagNumber(2)
  void clearXml() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get name => $_getSZ(2);
  @$pb.TagNumber(3)
  set name($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasName() => $_has(2);
  @$pb.TagNumber(3)
  void clearName() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get sourcePath => $_getSZ(3);
  @$pb.TagNumber(4)
  set sourcePath($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasSourcePath() => $_has(3);
  @$pb.TagNumber(4)
  void clearSourcePath() => $_clearField(4);

  /// A new unsaved Kit with one drum playing this card sample (spec-v2 §13.3), named after it ("GEN Clap 1 Kit"):
  /// `name` and `source_path` are ignored.
  @$pb.TagNumber(5)
  $core.String get kitFromSample => $_getSZ(4);
  @$pb.TagNumber(5)
  set kitFromSample($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasKitFromSample() => $_has(4);
  @$pb.TagNumber(5)
  void clearKitFromSample() => $_clearField(5);
}

class CloseSound extends $pb.GeneratedMessage {
  factory CloseSound() => CloseSound._();

  CloseSound._();

  factory CloseSound.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CloseSound()..mergeFromBuffer(data, registry);
  factory CloseSound.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CloseSound()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CloseSound',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: CloseSound.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CloseSound clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CloseSound copyWith(void Function(CloseSound) updates) =>
      super.copyWith((message) => updates(message as CloseSound)) as CloseSound;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CloseSound() / CloseSound.new instead')
  static CloseSound create() => CloseSound._();
  static $pb.GeneratedMessage $_createMessage() => CloseSound._();
  @$core.override
  CloseSound createEmptyInstance() => CloseSound._();
  @$core.pragma('dart2js:noInline')
  static CloseSound getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CloseSound>(CloseSound.$_createMessage);
  static CloseSound? _defaultInstance;
}

class Edit extends $pb.GeneratedMessage {
  factory Edit({
    $fixnum.Int64? seq,
    $core.Iterable<SettingValue>? settings,
    $core.Iterable<PatchCable>? cables,
    $core.bool? drag,
  }) {
    final result = Edit._();
    if (seq != null) result.seq = seq;
    if (settings != null) result.settings.addAll(settings);
    if (cables != null) result.cables.addAll(cables);
    if (drag != null) result.drag = drag;
    return result;
  }

  Edit._();

  factory Edit.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Edit()..mergeFromBuffer(data, registry);
  factory Edit.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Edit()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Edit',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Edit.$_createMessage)
    ..a<$fixnum.Int64>(1, _omitFieldNames ? '' : 'seq', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..pPM<SettingValue>(2, _omitFieldNames ? '' : 'settings',
        subBuilder: SettingValue.$_createMessage)
    ..pPM<PatchCable>(3, _omitFieldNames ? '' : 'cables',
        subBuilder: PatchCable.$_createMessage)
    ..aOB(4, _omitFieldNames ? '' : 'drag')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Edit clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Edit copyWith(void Function(Edit) updates) =>
      super.copyWith((message) => updates(message as Edit)) as Edit;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Edit() / Edit.new instead')
  static Edit create() => Edit._();
  static $pb.GeneratedMessage $_createMessage() => Edit._();
  @$core.override
  Edit createEmptyInstance() => Edit._();
  @$core.pragma('dart2js:noInline')
  static Edit getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Edit>(Edit.$_createMessage);
  static Edit? _defaultInstance;

  @$pb.TagNumber(1)
  $fixnum.Int64 get seq => $_getI64(0);
  @$pb.TagNumber(1)
  set seq($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSeq() => $_has(0);
  @$pb.TagNumber(1)
  void clearSeq() => $_clearField(1);

  @$pb.TagNumber(2)
  $pb.PbList<SettingValue> get settings => $_getList(1);

  @$pb.TagNumber(3)
  $pb.PbList<PatchCable> get cables => $_getList(2);

  @$pb.TagNumber(4)
  $core.bool get drag => $_getBF(3);
  @$pb.TagNumber(4)
  set drag($core.bool value) => $_setBool(3, value);
  @$pb.TagNumber(4)
  $core.bool hasDrag() => $_has(3);
  @$pb.TagNumber(4)
  void clearDrag() => $_clearField(4);
}

class GetSoundXml extends $pb.GeneratedMessage {
  factory GetSoundXml() => GetSoundXml._();

  GetSoundXml._();

  factory GetSoundXml.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetSoundXml()..mergeFromBuffer(data, registry);
  factory GetSoundXml.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetSoundXml()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetSoundXml',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: GetSoundXml.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetSoundXml clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetSoundXml copyWith(void Function(GetSoundXml) updates) =>
      super.copyWith((message) => updates(message as GetSoundXml))
          as GetSoundXml;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use GetSoundXml() / GetSoundXml.new instead')
  static GetSoundXml create() => GetSoundXml._();
  static $pb.GeneratedMessage $_createMessage() => GetSoundXml._();
  @$core.override
  GetSoundXml createEmptyInstance() => GetSoundXml._();
  @$core.pragma('dart2js:noInline')
  static GetSoundXml getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GetSoundXml>(
          GetSoundXml.$_createMessage);
  static GetSoundXml? _defaultInstance;
}

class HiddenSetting extends $pb.GeneratedMessage {
  factory HiddenSetting({
    $core.String? name,
    $core.String? reason,
  }) {
    final result = HiddenSetting._();
    if (name != null) result.name = name;
    if (reason != null) result.reason = reason;
    return result;
  }

  HiddenSetting._();

  factory HiddenSetting.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      HiddenSetting()..mergeFromBuffer(data, registry);
  factory HiddenSetting.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      HiddenSetting()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'HiddenSetting',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: HiddenSetting.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..aOS(2, _omitFieldNames ? '' : 'reason')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  HiddenSetting clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  HiddenSetting copyWith(void Function(HiddenSetting) updates) =>
      super.copyWith((message) => updates(message as HiddenSetting))
          as HiddenSetting;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use HiddenSetting() / HiddenSetting.new instead')
  static HiddenSetting create() => HiddenSetting._();
  static $pb.GeneratedMessage $_createMessage() => HiddenSetting._();
  @$core.override
  HiddenSetting createEmptyInstance() => HiddenSetting._();
  @$core.pragma('dart2js:noInline')
  static HiddenSetting getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<HiddenSetting>(
          HiddenSetting.$_createMessage);
  static HiddenSetting? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get reason => $_getSZ(1);
  @$pb.TagNumber(2)
  set reason($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasReason() => $_has(1);
  @$pb.TagNumber(2)
  void clearReason() => $_clearField(2);
}

class OptionChoice extends $pb.GeneratedMessage {
  factory OptionChoice({
    $core.String? value,
    $core.String? label,
  }) {
    final result = OptionChoice._();
    if (value != null) result.value = value;
    if (label != null) result.label = label;
    return result;
  }

  OptionChoice._();

  factory OptionChoice.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      OptionChoice()..mergeFromBuffer(data, registry);
  factory OptionChoice.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      OptionChoice()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'OptionChoice',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: OptionChoice.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'value')
    ..aOS(2, _omitFieldNames ? '' : 'label')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  OptionChoice clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  OptionChoice copyWith(void Function(OptionChoice) updates) =>
      super.copyWith((message) => updates(message as OptionChoice))
          as OptionChoice;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use OptionChoice() / OptionChoice.new instead')
  static OptionChoice create() => OptionChoice._();
  static $pb.GeneratedMessage $_createMessage() => OptionChoice._();
  @$core.override
  OptionChoice createEmptyInstance() => OptionChoice._();
  @$core.pragma('dart2js:noInline')
  static OptionChoice getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<OptionChoice>(
          OptionChoice.$_createMessage);
  static OptionChoice? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get value => $_getSZ(0);
  @$pb.TagNumber(1)
  set value($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasValue() => $_has(0);
  @$pb.TagNumber(1)
  void clearValue() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get label => $_getSZ(1);
  @$pb.TagNumber(2)
  set label($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasLabel() => $_has(1);
  @$pb.TagNumber(2)
  void clearLabel() => $_clearField(2);
}

class SettingOptions extends $pb.GeneratedMessage {
  factory SettingOptions({
    $core.String? name,
    $core.Iterable<OptionChoice>? choices,
  }) {
    final result = SettingOptions._();
    if (name != null) result.name = name;
    if (choices != null) result.choices.addAll(choices);
    return result;
  }

  SettingOptions._();

  factory SettingOptions.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SettingOptions()..mergeFromBuffer(data, registry);
  factory SettingOptions.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SettingOptions()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SettingOptions',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SettingOptions.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..pPM<OptionChoice>(2, _omitFieldNames ? '' : 'choices',
        subBuilder: OptionChoice.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SettingOptions clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SettingOptions copyWith(void Function(SettingOptions) updates) =>
      super.copyWith((message) => updates(message as SettingOptions))
          as SettingOptions;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SettingOptions() / SettingOptions.new instead')
  static SettingOptions create() => SettingOptions._();
  static $pb.GeneratedMessage $_createMessage() => SettingOptions._();
  @$core.override
  SettingOptions createEmptyInstance() => SettingOptions._();
  @$core.pragma('dart2js:noInline')
  static SettingOptions getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SettingOptions>(
          SettingOptions.$_createMessage);
  static SettingOptions? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  @$pb.TagNumber(2)
  $pb.PbList<OptionChoice> get choices => $_getList(1);
}

class SoundOpened extends $pb.GeneratedMessage {
  factory SoundOpened({
    $core.bool? ok,
    $core.String? error,
    $core.String? name,
    $core.String? sourcePath,
    $core.String? kind,
    $core.Iterable<SettingValue>? values,
    $core.Iterable<PatchCable>? cables,
    $core.Iterable<HiddenSetting>? hidden,
    $core.Iterable<SettingOptions>? options,
    $core.Iterable<$core.String>? warnings,
    $core.bool? engineInitiated,
    $core.Iterable<Drum>? drums,
  }) {
    final result = SoundOpened._();
    if (ok != null) result.ok = ok;
    if (error != null) result.error = error;
    if (name != null) result.name = name;
    if (sourcePath != null) result.sourcePath = sourcePath;
    if (kind != null) result.kind = kind;
    if (values != null) result.values.addAll(values);
    if (cables != null) result.cables.addAll(cables);
    if (hidden != null) result.hidden.addAll(hidden);
    if (options != null) result.options.addAll(options);
    if (warnings != null) result.warnings.addAll(warnings);
    if (engineInitiated != null) result.engineInitiated = engineInitiated;
    if (drums != null) result.drums.addAll(drums);
    return result;
  }

  SoundOpened._();

  factory SoundOpened.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundOpened()..mergeFromBuffer(data, registry);
  factory SoundOpened.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundOpened()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SoundOpened',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SoundOpened.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'ok')
    ..aOS(2, _omitFieldNames ? '' : 'error')
    ..aOS(3, _omitFieldNames ? '' : 'name')
    ..aOS(4, _omitFieldNames ? '' : 'sourcePath')
    ..aOS(5, _omitFieldNames ? '' : 'kind')
    ..pPM<SettingValue>(6, _omitFieldNames ? '' : 'values',
        subBuilder: SettingValue.$_createMessage)
    ..pPM<PatchCable>(7, _omitFieldNames ? '' : 'cables',
        subBuilder: PatchCable.$_createMessage)
    ..pPM<HiddenSetting>(8, _omitFieldNames ? '' : 'hidden',
        subBuilder: HiddenSetting.$_createMessage)
    ..pPM<SettingOptions>(9, _omitFieldNames ? '' : 'options',
        subBuilder: SettingOptions.$_createMessage)
    ..pPS(10, _omitFieldNames ? '' : 'warnings')
    ..aOB(11, _omitFieldNames ? '' : 'engineInitiated')
    ..pPM<Drum>(12, _omitFieldNames ? '' : 'drums',
        subBuilder: Drum.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundOpened clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundOpened copyWith(void Function(SoundOpened) updates) =>
      super.copyWith((message) => updates(message as SoundOpened))
          as SoundOpened;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SoundOpened() / SoundOpened.new instead')
  static SoundOpened create() => SoundOpened._();
  static $pb.GeneratedMessage $_createMessage() => SoundOpened._();
  @$core.override
  SoundOpened createEmptyInstance() => SoundOpened._();
  @$core.pragma('dart2js:noInline')
  static SoundOpened getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SoundOpened>(
          SoundOpened.$_createMessage);
  static SoundOpened? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get ok => $_getBF(0);
  @$pb.TagNumber(1)
  set ok($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOk() => $_has(0);
  @$pb.TagNumber(1)
  void clearOk() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get error => $_getSZ(1);
  @$pb.TagNumber(2)
  set error($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasError() => $_has(1);
  @$pb.TagNumber(2)
  void clearError() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get name => $_getSZ(2);
  @$pb.TagNumber(3)
  set name($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasName() => $_has(2);
  @$pb.TagNumber(3)
  void clearName() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get sourcePath => $_getSZ(3);
  @$pb.TagNumber(4)
  set sourcePath($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasSourcePath() => $_has(3);
  @$pb.TagNumber(4)
  void clearSourcePath() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get kind => $_getSZ(4);
  @$pb.TagNumber(5)
  set kind($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasKind() => $_has(4);
  @$pb.TagNumber(5)
  void clearKind() => $_clearField(5);

  @$pb.TagNumber(6)
  $pb.PbList<SettingValue> get values => $_getList(5);

  @$pb.TagNumber(7)
  $pb.PbList<PatchCable> get cables => $_getList(6);

  @$pb.TagNumber(8)
  $pb.PbList<HiddenSetting> get hidden => $_getList(7);

  @$pb.TagNumber(9)
  $pb.PbList<SettingOptions> get options => $_getList(8);

  @$pb.TagNumber(10)
  $pb.PbList<$core.String> get warnings => $_getList(9);

  /// True when it answers no OpenSound: the Engine dropped the open sound (it didn't load again after a live Piece,
  /// spec-v2 §10.3). Every reply to an OpenSound has it false.
  @$pb.TagNumber(11)
  $core.bool get engineInitiated => $_getBF(10);
  @$pb.TagNumber(11)
  set engineInitiated($core.bool value) => $_setBool(10, value);
  @$pb.TagNumber(11)
  $core.bool hasEngineInitiated() => $_has(10);
  @$pb.TagNumber(11)
  void clearEngineInitiated() => $_clearField(11);

  /// A Kit's drums, in file order (spec-v2 §13.1); empty for a Synth. Drum i plays on MIDI note 36 + i and its
  /// Settings are `soundSources.<i>.<name>`; a drum's cable is named with its destination under the same prefix.
  @$pb.TagNumber(12)
  $pb.PbList<Drum> get drums => $_getList(11);
}

class SettingChange extends $pb.GeneratedMessage {
  factory SettingChange({
    $core.String? name,
    Value? oldValue,
    Value? newValue,
  }) {
    final result = SettingChange._();
    if (name != null) result.name = name;
    if (oldValue != null) result.oldValue = oldValue;
    if (newValue != null) result.newValue = newValue;
    return result;
  }

  SettingChange._();

  factory SettingChange.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SettingChange()..mergeFromBuffer(data, registry);
  factory SettingChange.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SettingChange()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SettingChange',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SettingChange.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..aOM<Value>(2, _omitFieldNames ? '' : 'oldValue',
        subBuilder: Value.$_createMessage)
    ..aOM<Value>(3, _omitFieldNames ? '' : 'newValue',
        subBuilder: Value.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SettingChange clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SettingChange copyWith(void Function(SettingChange) updates) =>
      super.copyWith((message) => updates(message as SettingChange))
          as SettingChange;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SettingChange() / SettingChange.new instead')
  static SettingChange create() => SettingChange._();
  static $pb.GeneratedMessage $_createMessage() => SettingChange._();
  @$core.override
  SettingChange createEmptyInstance() => SettingChange._();
  @$core.pragma('dart2js:noInline')
  static SettingChange getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SettingChange>(
          SettingChange.$_createMessage);
  static SettingChange? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  /// Named old_value / new_value rather than old / new so C++ and Dart do not clash with the `new` keyword.
  @$pb.TagNumber(2)
  Value get oldValue => $_getN(1);
  @$pb.TagNumber(2)
  set oldValue(Value value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasOldValue() => $_has(1);
  @$pb.TagNumber(2)
  void clearOldValue() => $_clearField(2);
  @$pb.TagNumber(2)
  Value ensureOldValue() => $_ensure(1);

  @$pb.TagNumber(3)
  Value get newValue => $_getN(2);
  @$pb.TagNumber(3)
  set newValue(Value value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasNewValue() => $_has(2);
  @$pb.TagNumber(3)
  void clearNewValue() => $_clearField(3);
  @$pb.TagNumber(3)
  Value ensureNewValue() => $_ensure(2);
}

class CableChange extends $pb.GeneratedMessage {
  factory CableChange({
    Cable? cable,
    $core.String? depthOf,
    $fixnum.Int64? oldAmount,
    $fixnum.Int64? newAmount,
    $core.String? oldPolarity,
    $core.String? newPolarity,
  }) {
    final result = CableChange._();
    if (cable != null) result.cable = cable;
    if (depthOf != null) result.depthOf = depthOf;
    if (oldAmount != null) result.oldAmount = oldAmount;
    if (newAmount != null) result.newAmount = newAmount;
    if (oldPolarity != null) result.oldPolarity = oldPolarity;
    if (newPolarity != null) result.newPolarity = newPolarity;
    return result;
  }

  CableChange._();

  factory CableChange.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CableChange()..mergeFromBuffer(data, registry);
  factory CableChange.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CableChange()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CableChange',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: CableChange.$_createMessage)
    ..aOM<Cable>(1, _omitFieldNames ? '' : 'cable',
        subBuilder: Cable.$_createMessage)
    ..aOS(2, _omitFieldNames ? '' : 'depthOf')
    ..aInt64(3, _omitFieldNames ? '' : 'oldAmount')
    ..aInt64(4, _omitFieldNames ? '' : 'newAmount')
    ..aOS(5, _omitFieldNames ? '' : 'oldPolarity')
    ..aOS(6, _omitFieldNames ? '' : 'newPolarity')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CableChange clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CableChange copyWith(void Function(CableChange) updates) =>
      super.copyWith((message) => updates(message as CableChange))
          as CableChange;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CableChange() / CableChange.new instead')
  static CableChange create() => CableChange._();
  static $pb.GeneratedMessage $_createMessage() => CableChange._();
  @$core.override
  CableChange createEmptyInstance() => CableChange._();
  @$core.pragma('dart2js:noInline')
  static CableChange getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<CableChange>(
          CableChange.$_createMessage);
  static CableChange? _defaultInstance;

  @$pb.TagNumber(1)
  Cable get cable => $_getN(0);
  @$pb.TagNumber(1)
  set cable(Cable value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasCable() => $_has(0);
  @$pb.TagNumber(1)
  void clearCable() => $_clearField(1);
  @$pb.TagNumber(1)
  Cable ensureCable() => $_ensure(0);

  @$pb.TagNumber(2)
  $core.String get depthOf => $_getSZ(1);
  @$pb.TagNumber(2)
  set depthOf($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDepthOf() => $_has(1);
  @$pb.TagNumber(2)
  void clearDepthOf() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get oldAmount => $_getI64(2);
  @$pb.TagNumber(3)
  set oldAmount($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasOldAmount() => $_has(2);
  @$pb.TagNumber(3)
  void clearOldAmount() => $_clearField(3);

  @$pb.TagNumber(4)
  $fixnum.Int64 get newAmount => $_getI64(3);
  @$pb.TagNumber(4)
  set newAmount($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasNewAmount() => $_has(3);
  @$pb.TagNumber(4)
  void clearNewAmount() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get oldPolarity => $_getSZ(4);
  @$pb.TagNumber(5)
  set oldPolarity($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasOldPolarity() => $_has(4);
  @$pb.TagNumber(5)
  void clearOldPolarity() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.String get newPolarity => $_getSZ(5);
  @$pb.TagNumber(6)
  set newPolarity($core.String value) => $_setString(5, value);
  @$pb.TagNumber(6)
  $core.bool hasNewPolarity() => $_has(5);
  @$pb.TagNumber(6)
  void clearNewPolarity() => $_clearField(6);
}

class EditError extends $pb.GeneratedMessage {
  factory EditError({
    $core.String? name,
    $core.String? message,
  }) {
    final result = EditError._();
    if (name != null) result.name = name;
    if (message != null) result.message = message;
    return result;
  }

  EditError._();

  factory EditError.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EditError()..mergeFromBuffer(data, registry);
  factory EditError.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EditError()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'EditError',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: EditError.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..aOS(2, _omitFieldNames ? '' : 'message')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EditError clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EditError copyWith(void Function(EditError) updates) =>
      super.copyWith((message) => updates(message as EditError)) as EditError;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use EditError() / EditError.new instead')
  static EditError create() => EditError._();
  static $pb.GeneratedMessage $_createMessage() => EditError._();
  @$core.override
  EditError createEmptyInstance() => EditError._();
  @$core.pragma('dart2js:noInline')
  static EditError getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<EditError>(EditError.$_createMessage);
  static EditError? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get message => $_getSZ(1);
  @$pb.TagNumber(2)
  set message($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessage() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessage() => $_clearField(2);
}

class SoundChanged extends $pb.GeneratedMessage {
  factory SoundChanged({
    $fixnum.Int64? seq,
    $core.Iterable<SettingChange>? changes,
    $core.Iterable<CableChange>? cableChanges,
    $core.Iterable<HiddenSetting>? hidden,
    $core.bool? hiddenChanged,
    $core.Iterable<SettingOptions>? options,
    $core.bool? voicesReleased,
    $core.Iterable<EditError>? errors,
  }) {
    final result = SoundChanged._();
    if (seq != null) result.seq = seq;
    if (changes != null) result.changes.addAll(changes);
    if (cableChanges != null) result.cableChanges.addAll(cableChanges);
    if (hidden != null) result.hidden.addAll(hidden);
    if (hiddenChanged != null) result.hiddenChanged = hiddenChanged;
    if (options != null) result.options.addAll(options);
    if (voicesReleased != null) result.voicesReleased = voicesReleased;
    if (errors != null) result.errors.addAll(errors);
    return result;
  }

  SoundChanged._();

  factory SoundChanged.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundChanged()..mergeFromBuffer(data, registry);
  factory SoundChanged.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundChanged()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SoundChanged',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SoundChanged.$_createMessage)
    ..a<$fixnum.Int64>(1, _omitFieldNames ? '' : 'seq', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..pPM<SettingChange>(2, _omitFieldNames ? '' : 'changes',
        subBuilder: SettingChange.$_createMessage)
    ..pPM<CableChange>(3, _omitFieldNames ? '' : 'cableChanges',
        subBuilder: CableChange.$_createMessage)
    ..pPM<HiddenSetting>(4, _omitFieldNames ? '' : 'hidden',
        subBuilder: HiddenSetting.$_createMessage)
    ..aOB(5, _omitFieldNames ? '' : 'hiddenChanged')
    ..pPM<SettingOptions>(6, _omitFieldNames ? '' : 'options',
        subBuilder: SettingOptions.$_createMessage)
    ..aOB(7, _omitFieldNames ? '' : 'voicesReleased')
    ..pPM<EditError>(8, _omitFieldNames ? '' : 'errors',
        subBuilder: EditError.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundChanged clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundChanged copyWith(void Function(SoundChanged) updates) =>
      super.copyWith((message) => updates(message as SoundChanged))
          as SoundChanged;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SoundChanged() / SoundChanged.new instead')
  static SoundChanged create() => SoundChanged._();
  static $pb.GeneratedMessage $_createMessage() => SoundChanged._();
  @$core.override
  SoundChanged createEmptyInstance() => SoundChanged._();
  @$core.pragma('dart2js:noInline')
  static SoundChanged getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SoundChanged>(
          SoundChanged.$_createMessage);
  static SoundChanged? _defaultInstance;

  @$pb.TagNumber(1)
  $fixnum.Int64 get seq => $_getI64(0);
  @$pb.TagNumber(1)
  set seq($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSeq() => $_has(0);
  @$pb.TagNumber(1)
  void clearSeq() => $_clearField(1);

  @$pb.TagNumber(2)
  $pb.PbList<SettingChange> get changes => $_getList(1);

  @$pb.TagNumber(3)
  $pb.PbList<CableChange> get cableChanges => $_getList(2);

  @$pb.TagNumber(4)
  $pb.PbList<HiddenSetting> get hidden => $_getList(3);

  @$pb.TagNumber(5)
  $core.bool get hiddenChanged => $_getBF(4);
  @$pb.TagNumber(5)
  set hiddenChanged($core.bool value) => $_setBool(4, value);
  @$pb.TagNumber(5)
  $core.bool hasHiddenChanged() => $_has(4);
  @$pb.TagNumber(5)
  void clearHiddenChanged() => $_clearField(5);

  @$pb.TagNumber(6)
  $pb.PbList<SettingOptions> get options => $_getList(5);

  @$pb.TagNumber(7)
  $core.bool get voicesReleased => $_getBF(6);
  @$pb.TagNumber(7)
  set voicesReleased($core.bool value) => $_setBool(6, value);
  @$pb.TagNumber(7)
  $core.bool hasVoicesReleased() => $_has(6);
  @$pb.TagNumber(7)
  void clearVoicesReleased() => $_clearField(7);

  @$pb.TagNumber(8)
  $pb.PbList<EditError> get errors => $_getList(7);
}

class SoundXml extends $pb.GeneratedMessage {
  factory SoundXml({
    $core.String? xml,
    $fixnum.Int64? seq,
  }) {
    final result = SoundXml._();
    if (xml != null) result.xml = xml;
    if (seq != null) result.seq = seq;
    return result;
  }

  SoundXml._();

  factory SoundXml.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundXml()..mergeFromBuffer(data, registry);
  factory SoundXml.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundXml()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SoundXml',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SoundXml.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'xml')
    ..a<$fixnum.Int64>(2, _omitFieldNames ? '' : 'seq', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundXml clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundXml copyWith(void Function(SoundXml) updates) =>
      super.copyWith((message) => updates(message as SoundXml)) as SoundXml;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SoundXml() / SoundXml.new instead')
  static SoundXml create() => SoundXml._();
  static $pb.GeneratedMessage $_createMessage() => SoundXml._();
  @$core.override
  SoundXml createEmptyInstance() => SoundXml._();
  @$core.pragma('dart2js:noInline')
  static SoundXml getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SoundXml>(SoundXml.$_createMessage);
  static SoundXml? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get xml => $_getSZ(0);
  @$pb.TagNumber(1)
  set xml($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasXml() => $_has(0);
  @$pb.TagNumber(1)
  void clearXml() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get seq => $_getI64(1);
  @$pb.TagNumber(2)
  set seq($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSeq() => $_has(1);
  @$pb.TagNumber(2)
  void clearSeq() => $_clearField(2);
}

/// A Kit's drum. i counts every drum of any kind, in file order.
class Drum extends $pb.GeneratedMessage {
  factory Drum({
    $core.String? name,
    $core.String? kind,
    $core.String? samplePath,
  }) {
    final result = Drum._();
    if (name != null) result.name = name;
    if (kind != null) result.kind = kind;
    if (samplePath != null) result.samplePath = samplePath;
    return result;
  }

  Drum._();

  factory Drum.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Drum()..mergeFromBuffer(data, registry);
  factory Drum.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Drum()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Drum',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Drum.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..aOS(2, _omitFieldNames ? '' : 'kind')
    ..aOS(3, _omitFieldNames ? '' : 'samplePath')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Drum clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Drum copyWith(void Function(Drum) updates) =>
      super.copyWith((message) => updates(message as Drum)) as Drum;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Drum() / Drum.new instead')
  static Drum create() => Drum._();
  static $pb.GeneratedMessage $_createMessage() => Drum._();
  @$core.override
  Drum createEmptyInstance() => Drum._();
  @$core.pragma('dart2js:noInline')
  static Drum getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Drum>(Drum.$_createMessage);
  static Drum? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get kind => $_getSZ(1);
  @$pb.TagNumber(2)
  set kind($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasKind() => $_has(1);
  @$pb.TagNumber(2)
  void clearKind() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get samplePath => $_getSZ(2);
  @$pb.TagNumber(3)
  set samplePath($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSamplePath() => $_has(2);
  @$pb.TagNumber(3)
  void clearSamplePath() => $_clearField(3);
}

class AddDrum extends $pb.GeneratedMessage {
  factory AddDrum({
    $core.int? after,
    $core.String? xml,
    $core.bool? selected,
  }) {
    final result = AddDrum._();
    if (after != null) result.after = after;
    if (xml != null) result.xml = xml;
    if (selected != null) result.selected = selected;
    return result;
  }

  AddDrum._();

  factory AddDrum.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      AddDrum()..mergeFromBuffer(data, registry);
  factory AddDrum.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      AddDrum()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'AddDrum',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: AddDrum.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'after')
    ..aOS(2, _omitFieldNames ? '' : 'xml')
    ..aOB(3, _omitFieldNames ? '' : 'selected')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AddDrum clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AddDrum copyWith(void Function(AddDrum) updates) =>
      super.copyWith((message) => updates(message as AddDrum)) as AddDrum;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use AddDrum() / AddDrum.new instead')
  static AddDrum create() => AddDrum._();
  static $pb.GeneratedMessage $_createMessage() => AddDrum._();
  @$core.override
  AddDrum createEmptyInstance() => AddDrum._();
  @$core.pragma('dart2js:noInline')
  static AddDrum getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<AddDrum>(AddDrum.$_createMessage);
  static AddDrum? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get after => $_getIZ(0);
  @$pb.TagNumber(1)
  set after($core.int value) => $_setSignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAfter() => $_has(0);
  @$pb.TagNumber(1)
  void clearAfter() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get xml => $_getSZ(1);
  @$pb.TagNumber(2)
  set xml($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasXml() => $_has(1);
  @$pb.TagNumber(2)
  void clearXml() => $_clearField(2);

  /// Make it the Kit's selected drum, replacing any current selection. Meant only for the undo of a remove (pass back
  /// removed_selected): never set it for a copy, a new drum or a redo of an add.
  @$pb.TagNumber(3)
  $core.bool get selected => $_getBF(2);
  @$pb.TagNumber(3)
  set selected($core.bool value) => $_setBool(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSelected() => $_has(2);
  @$pb.TagNumber(3)
  void clearSelected() => $_clearField(3);
}

class RemoveDrum extends $pb.GeneratedMessage {
  factory RemoveDrum({
    $core.int? index,
  }) {
    final result = RemoveDrum._();
    if (index != null) result.index = index;
    return result;
  }

  RemoveDrum._();

  factory RemoveDrum.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RemoveDrum()..mergeFromBuffer(data, registry);
  factory RemoveDrum.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RemoveDrum()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RemoveDrum',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: RemoveDrum.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'index', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RemoveDrum clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RemoveDrum copyWith(void Function(RemoveDrum) updates) =>
      super.copyWith((message) => updates(message as RemoveDrum)) as RemoveDrum;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RemoveDrum() / RemoveDrum.new instead')
  static RemoveDrum create() => RemoveDrum._();
  static $pb.GeneratedMessage $_createMessage() => RemoveDrum._();
  @$core.override
  RemoveDrum createEmptyInstance() => RemoveDrum._();
  @$core.pragma('dart2js:noInline')
  static RemoveDrum getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RemoveDrum>(RemoveDrum.$_createMessage);
  static RemoveDrum? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get index => $_getIZ(0);
  @$pb.TagNumber(1)
  set index($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasIndex() => $_has(0);
  @$pb.TagNumber(1)
  void clearIndex() => $_clearField(1);
}

class MoveDrum extends $pb.GeneratedMessage {
  factory MoveDrum({
    $core.int? fromIndex,
    $core.int? toIndex,
  }) {
    final result = MoveDrum._();
    if (fromIndex != null) result.fromIndex = fromIndex;
    if (toIndex != null) result.toIndex = toIndex;
    return result;
  }

  MoveDrum._();

  factory MoveDrum.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MoveDrum()..mergeFromBuffer(data, registry);
  factory MoveDrum.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MoveDrum()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MoveDrum',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: MoveDrum.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'fromIndex', fieldType: $pb.PbFieldType.OU3)
    ..aI(2, _omitFieldNames ? '' : 'toIndex', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MoveDrum clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MoveDrum copyWith(void Function(MoveDrum) updates) =>
      super.copyWith((message) => updates(message as MoveDrum)) as MoveDrum;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use MoveDrum() / MoveDrum.new instead')
  static MoveDrum create() => MoveDrum._();
  static $pb.GeneratedMessage $_createMessage() => MoveDrum._();
  @$core.override
  MoveDrum createEmptyInstance() => MoveDrum._();
  @$core.pragma('dart2js:noInline')
  static MoveDrum getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<MoveDrum>(MoveDrum.$_createMessage);
  static MoveDrum? _defaultInstance;

  /// Named from_index / to_index (spec-v2 §13.1's from, to): `from` is a Python keyword.
  @$pb.TagNumber(1)
  $core.int get fromIndex => $_getIZ(0);
  @$pb.TagNumber(1)
  set fromIndex($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFromIndex() => $_has(0);
  @$pb.TagNumber(1)
  void clearFromIndex() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get toIndex => $_getIZ(1);
  @$pb.TagNumber(2)
  set toIndex($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasToIndex() => $_has(1);
  @$pb.TagNumber(2)
  void clearToIndex() => $_clearField(2);
}

enum EditKit_Change { addDrum, removeDrum, moveDrum, setDrums, notSet }

/// Changes the Editor Kit's drum list. Exactly one reply, KitChanged or ErrorReply{edit_kit}, in queue order with Edits.
class EditKit extends $pb.GeneratedMessage {
  factory EditKit({
    AddDrum? addDrum,
    RemoveDrum? removeDrum,
    MoveDrum? moveDrum,
    SetDrums? setDrums,
  }) {
    final result = EditKit._();
    if (addDrum != null) result.addDrum = addDrum;
    if (removeDrum != null) result.removeDrum = removeDrum;
    if (moveDrum != null) result.moveDrum = moveDrum;
    if (setDrums != null) result.setDrums = setDrums;
    return result;
  }

  EditKit._();

  factory EditKit.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EditKit()..mergeFromBuffer(data, registry);
  factory EditKit.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EditKit()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, EditKit_Change> _EditKit_ChangeByTag = {
    1: EditKit_Change.addDrum,
    2: EditKit_Change.removeDrum,
    3: EditKit_Change.moveDrum,
    4: EditKit_Change.setDrums,
    0: EditKit_Change.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'EditKit',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: EditKit.$_createMessage)
    ..oo(0, [1, 2, 3, 4])
    ..aOM<AddDrum>(1, _omitFieldNames ? '' : 'addDrum',
        subBuilder: AddDrum.$_createMessage)
    ..aOM<RemoveDrum>(2, _omitFieldNames ? '' : 'removeDrum',
        subBuilder: RemoveDrum.$_createMessage)
    ..aOM<MoveDrum>(3, _omitFieldNames ? '' : 'moveDrum',
        subBuilder: MoveDrum.$_createMessage)
    ..aOM<SetDrums>(4, _omitFieldNames ? '' : 'setDrums',
        subBuilder: SetDrums.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EditKit clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EditKit copyWith(void Function(EditKit) updates) =>
      super.copyWith((message) => updates(message as EditKit)) as EditKit;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use EditKit() / EditKit.new instead')
  static EditKit create() => EditKit._();
  static $pb.GeneratedMessage $_createMessage() => EditKit._();
  @$core.override
  EditKit createEmptyInstance() => EditKit._();
  @$core.pragma('dart2js:noInline')
  static EditKit getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<EditKit>(EditKit.$_createMessage);
  static EditKit? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  EditKit_Change whichChange() => _EditKit_ChangeByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  void clearChange() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  AddDrum get addDrum => $_getN(0);
  @$pb.TagNumber(1)
  set addDrum(AddDrum value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasAddDrum() => $_has(0);
  @$pb.TagNumber(1)
  void clearAddDrum() => $_clearField(1);
  @$pb.TagNumber(1)
  AddDrum ensureAddDrum() => $_ensure(0);

  @$pb.TagNumber(2)
  RemoveDrum get removeDrum => $_getN(1);
  @$pb.TagNumber(2)
  set removeDrum(RemoveDrum value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasRemoveDrum() => $_has(1);
  @$pb.TagNumber(2)
  void clearRemoveDrum() => $_clearField(2);
  @$pb.TagNumber(2)
  RemoveDrum ensureRemoveDrum() => $_ensure(1);

  @$pb.TagNumber(3)
  MoveDrum get moveDrum => $_getN(2);
  @$pb.TagNumber(3)
  set moveDrum(MoveDrum value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasMoveDrum() => $_has(2);
  @$pb.TagNumber(3)
  void clearMoveDrum() => $_clearField(3);
  @$pb.TagNumber(3)
  MoveDrum ensureMoveDrum() => $_ensure(2);

  @$pb.TagNumber(4)
  SetDrums get setDrums => $_getN(3);
  @$pb.TagNumber(4)
  set setDrums(SetDrums value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasSetDrums() => $_has(3);
  @$pb.TagNumber(4)
  void clearSetDrums() => $_clearField(4);
  @$pb.TagNumber(4)
  SetDrums ensureSetDrums() => $_ensure(3);
}

/// Replaces every drum of the Editor Kit (Kit FX untouched): the undo of a SliceSample (spec-v2 §13.6), and of a
/// set_drums. Its KitChanged's removed_xml holds every drum it replaced, with removed_selected beside each, so its own
/// undo is set_drums{xml: removed_xml, selected: the index removed_selected marks}.
class SetDrums extends $pb.GeneratedMessage {
  factory SetDrums({
    $core.Iterable<$core.String>? xml,
    $core.int? selected,
  }) {
    final result = SetDrums._();
    if (xml != null) result.xml.addAll(xml);
    if (selected != null) result.selected = selected;
    return result;
  }

  SetDrums._();

  factory SetDrums.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetDrums()..mergeFromBuffer(data, registry);
  factory SetDrums.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetDrums()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetDrums',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SetDrums.$_createMessage)
    ..pPS(1, _omitFieldNames ? '' : 'xml')
    ..aI(2, _omitFieldNames ? '' : 'selected')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetDrums clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetDrums copyWith(void Function(SetDrums) updates) =>
      super.copyWith((message) => updates(message as SetDrums)) as SetDrums;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SetDrums() / SetDrums.new instead')
  static SetDrums create() => SetDrums._();
  static $pb.GeneratedMessage $_createMessage() => SetDrums._();
  @$core.override
  SetDrums createEmptyInstance() => SetDrums._();
  @$core.pragma('dart2js:noInline')
  static SetDrums getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetDrums>(SetDrums.$_createMessage);
  static SetDrums? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<$core.String> get xml => $_getList(0);

  @$pb.TagNumber(2)
  $core.int get selected => $_getIZ(1);
  @$pb.TagNumber(2)
  set selected($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSelected() => $_has(1);
  @$pb.TagNumber(2)
  void clearSelected() => $_clearField(2);
}

/// A manual slice point (spec-v2 §13.6): where the slice starts, in the file's frames, and its transpose in semitones
/// (clamped to -24..+24). Each slice ends where the next starts; the last at the file's end.
class SlicePoint extends $pb.GeneratedMessage {
  factory SlicePoint({
    $core.int? start,
    $core.int? transpose,
  }) {
    final result = SlicePoint._();
    if (start != null) result.start = start;
    if (transpose != null) result.transpose = transpose;
    return result;
  }

  SlicePoint._();

  factory SlicePoint.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SlicePoint()..mergeFromBuffer(data, registry);
  factory SlicePoint.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SlicePoint()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SlicePoint',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SlicePoint.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'start', fieldType: $pb.PbFieldType.OU3)
    ..aI(2, _omitFieldNames ? '' : 'transpose', fieldType: $pb.PbFieldType.OS3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SlicePoint clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SlicePoint copyWith(void Function(SlicePoint) updates) =>
      super.copyWith((message) => updates(message as SlicePoint)) as SlicePoint;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SlicePoint() / SlicePoint.new instead')
  static SlicePoint create() => SlicePoint._();
  static $pb.GeneratedMessage $_createMessage() => SlicePoint._();
  @$core.override
  SlicePoint createEmptyInstance() => SlicePoint._();
  @$core.pragma('dart2js:noInline')
  static SlicePoint getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SlicePoint>(SlicePoint.$_createMessage);
  static SlicePoint? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get start => $_getIZ(0);
  @$pb.TagNumber(1)
  set start($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasStart() => $_has(0);
  @$pb.TagNumber(1)
  void clearStart() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get transpose => $_getIZ(1);
  @$pb.TagNumber(2)
  set transpose($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTranspose() => $_has(1);
  @$pb.TagNumber(2)
  void clearTranspose() => $_clearField(2);
}

/// Slices a WAV into the drums of the Editor Kit, which must have one drum (spec-v2 §13.6), as the firmware's slicer
/// does. Exactly one of: count, 2 to 256 equal slices (region mode); points, 1 to 64 in ascending order, no two equal,
/// each start below the file's length (manual mode). One reply, KitChanged (removed_xml: the one drum it replaced) or
/// ErrorReply{slice_sample}, in queue order with Edits and EditKits (§13.1).
class SliceSample extends $pb.GeneratedMessage {
  factory SliceSample({
    $core.String? path,
    $core.int? count,
    $core.Iterable<SlicePoint>? points,
  }) {
    final result = SliceSample._();
    if (path != null) result.path = path;
    if (count != null) result.count = count;
    if (points != null) result.points.addAll(points);
    return result;
  }

  SliceSample._();

  factory SliceSample.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SliceSample()..mergeFromBuffer(data, registry);
  factory SliceSample.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SliceSample()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SliceSample',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SliceSample.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..aI(2, _omitFieldNames ? '' : 'count', fieldType: $pb.PbFieldType.OU3)
    ..pPM<SlicePoint>(3, _omitFieldNames ? '' : 'points',
        subBuilder: SlicePoint.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SliceSample clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SliceSample copyWith(void Function(SliceSample) updates) =>
      super.copyWith((message) => updates(message as SliceSample))
          as SliceSample;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SliceSample() / SliceSample.new instead')
  static SliceSample create() => SliceSample._();
  static $pb.GeneratedMessage $_createMessage() => SliceSample._();
  @$core.override
  SliceSample createEmptyInstance() => SliceSample._();
  @$core.pragma('dart2js:noInline')
  static SliceSample getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SliceSample>(
          SliceSample.$_createMessage);
  static SliceSample? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get count => $_getIZ(1);
  @$pb.TagNumber(2)
  set count($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCount() => $_has(1);
  @$pb.TagNumber(2)
  void clearCount() => $_clearField(2);

  @$pb.TagNumber(3)
  $pb.PbList<SlicePoint> get points => $_getList(2);
}

/// The whole Kit after a list change, under the new names (a change renames drums: soundSources.<i> shifts with i),
/// and the XML of every drum it removed. One undo step; marks the sound Edited.
class KitChanged extends $pb.GeneratedMessage {
  factory KitChanged({
    $core.Iterable<Drum>? drums,
    $core.Iterable<$core.String>? removedXml,
    $core.Iterable<SettingValue>? values,
    $core.Iterable<PatchCable>? cables,
    $core.Iterable<HiddenSetting>? hidden,
    $core.Iterable<SettingOptions>? options,
    $core.Iterable<$core.bool>? removedSelected,
  }) {
    final result = KitChanged._();
    if (drums != null) result.drums.addAll(drums);
    if (removedXml != null) result.removedXml.addAll(removedXml);
    if (values != null) result.values.addAll(values);
    if (cables != null) result.cables.addAll(cables);
    if (hidden != null) result.hidden.addAll(hidden);
    if (options != null) result.options.addAll(options);
    if (removedSelected != null) result.removedSelected.addAll(removedSelected);
    return result;
  }

  KitChanged._();

  factory KitChanged.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KitChanged()..mergeFromBuffer(data, registry);
  factory KitChanged.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KitChanged()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'KitChanged',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: KitChanged.$_createMessage)
    ..pPM<Drum>(1, _omitFieldNames ? '' : 'drums',
        subBuilder: Drum.$_createMessage)
    ..pPS(2, _omitFieldNames ? '' : 'removedXml')
    ..pPM<SettingValue>(3, _omitFieldNames ? '' : 'values',
        subBuilder: SettingValue.$_createMessage)
    ..pPM<PatchCable>(4, _omitFieldNames ? '' : 'cables',
        subBuilder: PatchCable.$_createMessage)
    ..pPM<HiddenSetting>(5, _omitFieldNames ? '' : 'hidden',
        subBuilder: HiddenSetting.$_createMessage)
    ..pPM<SettingOptions>(6, _omitFieldNames ? '' : 'options',
        subBuilder: SettingOptions.$_createMessage)
    ..p<$core.bool>(
        7, _omitFieldNames ? '' : 'removedSelected', $pb.PbFieldType.KB)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KitChanged clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KitChanged copyWith(void Function(KitChanged) updates) =>
      super.copyWith((message) => updates(message as KitChanged)) as KitChanged;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use KitChanged() / KitChanged.new instead')
  static KitChanged create() => KitChanged._();
  static $pb.GeneratedMessage $_createMessage() => KitChanged._();
  @$core.override
  KitChanged createEmptyInstance() => KitChanged._();
  @$core.pragma('dart2js:noInline')
  static KitChanged getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<KitChanged>(KitChanged.$_createMessage);
  static KitChanged? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<Drum> get drums => $_getList(0);

  @$pb.TagNumber(2)
  $pb.PbList<$core.String> get removedXml => $_getList(1);

  @$pb.TagNumber(3)
  $pb.PbList<SettingValue> get values => $_getList(2);

  @$pb.TagNumber(4)
  $pb.PbList<PatchCable> get cables => $_getList(3);

  @$pb.TagNumber(5)
  $pb.PbList<HiddenSetting> get hidden => $_getList(4);

  @$pb.TagNumber(6)
  $pb.PbList<SettingOptions> get options => $_getList(5);

  /// One per removed_xml: whether that drum was the Kit's selected drum. Its undo is add_drum{xml, selected}, so the
  /// Kit comes back byte for byte (the file stores the selection as its selectedDrumIndex).
  @$pb.TagNumber(7)
  $pb.PbList<$core.bool> get removedSelected => $_getList(6);
}

/// A card folder's listing (from the Backend's card folder): `SAMPLES` or `DX7` or a folder under one. Answered by
/// FolderListing, or ErrorReply{list_folder}, one per request in the order they came.
class ListFolder extends $pb.GeneratedMessage {
  factory ListFolder({
    $core.String? path,
  }) {
    final result = ListFolder._();
    if (path != null) result.path = path;
    return result;
  }

  ListFolder._();

  factory ListFolder.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListFolder()..mergeFromBuffer(data, registry);
  factory ListFolder.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListFolder()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListFolder',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: ListFolder.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListFolder clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListFolder copyWith(void Function(ListFolder) updates) =>
      super.copyWith((message) => updates(message as ListFolder)) as ListFolder;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListFolder() / ListFolder.new instead')
  static ListFolder create() => ListFolder._();
  static $pb.GeneratedMessage $_createMessage() => ListFolder._();
  @$core.override
  ListFolder createEmptyInstance() => ListFolder._();
  @$core.pragma('dart2js:noInline')
  static ListFolder getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListFolder>(ListFolder.$_createMessage);
  static ListFolder? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);
}

class FolderEntry extends $pb.GeneratedMessage {
  factory FolderEntry({
    $core.String? name,
    $core.int? fileCount,
  }) {
    final result = FolderEntry._();
    if (name != null) result.name = name;
    if (fileCount != null) result.fileCount = fileCount;
    return result;
  }

  FolderEntry._();

  factory FolderEntry.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FolderEntry()..mergeFromBuffer(data, registry);
  factory FolderEntry.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FolderEntry()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FolderEntry',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: FolderEntry.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..aI(2, _omitFieldNames ? '' : 'fileCount', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FolderEntry clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FolderEntry copyWith(void Function(FolderEntry) updates) =>
      super.copyWith((message) => updates(message as FolderEntry))
          as FolderEntry;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FolderEntry() / FolderEntry.new instead')
  static FolderEntry create() => FolderEntry._();
  static $pb.GeneratedMessage $_createMessage() => FolderEntry._();
  @$core.override
  FolderEntry createEmptyInstance() => FolderEntry._();
  @$core.pragma('dart2js:noInline')
  static FolderEntry getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<FolderEntry>(
          FolderEntry.$_createMessage);
  static FolderEntry? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get fileCount => $_getIZ(1);
  @$pb.TagNumber(2)
  set fileCount($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasFileCount() => $_has(1);
  @$pb.TagNumber(2)
  void clearFileCount() => $_clearField(2);
}

class FileEntry extends $pb.GeneratedMessage {
  factory FileEntry({
    $core.String? name,
    $fixnum.Int64? size,
  }) {
    final result = FileEntry._();
    if (name != null) result.name = name;
    if (size != null) result.size = size;
    return result;
  }

  FileEntry._();

  factory FileEntry.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileEntry()..mergeFromBuffer(data, registry);
  factory FileEntry.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileEntry()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileEntry',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: FileEntry.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..a<$fixnum.Int64>(2, _omitFieldNames ? '' : 'size', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileEntry clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileEntry copyWith(void Function(FileEntry) updates) =>
      super.copyWith((message) => updates(message as FileEntry)) as FileEntry;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileEntry() / FileEntry.new instead')
  static FileEntry create() => FileEntry._();
  static $pb.GeneratedMessage $_createMessage() => FileEntry._();
  @$core.override
  FileEntry createEmptyInstance() => FileEntry._();
  @$core.pragma('dart2js:noInline')
  static FileEntry getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FileEntry>(FileEntry.$_createMessage);
  static FileEntry? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get size => $_getI64(1);
  @$pb.TagNumber(2)
  set size($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSize() => $_has(1);
  @$pb.TagNumber(2)
  void clearSize() => $_clearField(2);
}

class FolderListing extends $pb.GeneratedMessage {
  factory FolderListing({
    $core.String? path,
    $core.Iterable<FolderEntry>? folders,
    $core.Iterable<FileEntry>? files,
  }) {
    final result = FolderListing._();
    if (path != null) result.path = path;
    if (folders != null) result.folders.addAll(folders);
    if (files != null) result.files.addAll(files);
    return result;
  }

  FolderListing._();

  factory FolderListing.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FolderListing()..mergeFromBuffer(data, registry);
  factory FolderListing.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FolderListing()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FolderListing',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: FolderListing.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..pPM<FolderEntry>(2, _omitFieldNames ? '' : 'folders',
        subBuilder: FolderEntry.$_createMessage)
    ..pPM<FileEntry>(3, _omitFieldNames ? '' : 'files',
        subBuilder: FileEntry.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FolderListing clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FolderListing copyWith(void Function(FolderListing) updates) =>
      super.copyWith((message) => updates(message as FolderListing))
          as FolderListing;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FolderListing() / FolderListing.new instead')
  static FolderListing create() => FolderListing._();
  static $pb.GeneratedMessage $_createMessage() => FolderListing._();
  @$core.override
  FolderListing createEmptyInstance() => FolderListing._();
  @$core.pragma('dart2js:noInline')
  static FolderListing getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<FolderListing>(
          FolderListing.$_createMessage);
  static FolderListing? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $pb.PbList<FolderEntry> get folders => $_getList(1);

  @$pb.TagNumber(3)
  $pb.PbList<FileEntry> get files => $_getList(2);
}

/// A WAV's or a plain AIFF's (E54) waveform over a range of its frames (the whole file without one). Answered by
/// Waveform, or ErrorReply{get_waveform} for a range outside the file or start_frame >= end_frame (never clamped), one
/// per request in the order they came.
class GetWaveform extends $pb.GeneratedMessage {
  factory GetWaveform({
    $core.String? path,
    $fixnum.Int64? startFrame,
    $fixnum.Int64? endFrame,
  }) {
    final result = GetWaveform._();
    if (path != null) result.path = path;
    if (startFrame != null) result.startFrame = startFrame;
    if (endFrame != null) result.endFrame = endFrame;
    return result;
  }

  GetWaveform._();

  factory GetWaveform.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetWaveform()..mergeFromBuffer(data, registry);
  factory GetWaveform.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetWaveform()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetWaveform',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: GetWaveform.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..a<$fixnum.Int64>(
        2, _omitFieldNames ? '' : 'startFrame', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..a<$fixnum.Int64>(
        3, _omitFieldNames ? '' : 'endFrame', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetWaveform clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetWaveform copyWith(void Function(GetWaveform) updates) =>
      super.copyWith((message) => updates(message as GetWaveform))
          as GetWaveform;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use GetWaveform() / GetWaveform.new instead')
  static GetWaveform create() => GetWaveform._();
  static $pb.GeneratedMessage $_createMessage() => GetWaveform._();
  @$core.override
  GetWaveform createEmptyInstance() => GetWaveform._();
  @$core.pragma('dart2js:noInline')
  static GetWaveform getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GetWaveform>(
          GetWaveform.$_createMessage);
  static GetWaveform? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get startFrame => $_getI64(1);
  @$pb.TagNumber(2)
  set startFrame($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasStartFrame() => $_has(1);
  @$pb.TagNumber(2)
  void clearStartFrame() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get endFrame => $_getI64(2);
  @$pb.TagNumber(3)
  set endFrame($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasEndFrame() => $_has(2);
  @$pb.TagNumber(3)
  void clearEndFrame() => $_clearField(3);
}

class Waveform extends $pb.GeneratedMessage {
  factory Waveform({
    $core.String? path,
    $fixnum.Int64? frames,
    $core.int? sampleRate,
    $fixnum.Int64? startFrame,
    $fixnum.Int64? endFrame,
    $core.Iterable<PeakPair>? peaks,
    $core.int? cycleFrames,
    $core.int? channels,
  }) {
    final result = Waveform._();
    if (path != null) result.path = path;
    if (frames != null) result.frames = frames;
    if (sampleRate != null) result.sampleRate = sampleRate;
    if (startFrame != null) result.startFrame = startFrame;
    if (endFrame != null) result.endFrame = endFrame;
    if (peaks != null) result.peaks.addAll(peaks);
    if (cycleFrames != null) result.cycleFrames = cycleFrames;
    if (channels != null) result.channels = channels;
    return result;
  }

  Waveform._();

  factory Waveform.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Waveform()..mergeFromBuffer(data, registry);
  factory Waveform.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Waveform()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Waveform',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Waveform.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..a<$fixnum.Int64>(2, _omitFieldNames ? '' : 'frames', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..aI(3, _omitFieldNames ? '' : 'sampleRate', fieldType: $pb.PbFieldType.OU3)
    ..a<$fixnum.Int64>(
        4, _omitFieldNames ? '' : 'startFrame', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..a<$fixnum.Int64>(
        5, _omitFieldNames ? '' : 'endFrame', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..pPM<PeakPair>(6, _omitFieldNames ? '' : 'peaks',
        subBuilder: PeakPair.$_createMessage)
    ..aI(7, _omitFieldNames ? '' : 'cycleFrames',
        fieldType: $pb.PbFieldType.OU3)
    ..aI(8, _omitFieldNames ? '' : 'channels', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Waveform clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Waveform copyWith(void Function(Waveform) updates) =>
      super.copyWith((message) => updates(message as Waveform)) as Waveform;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Waveform() / Waveform.new instead')
  static Waveform create() => Waveform._();
  static $pb.GeneratedMessage $_createMessage() => Waveform._();
  @$core.override
  Waveform createEmptyInstance() => Waveform._();
  @$core.pragma('dart2js:noInline')
  static Waveform getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Waveform>(Waveform.$_createMessage);
  static Waveform? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get frames => $_getI64(1);
  @$pb.TagNumber(2)
  set frames($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasFrames() => $_has(1);
  @$pb.TagNumber(2)
  void clearFrames() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get sampleRate => $_getIZ(2);
  @$pb.TagNumber(3)
  set sampleRate($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSampleRate() => $_has(2);
  @$pb.TagNumber(3)
  void clearSampleRate() => $_clearField(3);

  @$pb.TagNumber(4)
  $fixnum.Int64 get startFrame => $_getI64(3);
  @$pb.TagNumber(4)
  set startFrame($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasStartFrame() => $_has(3);
  @$pb.TagNumber(4)
  void clearStartFrame() => $_clearField(4);

  @$pb.TagNumber(5)
  $fixnum.Int64 get endFrame => $_getI64(4);
  @$pb.TagNumber(5)
  set endFrame($fixnum.Int64 value) => $_setInt64(4, value);
  @$pb.TagNumber(5)
  $core.bool hasEndFrame() => $_has(4);
  @$pb.TagNumber(5)
  void clearEndFrame() => $_clearField(5);

  /// About 2000 min/max pairs over the range (-1..1, every channel); one per frame when the range is shorter.
  @$pb.TagNumber(6)
  $pb.PbList<PeakPair> get peaks => $_getList(5);

  /// A wavetable's cycle length (E54): its clm chunk's, else 2048 for a mono WAV of whole 2048-frame cycles; 0 for a
  /// sample.
  @$pb.TagNumber(7)
  $core.int get cycleFrames => $_getIZ(6);
  @$pb.TagNumber(7)
  set cycleFrames($core.int value) => $_setUnsignedInt32(6, value);
  @$pb.TagNumber(7)
  $core.bool hasCycleFrames() => $_has(6);
  @$pb.TagNumber(7)
  void clearCycleFrames() => $_clearField(7);

  @$pb.TagNumber(8)
  $core.int get channels => $_getIZ(7);
  @$pb.TagNumber(8)
  set channels($core.int value) => $_setUnsignedInt32(7, value);
  @$pb.TagNumber(8)
  $core.bool hasChannels() => $_has(7);
  @$pb.TagNumber(8)
  void clearChannels() => $_clearField(8);
}

/// Copies a file from elsewhere on the computer into the card folder under SAMPLES/IMPORTED/, never overwriting (a
/// taken name gets " 2", " 3" ...), into the live Engine's overlay, and refreshes the card image as a save does.
/// Answered by SampleImported (then CardStatus, Catalog ...), or ErrorReply{import_sample} with no card.
class ImportSample extends $pb.GeneratedMessage {
  factory ImportSample({
    $core.String? hostPath,
  }) {
    final result = ImportSample._();
    if (hostPath != null) result.hostPath = hostPath;
    return result;
  }

  ImportSample._();

  factory ImportSample.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ImportSample()..mergeFromBuffer(data, registry);
  factory ImportSample.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ImportSample()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ImportSample',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: ImportSample.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'hostPath')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ImportSample clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ImportSample copyWith(void Function(ImportSample) updates) =>
      super.copyWith((message) => updates(message as ImportSample))
          as ImportSample;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ImportSample() / ImportSample.new instead')
  static ImportSample create() => ImportSample._();
  static $pb.GeneratedMessage $_createMessage() => ImportSample._();
  @$core.override
  ImportSample createEmptyInstance() => ImportSample._();
  @$core.pragma('dart2js:noInline')
  static ImportSample getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ImportSample>(
          ImportSample.$_createMessage);
  static ImportSample? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get hostPath => $_getSZ(0);
  @$pb.TagNumber(1)
  set hostPath($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasHostPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearHostPath() => $_clearField(1);
}

class SampleImported extends $pb.GeneratedMessage {
  factory SampleImported({
    $core.String? cardPath,
    $core.bool? ok,
    $core.String? error,
    $core.String? hostPath,
  }) {
    final result = SampleImported._();
    if (cardPath != null) result.cardPath = cardPath;
    if (ok != null) result.ok = ok;
    if (error != null) result.error = error;
    if (hostPath != null) result.hostPath = hostPath;
    return result;
  }

  SampleImported._();

  factory SampleImported.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SampleImported()..mergeFromBuffer(data, registry);
  factory SampleImported.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SampleImported()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SampleImported',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SampleImported.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'cardPath')
    ..aOB(2, _omitFieldNames ? '' : 'ok')
    ..aOS(3, _omitFieldNames ? '' : 'error')
    ..aOS(4, _omitFieldNames ? '' : 'hostPath')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SampleImported clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SampleImported copyWith(void Function(SampleImported) updates) =>
      super.copyWith((message) => updates(message as SampleImported))
          as SampleImported;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SampleImported() / SampleImported.new instead')
  static SampleImported create() => SampleImported._();
  static $pb.GeneratedMessage $_createMessage() => SampleImported._();
  @$core.override
  SampleImported createEmptyInstance() => SampleImported._();
  @$core.pragma('dart2js:noInline')
  static SampleImported getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SampleImported>(
          SampleImported.$_createMessage);
  static SampleImported? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get cardPath => $_getSZ(0);
  @$pb.TagNumber(1)
  set cardPath($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCardPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearCardPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.bool get ok => $_getBF(1);
  @$pb.TagNumber(2)
  set ok($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOk() => $_has(1);
  @$pb.TagNumber(2)
  void clearOk() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get error => $_getSZ(2);
  @$pb.TagNumber(3)
  set error($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasError() => $_has(2);
  @$pb.TagNumber(3)
  void clearError() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get hostPath => $_getSZ(3);
  @$pb.TagNumber(4)
  set hostPath($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasHostPath() => $_has(3);
  @$pb.TagNumber(4)
  void clearHostPath() => $_clearField(4);
}

/// A .syx file's voice names, read by the firmware's DX7Cartridge from the card folder (as ListFolder reads it).
/// Answered by Dx7Bank, or ErrorReply{list_dx7_bank} (no card, a path outside DX7, a file the reader refuses), one per
/// request in the order they came, beside ListFolder and GetWaveform.
class ListDx7Bank extends $pb.GeneratedMessage {
  factory ListDx7Bank({
    $core.String? path,
  }) {
    final result = ListDx7Bank._();
    if (path != null) result.path = path;
    return result;
  }

  ListDx7Bank._();

  factory ListDx7Bank.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListDx7Bank()..mergeFromBuffer(data, registry);
  factory ListDx7Bank.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListDx7Bank()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListDx7Bank',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: ListDx7Bank.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListDx7Bank clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListDx7Bank copyWith(void Function(ListDx7Bank) updates) =>
      super.copyWith((message) => updates(message as ListDx7Bank))
          as ListDx7Bank;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListDx7Bank() / ListDx7Bank.new instead')
  static ListDx7Bank create() => ListDx7Bank._();
  static $pb.GeneratedMessage $_createMessage() => ListDx7Bank._();
  @$core.override
  ListDx7Bank createEmptyInstance() => ListDx7Bank._();
  @$core.pragma('dart2js:noInline')
  static ListDx7Bank getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ListDx7Bank>(
          ListDx7Bank.$_createMessage);
  static ListDx7Bank? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);
}

class Dx7Bank extends $pb.GeneratedMessage {
  factory Dx7Bank({
    $core.String? path,
    $core.Iterable<$core.String>? names,
  }) {
    final result = Dx7Bank._();
    if (path != null) result.path = path;
    if (names != null) result.names.addAll(names);
    return result;
  }

  Dx7Bank._();

  factory Dx7Bank.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Dx7Bank()..mergeFromBuffer(data, registry);
  factory Dx7Bank.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Dx7Bank()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Dx7Bank',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Dx7Bank.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..pPS(2, _omitFieldNames ? '' : 'names')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Dx7Bank clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Dx7Bank copyWith(void Function(Dx7Bank) updates) =>
      super.copyWith((message) => updates(message as Dx7Bank)) as Dx7Bank;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Dx7Bank() / Dx7Bank.new instead')
  static Dx7Bank create() => Dx7Bank._();
  static $pb.GeneratedMessage $_createMessage() => Dx7Bank._();
  @$core.override
  Dx7Bank createEmptyInstance() => Dx7Bank._();
  @$core.pragma('dart2js:noInline')
  static Dx7Bank getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Dx7Bank>(Dx7Bank.$_createMessage);
  static Dx7Bank? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $pb.PbList<$core.String> get names => $_getList(1);
}

/// Loads voice `index` of a .syx bank into a DX7 oscillator, as the Deluge's cartridge menu does. An edit: answered in
/// the editor's queue by SoundChanged (every DX7 Setting the voice changed, so its old values undo it), or
/// ErrorReply{load_dx7_patch}, which changes nothing.
class LoadDx7Patch extends $pb.GeneratedMessage {
  factory LoadDx7Patch({
    $fixnum.Int64? seq,
    $core.int? osc,
    $core.String? path,
    $core.int? index,
    $core.int? drum,
  }) {
    final result = LoadDx7Patch._();
    if (seq != null) result.seq = seq;
    if (osc != null) result.osc = osc;
    if (path != null) result.path = path;
    if (index != null) result.index = index;
    if (drum != null) result.drum = drum;
    return result;
  }

  LoadDx7Patch._();

  factory LoadDx7Patch.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LoadDx7Patch()..mergeFromBuffer(data, registry);
  factory LoadDx7Patch.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LoadDx7Patch()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LoadDx7Patch',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: LoadDx7Patch.$_createMessage)
    ..a<$fixnum.Int64>(1, _omitFieldNames ? '' : 'seq', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..aI(2, _omitFieldNames ? '' : 'osc', fieldType: $pb.PbFieldType.OU3)
    ..aOS(3, _omitFieldNames ? '' : 'path')
    ..aI(4, _omitFieldNames ? '' : 'index', fieldType: $pb.PbFieldType.OU3)
    ..aI(5, _omitFieldNames ? '' : 'drum', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LoadDx7Patch clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LoadDx7Patch copyWith(void Function(LoadDx7Patch) updates) =>
      super.copyWith((message) => updates(message as LoadDx7Patch))
          as LoadDx7Patch;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LoadDx7Patch() / LoadDx7Patch.new instead')
  static LoadDx7Patch create() => LoadDx7Patch._();
  static $pb.GeneratedMessage $_createMessage() => LoadDx7Patch._();
  @$core.override
  LoadDx7Patch createEmptyInstance() => LoadDx7Patch._();
  @$core.pragma('dart2js:noInline')
  static LoadDx7Patch getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<LoadDx7Patch>(
          LoadDx7Patch.$_createMessage);
  static LoadDx7Patch? _defaultInstance;

  @$pb.TagNumber(1)
  $fixnum.Int64 get seq => $_getI64(0);
  @$pb.TagNumber(1)
  set seq($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSeq() => $_has(0);
  @$pb.TagNumber(1)
  void clearSeq() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get osc => $_getIZ(1);
  @$pb.TagNumber(2)
  set osc($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOsc() => $_has(1);
  @$pb.TagNumber(2)
  void clearOsc() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get path => $_getSZ(2);
  @$pb.TagNumber(3)
  set path($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPath() => $_has(2);
  @$pb.TagNumber(3)
  void clearPath() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.int get index => $_getIZ(3);
  @$pb.TagNumber(4)
  set index($core.int value) => $_setUnsignedInt32(3, value);
  @$pb.TagNumber(4)
  $core.bool hasIndex() => $_has(3);
  @$pb.TagNumber(4)
  void clearIndex() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.int get drum => $_getIZ(4);
  @$pb.TagNumber(5)
  set drum($core.int value) => $_setUnsignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasDrum() => $_has(4);
  @$pb.TagNumber(5)
  void clearDrum() => $_clearField(5);
}

class SaveSound extends $pb.GeneratedMessage {
  factory SaveSound({
    $core.String? path,
    $core.bool? overwrite,
  }) {
    final result = SaveSound._();
    if (path != null) result.path = path;
    if (overwrite != null) result.overwrite = overwrite;
    return result;
  }

  SaveSound._();

  factory SaveSound.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SaveSound()..mergeFromBuffer(data, registry);
  factory SaveSound.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SaveSound()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SaveSound',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SaveSound.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..aOB(2, _omitFieldNames ? '' : 'overwrite')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SaveSound clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SaveSound copyWith(void Function(SaveSound) updates) =>
      super.copyWith((message) => updates(message as SaveSound)) as SaveSound;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SaveSound() / SaveSound.new instead')
  static SaveSound create() => SaveSound._();
  static $pb.GeneratedMessage $_createMessage() => SaveSound._();
  @$core.override
  SaveSound createEmptyInstance() => SaveSound._();
  @$core.pragma('dart2js:noInline')
  static SaveSound getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SaveSound>(SaveSound.$_createMessage);
  static SaveSound? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.bool get overwrite => $_getBF(1);
  @$pb.TagNumber(2)
  set overwrite($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOverwrite() => $_has(1);
  @$pb.TagNumber(2)
  void clearOverwrite() => $_clearField(2);
}

class SendToDeluge extends $pb.GeneratedMessage {
  factory SendToDeluge({
    $core.String? id,
    $core.String? path,
    SendToDeluge_OnClash? onClash,
  }) {
    final result = SendToDeluge._();
    if (id != null) result.id = id;
    if (path != null) result.path = path;
    if (onClash != null) result.onClash = onClash;
    return result;
  }

  SendToDeluge._();

  factory SendToDeluge.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendToDeluge()..mergeFromBuffer(data, registry);
  factory SendToDeluge.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendToDeluge()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendToDeluge',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SendToDeluge.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOS(2, _omitFieldNames ? '' : 'path')
    ..aE<SendToDeluge_OnClash>(3, _omitFieldNames ? '' : 'onClash',
        enumValues: SendToDeluge_OnClash.values)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendToDeluge clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendToDeluge copyWith(void Function(SendToDeluge) updates) =>
      super.copyWith((message) => updates(message as SendToDeluge))
          as SendToDeluge;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SendToDeluge() / SendToDeluge.new instead')
  static SendToDeluge create() => SendToDeluge._();
  static $pb.GeneratedMessage $_createMessage() => SendToDeluge._();
  @$core.override
  SendToDeluge createEmptyInstance() => SendToDeluge._();
  @$core.pragma('dart2js:noInline')
  static SendToDeluge getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SendToDeluge>(
          SendToDeluge.$_createMessage);
  static SendToDeluge? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get path => $_getSZ(1);
  @$pb.TagNumber(2)
  set path($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPath() => $_has(1);
  @$pb.TagNumber(2)
  void clearPath() => $_clearField(2);

  @$pb.TagNumber(3)
  SendToDeluge_OnClash get onClash => $_getN(2);
  @$pb.TagNumber(3)
  set onClash(SendToDeluge_OnClash value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasOnClash() => $_has(2);
  @$pb.TagNumber(3)
  void clearOnClash() => $_clearField(3);
}

class CancelSend extends $pb.GeneratedMessage {
  factory CancelSend({
    $core.String? id,
  }) {
    final result = CancelSend._();
    if (id != null) result.id = id;
    return result;
  }

  CancelSend._();

  factory CancelSend.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CancelSend()..mergeFromBuffer(data, registry);
  factory CancelSend.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CancelSend()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CancelSend',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: CancelSend.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CancelSend clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CancelSend copyWith(void Function(CancelSend) updates) =>
      super.copyWith((message) => updates(message as CancelSend)) as CancelSend;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CancelSend() / CancelSend.new instead')
  static CancelSend create() => CancelSend._();
  static $pb.GeneratedMessage $_createMessage() => CancelSend._();
  @$core.override
  CancelSend createEmptyInstance() => CancelSend._();
  @$core.pragma('dart2js:noInline')
  static CancelSend getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CancelSend>(CancelSend.$_createMessage);
  static CancelSend? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);
}

class SoundSaved extends $pb.GeneratedMessage {
  factory SoundSaved({
    $core.String? path,
    $core.bool? ok,
    $core.String? error,
  }) {
    final result = SoundSaved._();
    if (path != null) result.path = path;
    if (ok != null) result.ok = ok;
    if (error != null) result.error = error;
    return result;
  }

  SoundSaved._();

  factory SoundSaved.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundSaved()..mergeFromBuffer(data, registry);
  factory SoundSaved.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SoundSaved()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SoundSaved',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SoundSaved.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..aOB(2, _omitFieldNames ? '' : 'ok')
    ..aOS(3, _omitFieldNames ? '' : 'error')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundSaved clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SoundSaved copyWith(void Function(SoundSaved) updates) =>
      super.copyWith((message) => updates(message as SoundSaved)) as SoundSaved;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SoundSaved() / SoundSaved.new instead')
  static SoundSaved create() => SoundSaved._();
  static $pb.GeneratedMessage $_createMessage() => SoundSaved._();
  @$core.override
  SoundSaved createEmptyInstance() => SoundSaved._();
  @$core.pragma('dart2js:noInline')
  static SoundSaved getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SoundSaved>(SoundSaved.$_createMessage);
  static SoundSaved? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.bool get ok => $_getBF(1);
  @$pb.TagNumber(2)
  set ok($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOk() => $_has(1);
  @$pb.TagNumber(2)
  void clearOk() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get error => $_getSZ(2);
  @$pb.TagNumber(3)
  set error($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasError() => $_has(2);
  @$pb.TagNumber(3)
  void clearError() => $_clearField(3);
}

/// A file the send writes: its path on the Deluge and its size.
class SendProgress_File extends $pb.GeneratedMessage {
  factory SendProgress_File({
    $core.String? path,
    $fixnum.Int64? size,
  }) {
    final result = SendProgress_File._();
    if (path != null) result.path = path;
    if (size != null) result.size = size;
    return result;
  }

  SendProgress_File._();

  factory SendProgress_File.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendProgress_File()..mergeFromBuffer(data, registry);
  factory SendProgress_File.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendProgress_File()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendProgress.File',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SendProgress_File.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..a<$fixnum.Int64>(2, _omitFieldNames ? '' : 'size', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendProgress_File clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendProgress_File copyWith(void Function(SendProgress_File) updates) =>
      super.copyWith((message) => updates(message as SendProgress_File))
          as SendProgress_File;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SendProgress_File() / SendProgress_File.new instead')
  static SendProgress_File create() => SendProgress_File._();
  static $pb.GeneratedMessage $_createMessage() => SendProgress_File._();
  @$core.override
  SendProgress_File createEmptyInstance() => SendProgress_File._();
  @$core.pragma('dart2js:noInline')
  static SendProgress_File getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SendProgress_File>(
          SendProgress_File.$_createMessage);
  static SendProgress_File? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get size => $_getI64(1);
  @$pb.TagNumber(2)
  set size($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSize() => $_has(1);
  @$pb.TagNumber(2)
  void clearSize() => $_clearField(2);
}

class SendProgress extends $pb.GeneratedMessage {
  factory SendProgress({
    $core.String? id,
    $fixnum.Int64? doneBytes,
    $fixnum.Int64? totalBytes,
    $core.Iterable<SendProgress_File>? files,
    $core.int? current,
    $fixnum.Int64? fileDoneBytes,
    $core.Iterable<$core.String>? present,
  }) {
    final result = SendProgress._();
    if (id != null) result.id = id;
    if (doneBytes != null) result.doneBytes = doneBytes;
    if (totalBytes != null) result.totalBytes = totalBytes;
    if (files != null) result.files.addAll(files);
    if (current != null) result.current = current;
    if (fileDoneBytes != null) result.fileDoneBytes = fileDoneBytes;
    if (present != null) result.present.addAll(present);
    return result;
  }

  SendProgress._();

  factory SendProgress.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendProgress()..mergeFromBuffer(data, registry);
  factory SendProgress.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendProgress()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendProgress',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SendProgress.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..a<$fixnum.Int64>(
        2, _omitFieldNames ? '' : 'doneBytes', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..a<$fixnum.Int64>(
        3, _omitFieldNames ? '' : 'totalBytes', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..pPM<SendProgress_File>(4, _omitFieldNames ? '' : 'files',
        subBuilder: SendProgress_File.$_createMessage)
    ..aI(5, _omitFieldNames ? '' : 'current', fieldType: $pb.PbFieldType.OU3)
    ..a<$fixnum.Int64>(
        6, _omitFieldNames ? '' : 'fileDoneBytes', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..pPS(7, _omitFieldNames ? '' : 'present')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendProgress clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendProgress copyWith(void Function(SendProgress) updates) =>
      super.copyWith((message) => updates(message as SendProgress))
          as SendProgress;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SendProgress() / SendProgress.new instead')
  static SendProgress create() => SendProgress._();
  static $pb.GeneratedMessage $_createMessage() => SendProgress._();
  @$core.override
  SendProgress createEmptyInstance() => SendProgress._();
  @$core.pragma('dart2js:noInline')
  static SendProgress getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SendProgress>(
          SendProgress.$_createMessage);
  static SendProgress? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get doneBytes => $_getI64(1);
  @$pb.TagNumber(2)
  set doneBytes($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDoneBytes() => $_has(1);
  @$pb.TagNumber(2)
  void clearDoneBytes() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get totalBytes => $_getI64(2);
  @$pb.TagNumber(3)
  set totalBytes($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasTotalBytes() => $_has(2);
  @$pb.TagNumber(3)
  void clearTotalBytes() => $_clearField(3);

  /// What the send writes, in order (E55): the samples the Deluge lacks, then the preset, last (at the path it goes
  /// to, after Keep both). The same list in every SendProgress of a send.
  @$pb.TagNumber(4)
  $pb.PbList<SendProgress_File> get files => $_getList(3);

  @$pb.TagNumber(5)
  $core.int get current => $_getIZ(4);
  @$pb.TagNumber(5)
  set current($core.int value) => $_setUnsignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasCurrent() => $_has(4);
  @$pb.TagNumber(5)
  void clearCurrent() => $_clearField(5);

  @$pb.TagNumber(6)
  $fixnum.Int64 get fileDoneBytes => $_getI64(5);
  @$pb.TagNumber(6)
  set fileDoneBytes($fixnum.Int64 value) => $_setInt64(5, value);
  @$pb.TagNumber(6)
  $core.bool hasFileDoneBytes() => $_has(5);
  @$pb.TagNumber(6)
  void clearFileDoneBytes() => $_clearField(6);

  @$pb.TagNumber(7)
  $pb.PbList<$core.String> get present => $_getList(6);
}

class SendClash extends $pb.GeneratedMessage {
  factory SendClash({
    $core.String? id,
    $core.String? path,
  }) {
    final result = SendClash._();
    if (id != null) result.id = id;
    if (path != null) result.path = path;
    return result;
  }

  SendClash._();

  factory SendClash.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendClash()..mergeFromBuffer(data, registry);
  factory SendClash.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendClash()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendClash',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SendClash.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOS(2, _omitFieldNames ? '' : 'path')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendClash clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendClash copyWith(void Function(SendClash) updates) =>
      super.copyWith((message) => updates(message as SendClash)) as SendClash;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SendClash() / SendClash.new instead')
  static SendClash create() => SendClash._();
  static $pb.GeneratedMessage $_createMessage() => SendClash._();
  @$core.override
  SendClash createEmptyInstance() => SendClash._();
  @$core.pragma('dart2js:noInline')
  static SendClash getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SendClash>(SendClash.$_createMessage);
  static SendClash? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get path => $_getSZ(1);
  @$pb.TagNumber(2)
  set path($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPath() => $_has(1);
  @$pb.TagNumber(2)
  void clearPath() => $_clearField(2);
}

/// A sample the Deluge has at the same path with another size: a different file, never replaced. Nothing was sent.
class SendDone_SizeClash extends $pb.GeneratedMessage {
  factory SendDone_SizeClash({
    $core.String? path,
    $fixnum.Int64? size,
    $fixnum.Int64? delugeSize,
  }) {
    final result = SendDone_SizeClash._();
    if (path != null) result.path = path;
    if (size != null) result.size = size;
    if (delugeSize != null) result.delugeSize = delugeSize;
    return result;
  }

  SendDone_SizeClash._();

  factory SendDone_SizeClash.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendDone_SizeClash()..mergeFromBuffer(data, registry);
  factory SendDone_SizeClash.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendDone_SizeClash()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendDone.SizeClash',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SendDone_SizeClash.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..a<$fixnum.Int64>(2, _omitFieldNames ? '' : 'size', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..a<$fixnum.Int64>(
        3, _omitFieldNames ? '' : 'delugeSize', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendDone_SizeClash clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendDone_SizeClash copyWith(void Function(SendDone_SizeClash) updates) =>
      super.copyWith((message) => updates(message as SendDone_SizeClash))
          as SendDone_SizeClash;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SendDone_SizeClash() / SendDone_SizeClash.new instead')
  static SendDone_SizeClash create() => SendDone_SizeClash._();
  static $pb.GeneratedMessage $_createMessage() => SendDone_SizeClash._();
  @$core.override
  SendDone_SizeClash createEmptyInstance() => SendDone_SizeClash._();
  @$core.pragma('dart2js:noInline')
  static SendDone_SizeClash getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SendDone_SizeClash>(
          SendDone_SizeClash.$_createMessage);
  static SendDone_SizeClash? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get size => $_getI64(1);
  @$pb.TagNumber(2)
  set size($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSize() => $_has(1);
  @$pb.TagNumber(2)
  void clearSize() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get delugeSize => $_getI64(2);
  @$pb.TagNumber(3)
  set delugeSize($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDelugeSize() => $_has(2);
  @$pb.TagNumber(3)
  void clearDelugeSize() => $_clearField(3);
}

class SendDone extends $pb.GeneratedMessage {
  factory SendDone({
    $core.String? id,
    $core.bool? ok,
    $core.String? error,
    $core.String? delugePath,
    $core.Iterable<$core.String>? sent,
    $core.Iterable<$core.String>? present,
    $core.Iterable<SendDone_SizeClash>? sizeClashes,
    $core.Iterable<$core.String>? missing,
    $fixnum.Int64? bytesSent,
  }) {
    final result = SendDone._();
    if (id != null) result.id = id;
    if (ok != null) result.ok = ok;
    if (error != null) result.error = error;
    if (delugePath != null) result.delugePath = delugePath;
    if (sent != null) result.sent.addAll(sent);
    if (present != null) result.present.addAll(present);
    if (sizeClashes != null) result.sizeClashes.addAll(sizeClashes);
    if (missing != null) result.missing.addAll(missing);
    if (bytesSent != null) result.bytesSent = bytesSent;
    return result;
  }

  SendDone._();

  factory SendDone.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendDone()..mergeFromBuffer(data, registry);
  factory SendDone.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendDone()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendDone',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: SendDone.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOB(2, _omitFieldNames ? '' : 'ok')
    ..aOS(3, _omitFieldNames ? '' : 'error')
    ..aOS(4, _omitFieldNames ? '' : 'delugePath')
    ..pPS(5, _omitFieldNames ? '' : 'sent')
    ..pPS(6, _omitFieldNames ? '' : 'present')
    ..pPM<SendDone_SizeClash>(7, _omitFieldNames ? '' : 'sizeClashes',
        subBuilder: SendDone_SizeClash.$_createMessage)
    ..pPS(8, _omitFieldNames ? '' : 'missing')
    ..a<$fixnum.Int64>(
        9, _omitFieldNames ? '' : 'bytesSent', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendDone clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendDone copyWith(void Function(SendDone) updates) =>
      super.copyWith((message) => updates(message as SendDone)) as SendDone;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SendDone() / SendDone.new instead')
  static SendDone create() => SendDone._();
  static $pb.GeneratedMessage $_createMessage() => SendDone._();
  @$core.override
  SendDone createEmptyInstance() => SendDone._();
  @$core.pragma('dart2js:noInline')
  static SendDone getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SendDone>(SendDone.$_createMessage);
  static SendDone? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.bool get ok => $_getBF(1);
  @$pb.TagNumber(2)
  set ok($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOk() => $_has(1);
  @$pb.TagNumber(2)
  void clearOk() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get error => $_getSZ(2);
  @$pb.TagNumber(3)
  set error($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasError() => $_has(2);
  @$pb.TagNumber(3)
  void clearError() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get delugePath => $_getSZ(3);
  @$pb.TagNumber(4)
  set delugePath($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasDelugePath() => $_has(3);
  @$pb.TagNumber(4)
  void clearDelugePath() => $_clearField(4);

  /// A send with samples (E55, spec-v2 §13.5). The files now whole on the Deluge, in the order sent; the preset last,
  /// only when ok. After a cancel or a failure, the samples that stay there.
  @$pb.TagNumber(5)
  $pb.PbList<$core.String> get sent => $_getList(4);

  @$pb.TagNumber(6)
  $pb.PbList<$core.String> get present => $_getList(5);

  @$pb.TagNumber(7)
  $pb.PbList<SendDone_SizeClash> get sizeClashes => $_getList(6);

  @$pb.TagNumber(8)
  $pb.PbList<$core.String> get missing => $_getList(7);

  @$pb.TagNumber(9)
  $fixnum.Int64 get bytesSent => $_getI64(8);
  @$pb.TagNumber(9)
  set bytesSent($fixnum.Int64 value) => $_setInt64(8, value);
  @$pb.TagNumber(9)
  $core.bool hasBytesSent() => $_has(8);
  @$pb.TagNumber(9)
  void clearBytesSent() => $_clearField(9);
}

class Roll extends $pb.GeneratedMessage {
  factory Roll({
    $core.String? id,
    $core.String? templateId,
    $core.int? rollNumber,
    $core.String? area,
  }) {
    final result = Roll._();
    if (id != null) result.id = id;
    if (templateId != null) result.templateId = templateId;
    if (rollNumber != null) result.rollNumber = rollNumber;
    if (area != null) result.area = area;
    return result;
  }

  Roll._();

  factory Roll.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Roll()..mergeFromBuffer(data, registry);
  factory Roll.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Roll()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Roll',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Roll.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOS(2, _omitFieldNames ? '' : 'templateId')
    ..aI(3, _omitFieldNames ? '' : 'rollNumber', fieldType: $pb.PbFieldType.OU3)
    ..aOS(4, _omitFieldNames ? '' : 'area')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Roll clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Roll copyWith(void Function(Roll) updates) =>
      super.copyWith((message) => updates(message as Roll)) as Roll;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Roll() / Roll.new instead')
  static Roll create() => Roll._();
  static $pb.GeneratedMessage $_createMessage() => Roll._();
  @$core.override
  Roll createEmptyInstance() => Roll._();
  @$core.pragma('dart2js:noInline')
  static Roll getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Roll>(Roll.$_createMessage);
  static Roll? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  /// Named template_id rather than template so C++ does not clash with the `template` keyword.
  @$pb.TagNumber(2)
  $core.String get templateId => $_getSZ(1);
  @$pb.TagNumber(2)
  set templateId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTemplateId() => $_has(1);
  @$pb.TagNumber(2)
  void clearTemplateId() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get rollNumber => $_getIZ(2);
  @$pb.TagNumber(3)
  set rollNumber($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasRollNumber() => $_has(2);
  @$pb.TagNumber(3)
  void clearRollNumber() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get area => $_getSZ(3);
  @$pb.TagNumber(4)
  set area($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasArea() => $_has(3);
  @$pb.TagNumber(4)
  void clearArea() => $_clearField(4);
}

class TemplateInfo extends $pb.GeneratedMessage {
  factory TemplateInfo({
    $core.String? id,
    $core.String? name,
    $core.Iterable<$core.String>? areas,
  }) {
    final result = TemplateInfo._();
    if (id != null) result.id = id;
    if (name != null) result.name = name;
    if (areas != null) result.areas.addAll(areas);
    return result;
  }

  TemplateInfo._();

  factory TemplateInfo.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TemplateInfo()..mergeFromBuffer(data, registry);
  factory TemplateInfo.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TemplateInfo()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'TemplateInfo',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: TemplateInfo.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..pPS(3, _omitFieldNames ? '' : 'areas')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TemplateInfo clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TemplateInfo copyWith(void Function(TemplateInfo) updates) =>
      super.copyWith((message) => updates(message as TemplateInfo))
          as TemplateInfo;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use TemplateInfo() / TemplateInfo.new instead')
  static TemplateInfo create() => TemplateInfo._();
  static $pb.GeneratedMessage $_createMessage() => TemplateInfo._();
  @$core.override
  TemplateInfo createEmptyInstance() => TemplateInfo._();
  @$core.pragma('dart2js:noInline')
  static TemplateInfo getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<TemplateInfo>(
          TemplateInfo.$_createMessage);
  static TemplateInfo? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);

  @$pb.TagNumber(3)
  $pb.PbList<$core.String> get areas => $_getList(2);
}

class Templates extends $pb.GeneratedMessage {
  factory Templates({
    $core.Iterable<TemplateInfo>? templates,
  }) {
    final result = Templates._();
    if (templates != null) result.templates.addAll(templates);
    return result;
  }

  Templates._();

  factory Templates.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Templates()..mergeFromBuffer(data, registry);
  factory Templates.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Templates()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Templates',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: Templates.$_createMessage)
    ..pPM<TemplateInfo>(1, _omitFieldNames ? '' : 'templates',
        subBuilder: TemplateInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Templates clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Templates copyWith(void Function(Templates) updates) =>
      super.copyWith((message) => updates(message as Templates)) as Templates;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Templates() / Templates.new instead')
  static Templates create() => Templates._();
  static $pb.GeneratedMessage $_createMessage() => Templates._();
  @$core.override
  Templates createEmptyInstance() => Templates._();
  @$core.pragma('dart2js:noInline')
  static Templates getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Templates>(Templates.$_createMessage);
  static Templates? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<TemplateInfo> get templates => $_getList(0);
}

class RollMetrics extends $pb.GeneratedMessage {
  factory RollMetrics({
    $core.double? peakDbfs,
    $core.double? rmsDbfs,
    $core.double? minNoteRmsDbfs,
    $core.double? tailRmsDbfs,
  }) {
    final result = RollMetrics._();
    if (peakDbfs != null) result.peakDbfs = peakDbfs;
    if (rmsDbfs != null) result.rmsDbfs = rmsDbfs;
    if (minNoteRmsDbfs != null) result.minNoteRmsDbfs = minNoteRmsDbfs;
    if (tailRmsDbfs != null) result.tailRmsDbfs = tailRmsDbfs;
    return result;
  }

  RollMetrics._();

  factory RollMetrics.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RollMetrics()..mergeFromBuffer(data, registry);
  factory RollMetrics.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RollMetrics()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RollMetrics',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: RollMetrics.$_createMessage)
    ..aD(1, _omitFieldNames ? '' : 'peakDbfs')
    ..aD(2, _omitFieldNames ? '' : 'rmsDbfs')
    ..aD(3, _omitFieldNames ? '' : 'minNoteRmsDbfs')
    ..aD(4, _omitFieldNames ? '' : 'tailRmsDbfs')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RollMetrics clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RollMetrics copyWith(void Function(RollMetrics) updates) =>
      super.copyWith((message) => updates(message as RollMetrics))
          as RollMetrics;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RollMetrics() / RollMetrics.new instead')
  static RollMetrics create() => RollMetrics._();
  static $pb.GeneratedMessage $_createMessage() => RollMetrics._();
  @$core.override
  RollMetrics createEmptyInstance() => RollMetrics._();
  @$core.pragma('dart2js:noInline')
  static RollMetrics getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<RollMetrics>(
          RollMetrics.$_createMessage);
  static RollMetrics? _defaultInstance;

  @$pb.TagNumber(1)
  $core.double get peakDbfs => $_getN(0);
  @$pb.TagNumber(1)
  set peakDbfs($core.double value) => $_setDouble(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPeakDbfs() => $_has(0);
  @$pb.TagNumber(1)
  void clearPeakDbfs() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.double get rmsDbfs => $_getN(1);
  @$pb.TagNumber(2)
  set rmsDbfs($core.double value) => $_setDouble(1, value);
  @$pb.TagNumber(2)
  $core.bool hasRmsDbfs() => $_has(1);
  @$pb.TagNumber(2)
  void clearRmsDbfs() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.double get minNoteRmsDbfs => $_getN(2);
  @$pb.TagNumber(3)
  set minNoteRmsDbfs($core.double value) => $_setDouble(2, value);
  @$pb.TagNumber(3)
  $core.bool hasMinNoteRmsDbfs() => $_has(2);
  @$pb.TagNumber(3)
  void clearMinNoteRmsDbfs() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.double get tailRmsDbfs => $_getN(3);
  @$pb.TagNumber(4)
  set tailRmsDbfs($core.double value) => $_setDouble(3, value);
  @$pb.TagNumber(4)
  $core.bool hasTailRmsDbfs() => $_has(3);
  @$pb.TagNumber(4)
  void clearTailRmsDbfs() => $_clearField(4);
}

class RollDone extends $pb.GeneratedMessage {
  factory RollDone({
    $core.String? id,
    $core.String? templateId,
    $core.int? rollNumber,
    $core.String? xml,
    Edit? areaEdit,
    $core.int? draws,
    RollMetrics? metrics,
  }) {
    final result = RollDone._();
    if (id != null) result.id = id;
    if (templateId != null) result.templateId = templateId;
    if (rollNumber != null) result.rollNumber = rollNumber;
    if (xml != null) result.xml = xml;
    if (areaEdit != null) result.areaEdit = areaEdit;
    if (draws != null) result.draws = draws;
    if (metrics != null) result.metrics = metrics;
    return result;
  }

  RollDone._();

  factory RollDone.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RollDone()..mergeFromBuffer(data, registry);
  factory RollDone.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RollDone()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RollDone',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: RollDone.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOS(2, _omitFieldNames ? '' : 'templateId')
    ..aI(3, _omitFieldNames ? '' : 'rollNumber', fieldType: $pb.PbFieldType.OU3)
    ..aOS(4, _omitFieldNames ? '' : 'xml')
    ..aOM<Edit>(5, _omitFieldNames ? '' : 'areaEdit',
        subBuilder: Edit.$_createMessage)
    ..aI(6, _omitFieldNames ? '' : 'draws', fieldType: $pb.PbFieldType.OU3)
    ..aOM<RollMetrics>(7, _omitFieldNames ? '' : 'metrics',
        subBuilder: RollMetrics.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RollDone clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RollDone copyWith(void Function(RollDone) updates) =>
      super.copyWith((message) => updates(message as RollDone)) as RollDone;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RollDone() / RollDone.new instead')
  static RollDone create() => RollDone._();
  static $pb.GeneratedMessage $_createMessage() => RollDone._();
  @$core.override
  RollDone createEmptyInstance() => RollDone._();
  @$core.pragma('dart2js:noInline')
  static RollDone getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RollDone>(RollDone.$_createMessage);
  static RollDone? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get templateId => $_getSZ(1);
  @$pb.TagNumber(2)
  set templateId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTemplateId() => $_has(1);
  @$pb.TagNumber(2)
  void clearTemplateId() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get rollNumber => $_getIZ(2);
  @$pb.TagNumber(3)
  set rollNumber($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasRollNumber() => $_has(2);
  @$pb.TagNumber(3)
  void clearRollNumber() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get xml => $_getSZ(3);
  @$pb.TagNumber(4)
  set xml($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasXml() => $_has(3);
  @$pb.TagNumber(4)
  void clearXml() => $_clearField(4);

  @$pb.TagNumber(5)
  Edit get areaEdit => $_getN(4);
  @$pb.TagNumber(5)
  set areaEdit(Edit value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasAreaEdit() => $_has(4);
  @$pb.TagNumber(5)
  void clearAreaEdit() => $_clearField(5);
  @$pb.TagNumber(5)
  Edit ensureAreaEdit() => $_ensure(4);

  @$pb.TagNumber(6)
  $core.int get draws => $_getIZ(5);
  @$pb.TagNumber(6)
  set draws($core.int value) => $_setUnsignedInt32(5, value);
  @$pb.TagNumber(6)
  $core.bool hasDraws() => $_has(5);
  @$pb.TagNumber(6)
  void clearDraws() => $_clearField(6);

  @$pb.TagNumber(7)
  RollMetrics get metrics => $_getN(6);
  @$pb.TagNumber(7)
  set metrics(RollMetrics value) => $_setField(7, value);
  @$pb.TagNumber(7)
  $core.bool hasMetrics() => $_has(6);
  @$pb.TagNumber(7)
  void clearMetrics() => $_clearField(7);
  @$pb.TagNumber(7)
  RollMetrics ensureMetrics() => $_ensure(6);
}

class RollFailed extends $pb.GeneratedMessage {
  factory RollFailed({
    $core.String? id,
    $core.String? error,
    $core.String? freezeCode,
  }) {
    final result = RollFailed._();
    if (id != null) result.id = id;
    if (error != null) result.error = error;
    if (freezeCode != null) result.freezeCode = freezeCode;
    return result;
  }

  RollFailed._();

  factory RollFailed.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RollFailed()..mergeFromBuffer(data, registry);
  factory RollFailed.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RollFailed()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RollFailed',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'deluge.engine.proto'),
      createEmptyInstance: RollFailed.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOS(2, _omitFieldNames ? '' : 'error')
    ..aOS(3, _omitFieldNames ? '' : 'freezeCode')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RollFailed clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RollFailed copyWith(void Function(RollFailed) updates) =>
      super.copyWith((message) => updates(message as RollFailed)) as RollFailed;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RollFailed() / RollFailed.new instead')
  static RollFailed create() => RollFailed._();
  static $pb.GeneratedMessage $_createMessage() => RollFailed._();
  @$core.override
  RollFailed createEmptyInstance() => RollFailed._();
  @$core.pragma('dart2js:noInline')
  static RollFailed getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RollFailed>(RollFailed.$_createMessage);
  static RollFailed? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get error => $_getSZ(1);
  @$pb.TagNumber(2)
  set error($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasError() => $_has(1);
  @$pb.TagNumber(2)
  void clearError() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get freezeCode => $_getSZ(2);
  @$pb.TagNumber(3)
  set freezeCode($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasFreezeCode() => $_has(2);
  @$pb.TagNumber(3)
  void clearFreezeCode() => $_clearField(3);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
