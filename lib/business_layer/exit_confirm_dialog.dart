import 'package:flutter/material.dart';
import '../games_ui_layer/games_audio_helper.dart';

Future<bool> showExitConfirmation(
    BuildContext context, {
      required Color backgroundColor,
    }) async {
  final leave = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black54,
    builder: (dialogContext) => Dialog(
      backgroundColor: backgroundColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(40)),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _PictureButton(
              icon: Icons.play_arrow_rounded,
              color: const Color(0xFF43A047),
              size: 130,
              label: 'Keep playing',
              onTap: () {
                GamesSfxPlayer.instance.play(GameSfx.bubbleClick);
                Navigator.pop(dialogContext, false);
              },
            ),
            const SizedBox(width: 48),
            _PictureButton(
              icon: Icons.home_rounded,
              color: const Color(0xFFEF6C00),
              size: 90,
              label: 'Leave game',
              onTap: () {
                GamesSfxPlayer.instance.play(GameSfx.bubbleClick);
                Navigator.pop(dialogContext, true);
              },
            ),
          ],
        ),
      ),
    ),
  );

  return leave == true;
}

class _PictureButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final String label;
  final VoidCallback onTap;

  const _PictureButton({
    required this.icon,
    required this.color,
    required this.size,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 6),
            boxShadow: const [
              BoxShadow(color: Colors.black26, offset: Offset(0, 6), blurRadius: 4),
            ],
          ),
          child: Icon(icon, color: Colors.white, size: size * 0.6),
        ),
      ),
    );
  }
}