import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import 'connections.dart';
import 'keep_awake.dart';

const _blue = Color(0xff3884f5);

/// The transcript text in a GPT-Live data-channel event, or null for others.
({bool user, String text})? liveTranscript(Map<String, dynamic> event) =>
    switch (event) {
      {'type': 'session.input_transcript.delta', 'delta': String text} => (
        user: true,
        text: text,
      ),
      {'type': 'session.output_transcript.delta', 'delta': String text} => (
        user: false,
        text: text,
      ),
      _ => null,
    };

/// A live transcript. Both speakers' words arrive in small pieces that can
/// overlap, so a late space or full stop joins its own speaker's last turn.
class LiveTranscript {
  final _turns = <({bool user, StringBuffer text})>[];

  void add({required bool user, required String text}) {
    if (_turns.isEmpty || _turns.last.user != user) {
      if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(text)) {
        _turns.where((t) => t.user == user).lastOrNull?.text.write(text);
        return;
      }
      _turns.add((user: user, text: StringBuffer()));
    }
    _turns.last.text.write(text);
  }

  void clear() => _turns.clear();

  @override
  String toString() => [
    for (final t in _turns)
      '${t.user ? 'You' : 'Oakai'}: ${t.text.toString().trim().replaceAll(RegExp(r'\s+'), ' ').replaceAllMapped(RegExp(r' ([.,!?])'), (m) => m[1]!)}',
  ].join('\n\n');
}

/// Real-time voice conversation using OpenAI GPT-Live over WebRTC.
class LiveVoicePage extends StatefulWidget {
  const LiveVoicePage({
    super.key,
    required this.gateway,
    required this.connectionId,
    required this.search,
  });
  final Gateway gateway;
  final String connectionId;

  /// Whether the model may search the web, from the Search setting.
  final bool search;

  @override
  State<LiveVoicePage> createState() => _LiveVoicePageState();
}

class _LiveVoicePageState extends State<LiveVoicePage> {
  RTCPeerConnection? _pc;
  RTCDataChannel? _dc;
  MediaStream? _localStream;
  RTCVideoRenderer? _speaker;
  Timer? _limit;
  Completer<void>? _closed;
  String _status = 'Tap to start';
  final _transcript = LiveTranscript();
  bool _connecting = false;
  bool _connected = false;
  bool _ending = false;
  bool _muted = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(keepAwake(true));
  }

  @override
  void dispose() {
    unawaited(keepAwake(false));
    unawaited(_release());
    super.dispose();
  }

  void _show(VoidCallback change) {
    if (mounted) setState(change);
  }

  Future<void> _connect() async {
    if (_connecting || _connected || _ending) return;
    setState(() {
      _connecting = true;
      _muted = false;
      _transcript.clear();
      _status = 'Requesting microphone...';
      _error = null;
    });
    // Leaving the page during any wait must not leave the microphone open.
    void stillHere() {
      if (!mounted) throw const _Left();
    }

    try {
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      });
      _localStream = stream;
      stillHere();

      _show(() => _status = 'Connecting...');
      final pc = await createPeerConnection({
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
        ],
      });
      _pc = pc;
      stillHere();
      if (kIsWeb) {
        // Browsers need a media element; Android plays remote audio itself.
        final speaker = RTCVideoRenderer();
        _speaker = speaker;
        await speaker.initialize();
        stillHere();
      }
      pc.onTrack = (event) {
        if (event.track.kind == 'audio' && event.streams.isNotEmpty) {
          _speaker?.srcObject = event.streams.first;
        }
      };
      pc.onConnectionState = (state) {
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed &&
            identical(pc, _pc)) {
          unawaited(_finish(error: 'The connection was lost.'));
        }
      };
      for (final track in stream.getAudioTracks()) {
        await pc.addTrack(track, stream);
      }
      _dc = await pc.createDataChannel('oai-events', RTCDataChannelInit());
      _dc!.onMessage = _onDataChannelMessage;

      await pc.setLocalDescription(
        await pc.createOffer({
          'offerToReceiveAudio': true,
          'offerToReceiveVideo': false,
        }),
      );
      await _waitForIceGathering(pc);
      stillHere();

      final offer = await pc.getLocalDescription();
      final result = await widget.gateway.api('live/session', {
        'sdp': offer!.sdp,
        'connectionId': widget.connectionId,
        'search': widget.search,
      });
      stillHere();
      await pc.setRemoteDescription(
        RTCSessionDescription(result['sdp'] as String, 'answer'),
      );
      stillHere();

      if (result['maxSeconds'] case final int seconds) {
        _limit = Timer(
          Duration(seconds: seconds),
          () => unawaited(_finish(note: 'Time limit reached')),
        );
      }
      _show(() {
        _connecting = false;
        _connected = true;
        _status = 'Connected - speak now';
      });
    } on _Left {
      await _release();
    } catch (e) {
      await _release();
      _show(() {
        _connecting = false;
        _connected = false;
        _error = e is OakError ? e.message : 'Couldn’t start live voice. Check the microphone permission and your connection.';
        _status = 'Tap to retry';
      });
    }
  }

  Future<void> _waitForIceGathering(RTCPeerConnection pc) async {
    final done = Completer<void>();
    void check() {
      if (pc.iceGatheringState ==
              RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !done.isCompleted) {
        done.complete();
      }
    }

    pc.onIceGatheringState = (_) => check();
    check();
    // Some networks never report completion. The candidates found by then are
    // enough, because OpenAI's side has a public address.
    await done.future.timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  void _onDataChannelMessage(RTCDataChannelMessage message) {
    if (message.isBinary) return;
    final Object? event;
    try {
      event = jsonDecode(message.text);
    } on FormatException {
      return;
    }
    if (event is! Map<String, dynamic>) return;
    if (liveTranscript(event) case final part?) {
      _show(() => _transcript.add(user: part.user, text: part.text));
      return;
    }
    switch (event['type']) {
      case 'session.started':
        _show(() => _status = 'Listening');
      case 'session.closed':
        final closed = _closed;
        if (closed != null) {
          if (!closed.isCompleted) closed.complete();
        } else {
          unawaited(_finish(note: 'Conversation ended'));
        }
      case 'error':
        final detail = event['error'];
        _show(
          () => _error = detail is Map && detail['message'] is String
              ? detail['message'] as String
              : 'Live voice reported an error.',
        );
    }
  }

  /// Ends the conversation and keeps its transcript on screen.
  Future<void> _finish({String note = 'Tap to start', String? error}) async {
    if (_ending) return;
    _ending = true;
    _show(() => _status = 'Ending...');
    await _release();
    _ending = false;
    _show(() {
      _connected = false;
      _connecting = false;
      _status = note;
      _error = error ?? _error;
    });
  }

  /// Turns the microphone off at once, then asks OpenAI to close the session
  /// and gives it a moment to confirm before dropping the connection.
  Future<void> _release() async {
    final pc = _pc, dc = _dc, stream = _localStream, speaker = _speaker;
    _pc = null;
    _dc = null;
    _localStream = null;
    _speaker = null;
    _limit?.cancel();
    _limit = null;
    if (stream != null) {
      for (final track in stream.getTracks()) {
        await track.stop();
      }
      await stream.dispose();
    }
    if (dc != null && dc.state == RTCDataChannelState.RTCDataChannelOpen) {
      final closed = _closed = Completer<void>();
      try {
        await dc.send(RTCDataChannelMessage('{"type":"session.close"}'));
        await closed.future.timeout(
          const Duration(seconds: 3),
          onTimeout: () {},
        );
      } catch (_) {
        // The connection is going away either way.
      }
      _closed = null;
    }
    await dc?.close();
    await pc?.close();
    if (speaker != null) {
      speaker.srcObject = null;
      await speaker.dispose();
    }
  }

  void _toggleMute() {
    if (_localStream == null) return;
    for (final track in _localStream!.getAudioTracks()) {
      track.enabled = _muted;
    }
    setState(() => _muted = !_muted);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final transcript = '$_transcript';
    return Scaffold(
      appBar: AppBar(
        title: const Text('Live Voice'),
        actions: [
          if (_connected)
            IconButton(
              icon: Icon(_muted ? Icons.mic_off : Icons.mic),
              tooltip: _muted ? 'Unmute' : 'Mute',
              onPressed: _toggleMute,
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Voice orb.
                Semantics(
                  button: true,
                  label: _connected ? 'End conversation' : 'Start conversation',
                  child: GestureDetector(
                    onTap: _connected ? _finish : _connect,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      width: _connected ? 140 : 120,
                      height: _connected ? 140 : 120,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: _connected
                              ? [
                                  const Color(0xff4ade80),
                                  const Color(0xff22c55e),
                                ]
                              : [
                                  const Color(0xff7d7ef2),
                                  const Color(0xff788cf8),
                                ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: (_connected ? Colors.green : _blue)
                                .withValues(alpha: 0.3),
                            blurRadius: _connected ? 30 : 20,
                            spreadRadius: _connected ? 5 : 0,
                          ),
                        ],
                      ),
                      child: Center(
                        child: _connecting
                            ? const CircularProgressIndicator(
                                color: Colors.white,
                              )
                            : Icon(
                                _connected
                                    ? (_muted ? Icons.mic_off : Icons.mic)
                                    : Icons.play_arrow_rounded,
                                color: Colors.white,
                                size: 48,
                              ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  _status,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: TextStyle(color: colors.error, fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                ],
                if (transcript.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Text(
                        transcript,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 16,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],
                if (transcript.isEmpty) const Spacer(),
                if (_connected)
                  FilledButton.tonal(
                    onPressed: _finish,
                    child: const Text('End conversation'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The page closed while connecting.
class _Left implements Exception {
  const _Left();
}
