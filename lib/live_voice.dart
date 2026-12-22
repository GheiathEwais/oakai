import 'dart:async';
import 'dart:convert';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import 'connections.dart';

const _blue = Color(0xff3884f5);

/// Real-time voice conversation using OpenAI GPT-Live over WebRTC.
class LiveVoicePage extends StatefulWidget {
  const LiveVoicePage({super.key, required this.gateway});
  final Gateway gateway;

  @override
  State<LiveVoicePage> createState() => _LiveVoicePageState();
}

class _LiveVoicePageState extends State<LiveVoicePage> {
  RTCPeerConnection? _pc;
  RTCDataChannel? _dc;
  MediaStream? _localStream;
  String _status = 'Tap to start';
  String _transcript = '';
  bool _connecting = false;
  bool _connected = false;
  bool _muted = false;
  String? _error;

  @override
  void dispose() {
    _disconnect();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_connecting || _connected) return;
    setState(() {
      _connecting = true;
      _status = 'Requesting microphone...';
      _error = null;
    });

    try {
      // 1. Get microphone access.
      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      });

      setState(() => _status = 'Creating connection...');

      // 2. Create peer connection.
      _pc = await createPeerConnection({
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
        ],
      });

      // 3. Add local audio track.
      for (final track in _localStream!.getAudioTracks()) {
        await _pc!.addTrack(track, _localStream!);
      }

      // 4. Create data channel for events.
      _dc = await _pc!.createDataChannel('oai-events', RTCDataChannelInit());
      _dc!.onMessage = _onDataChannelMessage;

      // 5. Handle remote audio track.
      _pc!.onTrack = (event) {
        if (event.track.kind == 'audio') {
          // Audio plays automatically through default output.
        }
      };

      // 6. Create SDP offer.
      final offer = await _pc!.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': false,
      });
      await _pc!.setLocalDescription(offer);

      // 7. Wait for ICE gathering.
      setState(() => _status = 'Gathering ICE candidates...');
      await _waitForIceGathering();

      // 8. Send offer to server and get answer.
      setState(() => _status = 'Connecting to GPT-Live...');
      final localDesc = await _pc!.getLocalDescription();
      final result = await widget.gateway.api('live/session', {
        'sdp': localDesc!.sdp,
      });

      // 9. Set remote description.
      final answerSdp = result['sdp'] as String?;
      if (answerSdp == null || answerSdp.isEmpty) {
        throw Exception('No SDP answer received');
      }
      await _pc!.setRemoteDescription(RTCSessionDescription(answerSdp, 'answer'));

      setState(() {
        _connecting = false;
        _connected = true;
        _status = 'Connected - speak now';
      });
    } catch (e) {
      setState(() {
        _connecting = false;
        _error = e.toString();
        _status = 'Tap to retry';
      });
      _disconnect();
    }
  }

  Future<void> _waitForIceGathering() async {
    if (_pc == null) return;
    final completer = Completer<void>();

    void check() {
      if (_pc?.iceGatheringState == RTCIceGatheringState.RTCIceGatheringStateComplete) {
        if (!completer.isCompleted) completer.complete();
      }
    }

    _pc!.onIceGatheringState = (_) => check();
    check();

    // Timeout after 10 seconds.
    await completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {},
    );
  }

  void _onDataChannelMessage(RTCDataChannelMessage message) {
    if (!message.isBinary) {
      try {
        final data = jsonDecode(message.text) as Map<String, dynamic>;
        final type = data['type'] as String?;

        if (type == 'response.output_text.delta') {
          final delta = data['delta'] as String? ?? '';
          setState(() => _transcript += delta);
        } else if (type == 'response.output_audio_transcript.delta') {
          final delta = data['delta'] as String? ?? '';
          setState(() => _transcript += delta);
        } else if (type == 'input_audio_transcript.delta') {
          // User's speech transcript - could show this too.
        } else if (type == 'session.started') {
          setState(() => _status = 'Session active - listening');
        } else if (type == 'error') {
          setState(() => _error = data['error']?['message'] ?? 'Unknown error');
        }
      } catch (_) {}
    }
  }

  void _disconnect() {
    _dc?.close();
    _dc = null;
    _pc?.close();
    _pc = null;
    _localStream?.dispose();
    _localStream = null;
    if (mounted) {
      setState(() {
        _connected = false;
        _connecting = false;
        _status = 'Tap to start';
        _transcript = '';
      });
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
                GestureDetector(
                  onTap: _connected ? _disconnect : _connect,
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
                            ? [const Color(0xff4ade80), const Color(0xff22c55e)]
                            : [const Color(0xff7d7ef2), const Color(0xff788cf8)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: (_connected ? Colors.green : _blue).withValues(alpha: 0.3),
                          blurRadius: _connected ? 30 : 20,
                          spreadRadius: _connected ? 5 : 0,
                        ),
                      ],
                    ),
                    child: Center(
                      child: _connecting
                          ? const CircularProgressIndicator(color: Colors.white)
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
                if (_transcript.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Text(
                        _transcript,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 16,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                if (_connected)
                  FilledButton.tonal(
                    onPressed: _disconnect,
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
