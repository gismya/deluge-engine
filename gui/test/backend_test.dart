import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:deluge_engine_gui/backend/backend.dart';
import 'package:deluge_engine_gui/backend/engine_backend.dart';
import 'package:deluge_engine_gui/backend/fake_backend.dart';
import 'package:deluge_engine_gui/backend/framing.dart';
import 'package:deluge_engine_gui/backend/restart_policy.dart';
import 'package:deluge_engine_gui/proto/engine.pb.dart' as pb;
import 'package:fixnum/fixnum.dart' show Int64;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A real Unix domain socket server speaking the 4-byte LE protobuf framing,
/// used to test [EngineBackend] end-to-end without spawning the C++ binary.
class _FakeUnixEngineServer {
  _FakeUnixEngineServer(this.socketPath, this._onClient);

  final String socketPath;
  final Future<void> Function(Socket client, Stream<pb.ToEngine> incoming)
  _onClient;

  ServerSocket? _server;
  final List<Socket> _clients = [];
  int connectionCount = 0;

  Future<void> start() async {
    final f = File(socketPath);
    if (f.existsSync()) f.deleteSync();
    _server = await ServerSocket.bind(
      InternetAddress(socketPath, type: InternetAddressType.unix),
      0,
    );
    _server!.listen((socket) {
      connectionCount++;
      _clients.add(socket);
      final decoder = FrameDecoder();
      final controller = StreamController<pb.ToEngine>();
      socket.listen(
        (chunk) {
          for (final payload in decoder.addChunk(chunk)) {
            controller.add(pb.ToEngine.fromBuffer(payload));
          }
        },
        onError: controller.addError,
        onDone: controller.close,
      );
      unawaited(_onClient(socket, controller.stream));
    });
  }

  static void send(Socket socket, pb.FromEngine msg) {
    socket.add(encodeFrame(msg));
  }

  Future<void> close() async {
    for (final c in _clients) {
      try {
        c.destroy();
      } catch (_) {}
    }
    _clients.clear();
    await _server?.close();
    final f = File(socketPath);
    if (f.existsSync()) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
  }
}

void main() {
  group('FrameDecoder & encodeFrame', () {
    test('round-trips a ToEngine frame with 4-byte little-endian length', () {
      final msg = pb.ToEngine(setCard: pb.SetCard(folder: '/tmp/my-card'));
      final encoded = encodeFrame(msg);
      final expectedPayload = msg.writeToBuffer();
      final bd = ByteData.sublistView(encoded, 0, 4);
      expect(bd.getUint32(0, Endian.little), expectedPayload.length);
      expect(encoded.sublist(4), expectedPayload);

      final decoder = FrameDecoder();
      final frames = decoder.addChunk(encoded);
      expect(frames, hasLength(1));
      final decoded = pb.ToEngine.fromBuffer(frames.single);
      expect(decoded.whichKind(), pb.ToEngine_Kind.setCard);
      expect(decoded.setCard.folder, '/tmp/my-card');
    });

    test('handles 1-byte chunks and multiple frames in a single chunk', () {
      final m1 = pb.FromEngine(
        hello: pb.Hello(
          protocolVersion: pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value,
          engineVersion: '1.0.0',
        ),
      );
      final m2 = pb.FromEngine(
        heartbeat: pb.Heartbeat(voices: 7, cpuLoad: 0.25),
      );
      final combined = Uint8List.fromList([
        ...encodeFrame(m1),
        ...encodeFrame(m2),
      ]);

      // Feed byte by byte
      final byteDecoder = FrameDecoder();
      final byteOut = <Uint8List>[];
      for (final b in combined) {
        byteOut.addAll(byteDecoder.addChunk(Uint8List.fromList([b])));
      }
      expect(byteOut, hasLength(2));
      expect(pb.FromEngine.fromBuffer(byteOut[0]).hello.engineVersion, '1.0.0');
      expect(pb.FromEngine.fromBuffer(byteOut[1]).heartbeat.voices, 7);

      // Feed all at once
      final bulkDecoder = FrameDecoder();
      final bulkOut = bulkDecoder.addChunk(combined);
      expect(bulkOut, hasLength(2));
    });

    test('rejects frames larger than 16 MiB', () {
      final header = Uint8List(4);
      ByteData.sublistView(header)
          .setUint32(0, kMaxFrameBytes + 1, Endian.little);
      final decoder = FrameDecoder();
      expect(() => decoder.addChunk(header), throwsA(isA<FramingException>()));
    });
  });

  group('RestartPolicy', () {
    test(
      'allows auto-restart on first two failures and stops on third in 60s',
      () {
        var now = DateTime(2026, 1, 1, 12, 0, 0);
        final policy = RestartPolicy(
          maxFailuresInWindow: 3,
          window: const Duration(minutes: 1),
          now: () => now,
        );

        expect(policy.recordFailureAndShouldRestart(), isTrue);
        expect(policy.recentFailureCount, 1);

        now = now.add(const Duration(seconds: 10));
        expect(policy.recordFailureAndShouldRestart(), isTrue);
        expect(policy.recentFailureCount, 2);

        now = now.add(const Duration(seconds: 10));
        expect(policy.recordFailureAndShouldRestart(), isFalse);
        expect(policy.recentFailureCount, 3);

        // After 61 seconds from the first failure, old entries expire.
        now = DateTime(2026, 1, 1, 12, 1, 15);
        expect(policy.recordFailureAndShouldRestart(), isTrue);

        // Manual reset clears the window.
        policy.reset();
        expect(policy.recentFailureCount, 0);
      },
    );
  });

  group('EngineBackend over Unix domain socket', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory('/tmp').createTempSync('de_gui_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('concurrent sends all arrive, in order, with no StreamSink error', () async {
      // Switching sounds fires several sends without awaiting each one; a send
      // while the previous flush was pending threw 'StreamSink is bound to a
      // stream'.
      final sockPath = p.join(tempDir.path, 'e.sock');
      final received = <String>[];
      final server = _FakeUnixEngineServer(sockPath, (client, incoming) async {
        _FakeUnixEngineServer.send(
          client,
          pb.FromEngine(
            hello: pb.Hello(
              protocolVersion:
                  pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value,
              engineVersion: 'test-1.0',
              capabilities: ['setups'],
            ),
          ),
        );
        await for (final msg in incoming) {
          if (msg.whichKind() == pb.ToEngine_Kind.setCard) {
            received.add(msg.setCard.folder);
          }
        }
      });
      await server.start();
      addTearDown(server.close);

      final backend = EngineBackend(
        audioBackend: 'null',
        socketPathOverride: sockPath,
        spawnProcess: false,
        heartbeatTimeout: const Duration(seconds: 5),
      );
      addTearDown(backend.dispose);
      await backend.start();

      // A big frame first, so its flush is still pending when the rest come.
      final big = 'x' * (1 << 20);
      final sends = [
        backend.send(pb.ToEngine(setCard: pb.SetCard(folder: big))),
        for (var i = 0; i < 50; i++)
          backend.send(pb.ToEngine(setCard: pb.SetCard(folder: '/c/$i'))),
      ];
      await Future.wait(sends);
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (received.length < 51 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(received.length, 51);
      expect(received.first, big);
      expect(received.skip(1), [for (var i = 0; i < 50; i++) '/c/$i']);
      await backend.shutdown();
    });

    test(
      'createSocketPath always returns a Unix socket path under 100 bytes',
      () {
        final (sockPath, dir) = EngineBackend.createSocketPath();
        addTearDown(() {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });
        expect(sockPath.length, lessThan(kMaxUnixSocketPathBytes));
      },
    );

    test(
      'handshakes Hello, exchanges framed messages, and shuts down cleanly',
      () async {
        final sockPath = p.join(tempDir.path, 'e.sock');
        final received = <pb.ToEngine>[];
        final gotShutdown = Completer<void>();

        final server = _FakeUnixEngineServer(sockPath, (
          client,
          incoming,
        ) async {
          _FakeUnixEngineServer.send(
            client,
            pb.FromEngine(
              hello: pb.Hello(
                protocolVersion:
                    pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value,
                engineVersion: 'test-1.0',
                firmwareCommit: 'abc1234',
                capabilities: ['setups', 'pieces', 'render'],
              ),
            ),
          );
          _FakeUnixEngineServer.send(
            client,
            pb.FromEngine(heartbeat: pb.Heartbeat(voices: 4, cpuLoad: 0.12)),
          );
          await for (final msg in incoming) {
            received.add(msg);
            if (msg.whichKind() == pb.ToEngine_Kind.setCard) {
              _FakeUnixEngineServer.send(
                client,
                pb.FromEngine(cardStatus: pb.CardStatus(ready: pb.CardReady())),
              );
            } else if (msg.whichKind() == pb.ToEngine_Kind.shutdown) {
              if (!gotShutdown.isCompleted) gotShutdown.complete();
              await client.close();
            }
          }
        });
        await server.start();
        addTearDown(server.close);

        final backend = EngineBackend(
          audioBackend: 'null',
          socketPathOverride: sockPath,
          spawnProcess: false,
          heartbeatTimeout: const Duration(seconds: 5),
        );
        addTearDown(backend.dispose);

        final events = <pb.FromEngine>[];
        final sub = backend.events.listen(events.add);
        addTearDown(sub.cancel);

        // Calling start() twice concurrently must open only one session.
        await Future.wait([backend.start(), backend.start()]);
        expect(server.connectionCount, 1);
        expect(backend.status, BackendStatus.running);
        expect(backend.hello?.engineVersion, 'test-1.0');
        expect(backend.hasCapability('pieces'), isTrue);
        expect(backend.hasCapability('play_live'), isFalse);
        // Hello must be emitted strictly before any following frame in the same chunk.
        expect(events, isNotEmpty);
        expect(events.first.whichKind(), pb.FromEngine_Kind.hello);

        await backend.send(
          pb.ToEngine(setCard: pb.SetCard(folder: '/cards/a')),
        );

        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          received.any(
            (m) =>
                m.whichKind() == pb.ToEngine_Kind.setCard &&
                m.setCard.folder == '/cards/a',
          ),
          isTrue,
        );
        expect(
          events.any(
            (e) =>
                e.whichKind() == pb.FromEngine_Kind.cardStatus &&
                e.cardStatus.whichState() == pb.CardStatus_State.ready,
          ),
          isTrue,
        );

        await backend.shutdown();
        await gotShutdown.future.timeout(const Duration(seconds: 2));
        expect(backend.status, BackendStatus.stopped);
      },
    );

    test('fails with versionMismatch without emitting trailing frames and does not restart', () async {
      final sockPath = p.join(tempDir.path, 'mismatch.sock');
      final server = _FakeUnixEngineServer(sockPath, (client, incoming) async {
        // Send mismatched Hello + Heartbeat in a single coalesced write, then
        // immediately close the socket to verify onDone doesn't auto-restart.
        final coalesced = Uint8List.fromList([
          ...encodeFrame(
            pb.FromEngine(
              hello: pb.Hello(protocolVersion: 99, engineVersion: 'future-99'),
            ),
          ),
          ...encodeFrame(pb.FromEngine(heartbeat: pb.Heartbeat(voices: 3))),
        ]);
        client.add(coalesced);
        await client.flush();
        await client.close();
      });
      await server.start();
      addTearDown(server.close);

      final backend = EngineBackend(
        audioBackend: 'null',
        socketPathOverride: sockPath,
        spawnProcess: false,
        heartbeatTimeout: const Duration(seconds: 5),
        restartDelay: const Duration(milliseconds: 10),
      );
      addTearDown(backend.dispose);

      final events = <pb.FromEngine>[];
      final sub = backend.events.listen(events.add);
      addTearDown(sub.cancel);

      await backend.start();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(backend.status, BackendStatus.versionMismatch);
      expect(backend.versionMismatchMessage, contains('99'));
      expect(server.connectionCount, 1);
      expect(events, isEmpty);
    });

    test('non-Hello first frame followed by immediate close fails without restarting', () async {
      final sockPath = p.join(tempDir.path, 'bad_handshake.sock');
      final server = _FakeUnixEngineServer(sockPath, (client, _) async {
        _FakeUnixEngineServer.send(
          client,
          pb.FromEngine(heartbeat: pb.Heartbeat(voices: 1)),
        );
        await client.flush();
        await client.close();
      });
      await server.start();
      addTearDown(server.close);

      final backend = EngineBackend(
        audioBackend: 'null',
        socketPathOverride: sockPath,
        spawnProcess: false,
        heartbeatTimeout: const Duration(seconds: 5),
        restartDelay: const Duration(milliseconds: 10),
      );
      addTearDown(backend.dispose);

      await backend.start();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(backend.status, BackendStatus.error);
      expect(backend.errorMessage, contains('Expected Hello'));
      expect(server.connectionCount, 1);
    });

    test(
      'sync listener disposing on restarting does not spawn replacement',
      () async {
        final sockPath = p.join(tempDir.path, 'sync_dispose.sock');
        final clients = <Socket>[];
        final server = _FakeUnixEngineServer(sockPath, (
          client,
          incoming,
        ) async {
          clients.add(client);
          _FakeUnixEngineServer.send(
            client,
            pb.FromEngine(
              hello: pb.Hello(
                protocolVersion:
                    pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value,
                engineVersion: 'test-1.0',
              ),
            ),
          );
          await incoming.drain<void>();
        });
        await server.start();
        addTearDown(server.close);

        final backend = EngineBackend(
          audioBackend: 'null',
          socketPathOverride: sockPath,
          spawnProcess: false,
          heartbeatTimeout: const Duration(seconds: 10),
          // Long enough that a leaked restart timer is still pending below.
          restartDelay: const Duration(seconds: 10),
        );
        addTearDown(backend.dispose);

        final sub = backend.lifecycle.listen((event) {
          if (event.status == BackendStatus.restarting) {
            backend.dispose();
          }
        });
        addTearDown(sub.cancel);

        await backend.start();
        expect(server.connectionCount, 1);

        _FakeUnixEngineServer.send(
          clients.last,
          pb.FromEngine(
            freeze_9: pb.Freeze(code: 'E380', message: 'boom'),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(backend.status, isNot(BackendStatus.running));
        expect(backend.hasPendingRestart, isFalse);
        expect(server.connectionCount, 1);
      },
    );

    test(
      'restarts on Freeze and stops after 3 freezes within a minute',
      () async {
        final sockPath = p.join(tempDir.path, 'freeze.sock');
        final clients = <Socket>[];
        final server = _FakeUnixEngineServer(sockPath, (
          client,
          incoming,
        ) async {
          clients.add(client);
          _FakeUnixEngineServer.send(
            client,
            pb.FromEngine(
              hello: pb.Hello(
                protocolVersion:
                    pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value,
                engineVersion: 'test-1.0',
              ),
            ),
          );
          // Keep connection open until server closes it or client disconnects.
          await incoming.drain<void>();
        });
        await server.start();
        addTearDown(server.close);

        final backend = EngineBackend(
          audioBackend: 'null',
          socketPathOverride: sockPath,
          spawnProcess: false,
          heartbeatTimeout: const Duration(seconds: 10),
          restartDelay: const Duration(milliseconds: 20),
        );
        addTearDown(backend.dispose);

        await backend.start();
        expect(backend.status, BackendStatus.running);
        expect(server.connectionCount, 1);

        // Freeze 1 -> auto-restarts -> connection 2
        _FakeUnixEngineServer.send(
          clients.last,
          pb.FromEngine(
            freeze_9: pb.Freeze(
              code: 'E380',
              message: 'boom 1',
              loaded: '000 Bass',
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(backend.status, BackendStatus.running);
        expect(server.connectionCount, 2);
        expect(backend.lastFreeze?.code, 'E380');

        // Freeze 2 -> auto-restarts -> connection 3
        _FakeUnixEngineServer.send(
          clients.last,
          pb.FromEngine(
            freeze_9: pb.Freeze(
              code: 'E381',
              message: 'boom 2',
              loaded: '001 Sync',
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(backend.status, BackendStatus.running);
        expect(server.connectionCount, 3);

        // Freeze 3 within 1 minute -> stops restarting (crashed)
        _FakeUnixEngineServer.send(
          clients.last,
          pb.FromEngine(
            freeze_9: pb.Freeze(
              code: 'S002',
              message: 'boom 3',
              loaded: '003 Kit',
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(backend.status, BackendStatus.crashed);
        expect(backend.lastFreeze?.code, 'S002');
        expect(server.connectionCount, 3);

        // Manual restart clears the window and reconnects -> connection 4
        await backend.restart();
        expect(backend.status, BackendStatus.running);
        expect(server.connectionCount, 4);
      },
    );

    test('treats missed Heartbeat as HANG and restarts', () async {
      final sockPath = p.join(tempDir.path, 'hang.sock');
      final server = _FakeUnixEngineServer(sockPath, (client, incoming) async {
        _FakeUnixEngineServer.send(
          client,
          pb.FromEngine(
            hello: pb.Hello(
              protocolVersion:
                  pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value,
              engineVersion: 'test-1.0',
            ),
          ),
        );
        // Never sends a Heartbeat -> triggers HANG after heartbeatTimeout
        await incoming.drain<void>();
      });
      await server.start();
      addTearDown(server.close);

      final backend = EngineBackend(
        audioBackend: 'null',
        socketPathOverride: sockPath,
        spawnProcess: false,
        heartbeatTimeout: const Duration(milliseconds: 80),
        restartDelay: const Duration(milliseconds: 20),
      );
      addTearDown(backend.dispose);

      await backend.start();
      expect(backend.status, BackendStatus.running);
      await Future<void>.delayed(const Duration(milliseconds: 180));
      expect(backend.lastFreeze?.code, 'HANG');
      expect(server.connectionCount, greaterThanOrEqualTo(2));
    });

    test('fails promptly when spawned binary exits before accepting', () async {
      final backend = EngineBackend(
        executablePath: '/usr/bin/false',
        audioBackend: 'null',
        connectTimeout: const Duration(seconds: 5),
      );
      addTearDown(backend.dispose);

      final sw = Stopwatch()..start();
      await backend.start();
      sw.stop();

      expect(backend.status, BackendStatus.error);
      expect(backend.errorMessage, contains('exited early'));
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });

    test('escalates SIGTERM to SIGKILL on HANG/dispose with no orphan child', () async {
      // Executable script that installs trap "" TERM, signals readiness on stderr,
      // and never binds the socket.
      final script = File(p.join(tempDir.path, 'ignore_term.sh'));
      script.writeAsStringSync(
        '#!/bin/sh\ntrap "" TERM\necho READY >&2\nexec sleep 60\n',
      );
      Process.runSync('chmod', ['+x', script.path]);

      final backend = EngineBackend(
        executablePath: script.path,
        audioBackend: 'null',
        connectTimeout: const Duration(seconds: 5),
        killTermTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(backend.dispose);

      // Start connecting in the background; wait until trap "" TERM is active.
      final startFuture = backend.start();
      int? childPid;
      for (var i = 0; i < 100; i++) {
        if (backend.activeProcessPid != null &&
            backend.stderrTail.contains('READY')) {
          childPid = backend.activeProcessPid;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(childPid, isNotNull);

      await backend.dispose();
      await startFuture;

      // Verify child PID no longer exists (`kill -0` returns non-zero).
      final alive = Process.runSync('kill', ['-0', '$childPid']).exitCode == 0;
      expect(alive, isFalse);
    });

    test('concurrent restart() calls leave no orphan SIGTERM-ignoring child', () async {
      final pidsLog = File(p.join(tempDir.path, 'restart_pids.log'));
      final script = File(p.join(tempDir.path, 'ignore_term_restart.sh'));
      script.writeAsStringSync(
        '#!/bin/sh\ntrap "" TERM\necho \$\$ >> "${pidsLog.path}"\necho READY >&2\nexec sleep 60\n',
      );
      Process.runSync('chmod', ['+x', script.path]);

      final backend = EngineBackend(
        executablePath: script.path,
        audioBackend: 'null',
        connectTimeout: const Duration(milliseconds: 1500),
        killTermTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(backend.dispose);

      final initialStart = backend.start();
      for (var i = 0; i < 100; i++) {
        if (backend.activeProcessPid != null &&
            backend.stderrTail.contains('READY')) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final firstPid = backend.activeProcessPid;
      expect(firstPid, isNotNull);

      // Issue two restarts back-to-back while the first child ignores SIGTERM.
      final r1 = backend.restart();
      final r2 = backend.restart();
      await Future.wait([initialStart, r1, r2]);
      await backend.dispose();

      final spawnedPids = pidsLog
          .readAsLinesSync()
          .map((l) => int.tryParse(l.trim()))
          .whereType<int>()
          .toList();
      expect(spawnedPids, hasLength(2));
      expect(spawnedPids, contains(firstPid));
      for (final pId in spawnedPids) {
        final alive = Process.runSync('kill', ['-0', '$pId']).exitCode == 0;
        expect(alive, isFalse, reason: 'PID $pId survived restart/dispose');
      }
    });

    test('restart() during shutdown() waits for teardown and keeps new session running', () async {
      final sockPath = p.join(tempDir.path, 'restart_during_shutdown.sock');
      final pidsLog = File(p.join(tempDir.path, 'shutdown_pids.log'));
      final prevAliveLog = File(p.join(tempDir.path, 'prev_alive.log'));
      final helloFrame = encodeFrame(
        pb.FromEngine(
          hello: pb.Hello(
            protocolVersion: pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value,
            engineVersion: 'shutdown-race-test',
          ),
        ),
      );
      final hexFrame = helloFrame
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();

      // Python child that ignores SIGTERM and ignores Shutdown frames so
      // shutdown() must wait for shutdownTimeout -> SIGTERM -> SIGKILL.
      final script = File(p.join(tempDir.path, 'slow_shutdown_engine.py'));
      script.writeAsStringSync('''#!/usr/bin/env python3
import os, signal, socket, sys, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
prev_pids = []
if os.path.exists("${pidsLog.path}"):
    with open("${pidsLog.path}", "r") as f:
        prev_pids = [int(l.strip()) for l in f if l.strip()]
for pid in prev_pids:
    alive = True
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        alive = False
    with open("${prevAliveLog.path}", "a") as f:
        f.write(f"{pid}:{alive}\\n")
with open("${pidsLog.path}", "a") as f:
    f.write(f"{os.getpid()}\\n")
sock_path = sys.argv[sys.argv.index("--socket") + 1]
if os.path.exists(sock_path):
    os.unlink(sock_path)
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(sock_path)
srv.listen(1)
conn, _ = srv.accept()
conn.sendall(bytes.fromhex("$hexFrame"))
while True:
    time.sleep(10)
''');
      Process.runSync('chmod', ['+x', script.path]);

      final backend = EngineBackend(
        executablePath: script.path,
        audioBackend: 'null',
        socketPathOverride: sockPath,
        heartbeatTimeout: const Duration(seconds: 10),
        shutdownTimeout: const Duration(milliseconds: 120),
        killTermTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(backend.dispose);

      await backend.start();
      expect(backend.status, BackendStatus.running);
      final firstPid = backend.activeProcessPid;
      expect(firstPid, isNotNull);

      // Begin shutdown() (blocked waiting on hung child), then call restart() mid-flight.
      final shutdownFuture = backend.shutdown();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final restartFuture = backend.restart();

      await Future.wait([shutdownFuture, restartFuture]);

      // shutdown() must not overwrite the restarted session back to stopped.
      expect(backend.status, BackendStatus.running);
      final secondPid = backend.activeProcessPid;
      expect(secondPid, isNotNull);
      expect(secondPid, isNot(firstPid));

      // Exactly two children spawned, and first PID was already dead before
      // the replacement spawned.
      final spawnedPids = pidsLog
          .readAsLinesSync()
          .map((l) => int.tryParse(l.trim()))
          .whereType<int>()
          .toList();
      expect(spawnedPids, hasLength(2));
      expect(prevAliveLog.readAsStringSync().trim(), '$firstPid:False');

      final firstAlive =
          Process.runSync('kill', ['-0', '$firstPid']).exitCode == 0;
      expect(firstAlive, isFalse);

      await backend.dispose();
      for (final pId in spawnedPids) {
        final alive = Process.runSync('kill', ['-0', '$pId']).exitCode == 0;
        expect(alive, isFalse, reason: 'PID $pId survived dispose');
      }
    });

    test(
      'escalates SIGTERM to SIGKILL on HANG for a connected hung child',
      () async {
        final sockPath = p.join(tempDir.path, 'hung_child.sock');
        final helloFrame = encodeFrame(
          pb.FromEngine(
            hello: pb.Hello(
              protocolVersion:
                  pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value,
              engineVersion: 'hung-test',
            ),
          ),
        );
        final hexFrame = helloFrame
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();

        // Python child that ignores SIGTERM, accepts on --socket, sends Hello,
        // and then hangs forever without sending Heartbeat.
        final script = File(p.join(tempDir.path, 'hung_engine.py'));
        script.writeAsStringSync('''#!/usr/bin/env python3
import os, signal, socket, sys, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
sock_path = sys.argv[sys.argv.index("--socket") + 1]
if os.path.exists(sock_path):
    os.unlink(sock_path)
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(sock_path)
srv.listen(1)
conn, _ = srv.accept()
conn.sendall(bytes.fromhex("$hexFrame"))
while True:
    time.sleep(10)
''');
        Process.runSync('chmod', ['+x', script.path]);

        final backend = EngineBackend(
          executablePath: script.path,
          audioBackend: 'null',
          socketPathOverride: sockPath,
          heartbeatTimeout: const Duration(milliseconds: 120),
          restartDelay: const Duration(milliseconds: 50),
          killTermTimeout: const Duration(milliseconds: 100),
        );
        addTearDown(backend.dispose);

        await backend.start();
        expect(backend.status, BackendStatus.running);
        final firstPid = backend.activeProcessPid;
        expect(firstPid, isNotNull);

        // Wait for HANG -> SIGTERM -> SIGKILL -> replacement child start.
        for (var i = 0; i < 40; i++) {
          if (backend.lastFreeze?.code == 'HANG' &&
              backend.activeProcessPid != null &&
              backend.activeProcessPid != firstPid) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }

        expect(backend.lastFreeze?.code, 'HANG');
        final secondPid = backend.activeProcessPid;
        expect(secondPid, isNotNull);
        expect(secondPid, isNot(firstPid));

        // The first hung process must have been SIGKILLed (no orphan).
        final firstAlive =
            Process.runSync('kill', ['-0', '$firstPid']).exitCode == 0;
        expect(firstAlive, isFalse);

        // Disposing kills the second hung process too.
        await backend.dispose();
        final secondAlive =
            Process.runSync('kill', ['-0', '$secondPid']).exitCode == 0;
        expect(secondAlive, isFalse);
      },
    );
  });

  group('FakeBackend', () {
    test(
      'provides catalog, genres, renders with peaks/sections/notes, and freeze',
      () async {
        final backend = FakeBackend(
          stepDelay: Duration.zero,
          restartDelay: Duration.zero,
        );
        addTearDown(backend.dispose);

        final events = <pb.FromEngine>[];
        final sub = backend.events.listen(events.add);
        addTearDown(sub.cancel);

        await backend.start();
        expect(backend.status, BackendStatus.running);
        expect(
          backend.hello?.protocolVersion,
          pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value,
        );

        await backend.send(
          pb.ToEngine(setCard: pb.SetCard(folder: '/fake/card')),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(
          events.any((e) => e.whichKind() == pb.FromEngine_Kind.catalog),
          isTrue,
        );
        expect(
          events.any((e) => e.whichKind() == pb.FromEngine_Kind.genres),
          isTrue,
        );

        final genresMsg = events
            .firstWhere((e) => e.whichKind() == pb.FromEngine_Kind.genres)
            .genres;
        expect(genresMsg.genres, isNotEmpty);

        await backend.send(
          pb.ToEngine(
            renderPiece: pb.RenderPiece(
              id: 'r1',
              lengthS: 60.0,
              wavPath: '/tmp/fake_r1.wav',
              recipe: pb.Recipe(genre: genresMsg.genres.first.id, seed: 12345),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final done = events
            .firstWhere((e) => e.whichKind() == pb.FromEngine_Kind.renderDone)
            .renderDone;
        expect(done.id, 'r1');
        expect(done.peaks.length, greaterThan(100));
        expect(done.sections, isNotEmpty);
        expect(done.notes, isNotEmpty);
        expect(done.peakVoices, greaterThan(0));

        // Deterministic peaks across renders of the same recipe.
        await backend.send(
          pb.ToEngine(
            renderPiece: pb.RenderPiece(
              id: 'r2',
              lengthS: 60.0,
              wavPath: '/tmp/fake_r2.wav',
              recipe: pb.Recipe(genre: genresMsg.genres.first.id, seed: 12345),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final done2 = events
            .lastWhere((e) => e.whichKind() == pb.FromEngine_Kind.renderDone)
            .renderDone;
        expect(done2.peaks.first.max, done.peaks.first.max);
        expect(done2.peaks.last.min, done.peaks.last.min);

        // PlayPiece without play_live capability returns ErrorReply.
        await backend.playPiece(
          pb.Recipe(genre: genresMsg.genres.first.id, seed: 1),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(
          events.any(
            (e) =>
                e.whichKind() == pb.FromEngine_Kind.error &&
                e.error.command == 'play_piece',
          ),
          isTrue,
        );

        // Audition of preset fails when all 16 channels are bound, while .wav succeeds.
        await backend.setSetup({
          for (var ch = 1; ch <= 16; ch++) ch: 'SYNTHS/000 Rich Saw Bass.XML',
        });
        events.clear();
        await backend.audition(path: 'SYNTHS/165 Acid Arp.XML');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(
          events.any(
            (e) =>
                e.whichKind() == pb.FromEngine_Kind.error &&
                e.error.command == 'audition',
          ),
          isTrue,
        );

        events.clear();
        await backend.audition(path: 'SAMPLES/DRUMS/909 Kick.wav');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(
          events.any((e) => e.whichKind() == pb.FromEngine_Kind.error),
          isFalse,
        );

        // simulateFreeze clears active setup (spec §7.3), so audition works again after restart.
        await backend.simulateFreeze();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        events.clear();
        await backend.audition(path: 'SYNTHS/165 Acid Arp.XML');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(
          events.any((e) => e.whichKind() == pb.FromEngine_Kind.error),
          isFalse,
        );
      },
    );
  });

  // serve exits with status 75 when the firmware can't boot again in its process: a SetCard naming another card
  // once booted, or a boot that failed after the firmware started (decision #13, spec §7.7). The GUI restarts it as
  // planned: no freeze, no "EXIT(75)", and the restart policy's window isn't spent.
  group('EngineBackend: exit 75 is a planned restart', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory('/tmp').createTempSync('de_gui_75_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    String hex(pb.FromEngine msg) =>
        encodeFrame(msg).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

    /// A Python stand-in for serve: Hello, a Heartbeat every 100 ms, and on its first [exitRuns] runs it answers the
    /// first frame it gets ([onConnect]: at once) with ErrorReply{set_card}, closes the socket, then exits [status]
    /// [exitDelayS] later (50 ms by default), as serve does. Later runs stay up. Each run appends its PID to runs.log.
    File engineScript({
      required int status,
      int exitRuns = 1,
      bool onConnect = false,
      double exitDelayS = 0.05,
    }) {
      final runs = File(p.join(tempDir.path, 'runs.log'));
      final hello = hex(
        pb.FromEngine(
          hello: pb.Hello(
            protocolVersion: pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value,
            engineVersion: 'exit75-test',
            capabilities: ['setups'],
          ),
        ),
      );
      final heartbeat = hex(pb.FromEngine(heartbeat: pb.Heartbeat()));
      final error = hex(
        pb.FromEngine(
          error: pb.ErrorReply(
            command: 'set_card',
            message: 'the live Engine plays the card it started on (A); it restarts to play B',
            reason: pb.ErrorReply_Reason.REASON_CARD_RESTART,
          ),
        ),
      );
      final script = File(p.join(tempDir.path, 'engine75.py'));
      script.writeAsStringSync('''#!/usr/bin/env python3
import os, socket, sys, threading, time
runs_log = "${runs.path}"
run = 0
if os.path.exists(runs_log):
    with open(runs_log) as f:
        run = len([l for l in f if l.strip()])
with open(runs_log, "a") as f:
    f.write(f"{os.getpid()}\\n")
sock_path = sys.argv[sys.argv.index("--socket") + 1]
if os.path.exists(sock_path):
    os.unlink(sock_path)
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(sock_path)
srv.listen(1)
conn, _ = srv.accept()
lock = threading.Lock()
def send(h):
    with lock:
        conn.sendall(bytes.fromhex(h))
send("$hello")
def beat():
    try:
        while True:
            send("$heartbeat")
            time.sleep(0.1)
    except OSError:
        pass
threading.Thread(target=beat, daemon=True).start()
if run < $exitRuns:
    if not ${onConnect ? 'True' : 'False'}:
        conn.recv(4096)
    send("$error")
    with lock:
        conn.shutdown(socket.SHUT_RDWR)
        conn.close()
    time.sleep($exitDelayS)
    os._exit($status)
while conn.recv(4096):
    pass
os._exit(0)
''');
      Process.runSync('chmod', ['+x', script.path]);
      return script;
    }

    List<int> runPids() {
      final f = File(p.join(tempDir.path, 'runs.log'));
      if (!f.existsSync()) return const [];
      return f
          .readAsLinesSync()
          .map((l) => int.tryParse(l.trim()))
          .whereType<int>()
          .toList();
    }

    Future<void> until(String what, bool Function() done) async {
      final end = DateTime.now().add(const Duration(seconds: 10));
      while (!done()) {
        if (DateTime.now().isAfter(end)) fail('timed out waiting for $what');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    test(
      'a card change ending in exit 75 restarts the Engine with no freeze',
      () async {
        final script = engineScript(status: 75);
        final backend = EngineBackend(
          executablePath: script.path,
          audioBackend: 'null',
          restartDelay: const Duration(milliseconds: 20),
        );
        final events = <BackendLifecycleEvent>[];
        backend.lifecycle.listen(events.add);
        addTearDown(backend.dispose);

        await backend.start();
        expect(backend.status, BackendStatus.running);
        final first = backend.activeProcessPid;

        await backend.setCard('/cards/B');
        await until(
          'the second Engine',
          () =>
              backend.status == BackendStatus.running &&
              backend.activeProcessPid != null &&
              backend.activeProcessPid != first,
        );

        final restarting = events
            .where((e) => e.status == BackendStatus.restarting)
            .toList();
        expect(restarting, isNotEmpty);
        expect(restarting.every((e) => e.planned), isTrue);
        expect(restarting.every((e) => e.freeze == null), isTrue);
        expect(backend.lastFreeze, isNull);
        expect(events.last.status, BackendStatus.running);
        expect(events.last.isRestart, isTrue);
        expect(events.last.planned, isTrue);
        expect(runPids(), hasLength(2));
      },
    );

    test('while a closed socket waits for the exit status, send drops messages without an error', () async {
      final script = engineScript(status: 75, exitDelayS: 2);
      final backend = EngineBackend(
        executablePath: script.path,
        audioBackend: 'null',
        exitGrace: const Duration(seconds: 5),
        restartDelay: const Duration(milliseconds: 20),
      );
      addTearDown(backend.dispose);

      await backend.start();
      final first = backend.activeProcessPid;
      await backend.setCard('/cards/B');
      await Future<void>.delayed(
        const Duration(milliseconds: 500),
      ); // closed, not exited yet
      expect(backend.status, BackendStatus.running);
      for (var i = 0; i < 20; i++) {
        await backend.sendNote(channel: 1, note: 60, velocity: 100, on: true);
      }
      await until(
        'the second Engine',
        () =>
            backend.status == BackendStatus.running &&
            backend.activeProcessPid != null &&
            backend.activeProcessPid != first,
      );
      expect(backend.lastFreeze, isNull);
    });

    test(
      'another exit status after the socket closes is a failure named EXIT(n)',
      () async {
        final script = engineScript(status: 3);
        final backend = EngineBackend(
          executablePath: script.path,
          audioBackend: 'null',
          restartDelay: const Duration(milliseconds: 20),
        );
        final events = <BackendLifecycleEvent>[];
        backend.lifecycle.listen(events.add);
        addTearDown(backend.dispose);

        await backend.start();
        final first = backend.activeProcessPid;
        await backend.setCard('/cards/B');
        await until(
          'the second Engine',
          () =>
              backend.status == BackendStatus.running &&
              backend.activeProcessPid != first,
        );

        expect(backend.lastFreeze?.code, 'EXIT(3)');
        final restarting = events
            .where((e) => e.status == BackendStatus.restarting)
            .toList();
        expect(restarting.any((e) => e.planned), isFalse);
        expect(restarting.first.freeze?.code, 'EXIT(3)');
      },
    );

    test(
      'planned restarts leave the freeze window alone, up to their own limit',
      () async {
        // Every run exits 75 at once: a boot that fails after the firmware started, again and again. Three planned
        // restarts are allowed in the window; the fourth exit counts as a failure, and three failures stop it.
        final script = engineScript(
          status: 75,
          exitRuns: 1000,
          onConnect: true,
        );
        final backend = EngineBackend(
          executablePath: script.path,
          audioBackend: 'null',
          restartDelay: const Duration(milliseconds: 10),
          plannedRestartPolicy: RestartPolicy(maxFailuresInWindow: 4),
        );
        final events = <BackendLifecycleEvent>[];
        backend.lifecycle.listen(events.add);
        addTearDown(backend.dispose);

        await backend.start();
        await until(
          'the restarts to stop',
          () => backend.status == BackendStatus.crashed,
        );

        expect(backend.lastFreeze?.code, 'EXIT(75)');
        final planned = events
            .where(
              (e) =>
                  e.status == BackendStatus.restarting &&
                  e.freeze == null &&
                  e.planned,
            )
            .length;
        expect(planned, greaterThanOrEqualTo(3));
        // 1 first run + 3 planned restarts + 2 failure restarts; the 3rd failure stops it.
        expect(runPids(), hasLength(6));
      },
    );
  });

  group('Protocol v2 schema and FakeBackend unimplemented commands (E41)', () {
    test('PROTOCOL_VERSION_CURRENT is 5 and v2 messages round-trip', () {
      expect(pb.ProtocolVersion.PROTOCOL_VERSION_CURRENT.value, 5); // E58

      // SetDrums.selected: absent is none, present (even 0) is a drum.
      expect(pb.SetDrums(xml: ['<sound/>']).hasSelected(), isFalse);
      expect(
        pb.SetDrums.fromBuffer(
          pb.SetDrums(xml: ['<sound/>'], selected: 0).writeToBuffer(),
        ).hasSelected(),
        isTrue,
      );

      // Value oneof: number vs text
      final numVal = pb.Value.fromBuffer(
        pb.Value(number: Int64(-2147483648)).writeToBuffer(),
      );
      expect(numVal.whichKind(), pb.Value_Kind.number);
      expect(numVal.number, Int64(-2147483648));

      final txtVal = pb.Value.fromBuffer(
        pb.Value(text: 'analogSaw').writeToBuffer(),
      );
      expect(txtVal.whichKind(), pb.Value_Kind.text);
      expect(txtVal.text, 'analogSaw');

      // SoundPick oneof: path, xml, editor
      final pickPath = pb.SoundPick.fromBuffer(
        pb.SoundPick(part: 1, path: 'SYNTHS/A.XML').writeToBuffer(),
      );
      expect(pickPath.whichSound(), pb.SoundPick_Sound.path);
      expect(pickPath.path, 'SYNTHS/A.XML');

      final pickXml = pb.SoundPick.fromBuffer(
        pb.SoundPick(
          part: 2,
          xml: pb.SoundPickXml(name: 'Lead', xml: '<sound/>'),
        ).writeToBuffer(),
      );
      expect(pickXml.whichSound(), pb.SoundPick_Sound.xml);
      expect(pickXml.xml.name, 'Lead');

      final pickEd = pb.SoundPick.fromBuffer(
        pb.SoundPick(part: 3, editor: pb.SoundPickEditor()).writeToBuffer(),
      );
      expect(pickEd.whichSound(), pb.SoundPick_Sound.editor);

      // SoundChanged oldValue / newValue and RollDone templateId
      final changed = pb.FromEngine.fromBuffer(
        pb.FromEngine(
          soundChanged: pb.SoundChanged(
            seq: Int64(7),
            changes: [
              pb.SettingChange(
                name: 'osc1.type',
                oldValue: pb.Value(text: 'square'),
                newValue: pb.Value(text: 'saw'),
              ),
            ],
            hiddenChanged: true,
            voicesReleased: true,
          ),
        ).writeToBuffer(),
      );
      expect(changed.whichKind(), pb.FromEngine_Kind.soundChanged);
      expect(changed.soundChanged.changes.single.oldValue.text, 'square');
      expect(changed.soundChanged.changes.single.newValue.text, 'saw');

      final rollDone = pb.FromEngine.fromBuffer(
        pb.FromEngine(
          rollDone: pb.RollDone(
            id: 'r1',
            templateId: 'pad',
            rollNumber: 42,
            xml: '<sound/>',
            draws: 2,
            metrics: pb.RollMetrics(
              peakDbfs: -2.5,
              rmsDbfs: -18.0,
              minNoteRmsDbfs: -22.0,
              tailRmsDbfs: -70.0,
            ),
          ),
        ).writeToBuffer(),
      );
      expect(rollDone.whichKind(), pb.FromEngine_Kind.rollDone);
      expect(rollDone.rollDone.templateId, 'pad');
      expect(rollDone.rollDone.metrics.peakDbfs, -2.5);
    });

    test('FakeBackend replies ErrorReply for unimplemented v2 commands', () async {
      final backend = FakeBackend();
      addTearDown(backend.dispose);
      final errors = <pb.ErrorReply>[];
      backend.events.listen((e) {
        if (e.whichKind() == pb.FromEngine_Kind.error) {
          errors.add(e.error);
        }
      });
      await backend.start();
      expect(backend.hello?.protocolVersion, 5);

      await backend.openSound(pb.OpenSound(path: 'SYNTHS/A.XML', name: 'A'));
      await backend.closeSound();
      await backend.editSound(pb.Edit(seq: Int64(1)));
      await backend.getSoundXml();
      await backend.saveSound(path: 'SYNTHS/Out.XML');
      await backend.sendToDeluge(id: 's1', path: 'SYNTHS/Out.XML');
      await backend.cancelSend('s1');
      await backend.roll(pb.Roll(id: 'r1', templateId: 'pad'));
      await backend.removeDrum(0);
      await backend.addDrum(after: -1, xml: '<sound/>');
      await backend.moveDrum(from: 1, to: 0);
      await backend.setDrums(['<sound/>'], selected: 0);
      await backend.sliceSample('SAMPLES/A.wav', points: [(0, 0), (100, 3)]);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        errors.map((e) => e.command).toList(),
        [
          'open_sound',
          'close_sound',
          'edit',
          'get_sound_xml',
          'save_sound',
          'send_to_deluge',
          'cancel_send',
          'roll',
          'edit_kit',
          'edit_kit',
          'edit_kit',
          'edit_kit',
          'slice_sample',
        ],
      );
      expect(backend.hasCapability(Capabilities.kits), isFalse);
    });
  });
}
