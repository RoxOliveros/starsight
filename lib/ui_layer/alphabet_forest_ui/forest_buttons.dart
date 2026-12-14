import 'package:flutter/material.dart';
import '../../business_layer/audio_helper.dart';
import '../../business_layer/exit_confirm_dialog.dart';
import '../../games_ui_layer/games_audio_helper.dart';
import 'forest_level.dart';
import 'forest_theme.dart';

class ForestBackButton extends StatelessWidget {
  const ForestBackButton({super.key});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () async {
        SfxHelper.instance.play(Sfx.keyTap);
        Navigator.pop(context);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        decoration: BoxDecoration(
          color: ForestColorTheme.lightgrayishgreen,
          borderRadius: BorderRadius.circular(25),
          border: Border.all(color: ForestColorTheme.darkseagreen, width: 5),
        ),
        child: Text(
          'back',
          style: TextStyle(
            fontFamily: ForestAppTextStyles.fredoka,
            fontSize: 18,
            color: ForestColorTheme.darkseagreen,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class ForestXButton extends StatelessWidget {
  final VoidCallback? onTap;

  const ForestXButton({super.key, this.onTap});

  Future<void> _confirmExit(BuildContext context) async {
    GamesSfxPlayer.instance.play(GameSfx.bubbleClick);

    final leave = await showExitConfirmation(
      context,
      backgroundColor: const Color(0xFFFFF8E1),
    );
    if (!leave || !context.mounted) return;

    if (onTap != null) {
      onTap!();
    } else {
      ForestNav.leaveGame(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _confirmExit(context),
      child: Image.asset('assets/images/buttons/x_darkgreen.png', width: 50),
    );
  }
}

class ForestSkipButton extends StatelessWidget {
  final VoidCallback onTap;

  const ForestSkipButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () async {
        GamesSfxPlayer.instance.play(GameSfx.bubbleClick);
        onTap();
      },
      child: Image.asset(
        'assets/images/buttons/skip_forest.png',
        width: 90,
        fit: BoxFit.contain,
      ),
    );
  }
}

class ForestNextButton extends StatelessWidget {
  final VoidCallback onTap;

  const ForestNextButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () async {
        GamesSfxPlayer.instance.play(GameSfx.bubbleClick);
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        decoration: BoxDecoration(
          color: ForestColorTheme.lightgrayishgreen,
          borderRadius: BorderRadius.circular(40),
          border: Border.all(color: ForestColorTheme.darkseagreen, width: 5),
        ),
        child: Text(
          'Next',
          style: TextStyle(
            fontFamily: ForestAppTextStyles.fredoka,
            fontSize: 30,
            color: ForestColorTheme.darkseagreen,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}
