import 'package:flutter/material.dart';
import '../../business_layer/audio_helper.dart';
import '../../business_layer/exit_confirm_dialog.dart';
import '../../games_ui_layer/games_audio_helper.dart';
import 'lumi_theme.dart';

class LumiBackButton extends StatelessWidget {
  const LumiBackButton({super.key});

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
          color: LumiColorTheme.seaglass,
          borderRadius: BorderRadius.circular(25),
          border: Border.all(color: LumiColorTheme.darkolive, width: 5),
        ),
        child: const Text(
          'back',
          style: TextStyle(
            fontFamily: LumiAppTextStyles.fredoka,
            fontSize: 18,
            color: LumiColorTheme.darkolive,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class LumiXButton extends StatelessWidget {
  final VoidCallback? onTap;

  const LumiXButton({super.key, this.onTap});

  Future<void> _confirmExit(BuildContext context) async {
    GamesSfxPlayer.instance.play(GameSfx.bubbleClick);

    final leave = await showExitConfirmation(
      context,
      backgroundColor: const Color(0xFFFBE9E7),
    );
    if (!leave || !context.mounted) return;

    if (onTap != null) {
      onTap!();
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _confirmExit(context),
      child: Image.asset('assets/images/buttons/x_rust.png', width: 50),
    );
  }
}

class LumiSkipButton extends StatelessWidget {
  final VoidCallback onTap;

  const LumiSkipButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: (){
        GamesSfxPlayer.instance.play(GameSfx.bubbleClick);
        onTap();
      },
      child: Image.asset(
        'assets/images/buttons/skip_lumi.png',
        width: 90,
        fit: BoxFit.contain,
      ),
    );
  }
}