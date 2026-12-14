import 'package:flutter/material.dart';
import '../../business_layer/audio_helper.dart';
import '../../business_layer/exit_confirm_dialog.dart';
import '../../games_ui_layer/games_audio_helper.dart';
import 'puzzle_theme.dart';

class PuzzleBackButton extends StatelessWidget {
  const PuzzleBackButton({super.key});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        SfxHelper.instance.play(Sfx.keyTap);
        Navigator.pop(context);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 5,
        ),
        decoration: BoxDecoration(
          color: PuzzleColorTheme.lightgrayishyellow,
          borderRadius: BorderRadius.circular(25),
          border: Border.all(color: PuzzleColorTheme.sunnyhue, width: 5),
        ),
        child: const Text(
          'back',
          style: TextStyle(
            fontFamily: PuzzleAppTextStyles.fredoka,
            fontSize: 18,
            color: PuzzleColorTheme.sunnyhue,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class PuzzleXButton extends StatelessWidget {
  const PuzzleXButton({super.key});

  Future<void> _confirmExit(BuildContext context) async {
    GamesSfxPlayer.instance.play(GameSfx.bubbleClick);

    final leave = await showExitConfirmation(
      context,
      backgroundColor: const Color(0xFFFFF9C4),
    );
    if (!leave || !context.mounted) return;

    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _confirmExit(context),
      child: Image.asset('assets/images/buttons/x_yellow.png', width: 50),
    );
  }
}