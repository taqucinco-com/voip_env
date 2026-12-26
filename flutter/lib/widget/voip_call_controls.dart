import 'package:flutter/material.dart';

// 通話中の操作（ミュート、終了、スピーカー）。
class VoipCallControls extends StatelessWidget {
  const VoipCallControls({
    super.key,
    required this.isMicrophoneMuted,
    required this.isSpeakerOn,
    required this.onToggleMicrophoneMuted,
    required this.onToggleSpeaker,
    required this.onEnd,
  });

  final bool isMicrophoneMuted;
  final bool isSpeakerOn;
  final VoidCallback onToggleMicrophoneMuted;
  final VoidCallback onToggleSpeaker;

  // nullの間は、終了の処理中として押せなくする。
  final VoidCallback? onEnd;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ControlButton(
          icon: isMicrophoneMuted ? Icons.mic_off : Icons.mic,
          label: isMicrophoneMuted ? 'ミュート中' : 'ミュート',
          isSelected: isMicrophoneMuted,
          onPressed: onToggleMicrophoneMuted,
        ),
        const SizedBox(width: 24.0),
        _ControlButton(
          icon: Icons.call_end,
          label: '終了',
          backgroundColor: Colors.red.shade700,
          onPressed: onEnd,
        ),
        const SizedBox(width: 24.0),
        _ControlButton(
          icon: isSpeakerOn ? Icons.volume_up : Icons.hearing,
          label: isSpeakerOn ? 'スピーカー中' : 'スピーカー',
          isSelected: isSpeakerOn,
          onPressed: onToggleSpeaker,
        ),
      ],
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.isSelected = false,
    this.backgroundColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool isSelected;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch ((backgroundColor, isSelected)) {
      (final color?, _) => (color, Colors.white),
      (_, true) => (colorScheme.primary, colorScheme.onPrimary),
      _ => (colorScheme.secondaryContainer, colorScheme.onSecondaryContainer),
    };
    return SizedBox(
      width: 88.0,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton.filled(
            onPressed: onPressed,
            tooltip: label,
            iconSize: 32.0,
            padding: const EdgeInsets.all(16.0),
            style: IconButton.styleFrom(
              backgroundColor: background,
              foregroundColor: foreground,
            ),
            icon: Icon(icon),
          ),
          const SizedBox(height: 8.0),
          Text(label, style: Theme.of(context).textTheme.labelMedium),
        ],
      ),
    );
  }
}
