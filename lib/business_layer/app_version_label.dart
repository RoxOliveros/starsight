import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

class AppVersionLabel extends StatelessWidget {
  final Color color;
  final String fontFamily;
  final double fontSize;

  const AppVersionLabel({
    super.key,
    required this.color,
    this.fontFamily = 'Fredoka',
    this.fontSize = 12,
  });

  static final Future<PackageInfo> _info = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PackageInfo>(
      future: _info,
      builder: (context, snapshot) {
        final label = snapshot.hasData
            ? 'StarSight v${snapshot.data!.version}'
            : 'StarSight';
        return Center(
          child: Text(
            label,
            style: TextStyle(
              fontFamily: fontFamily,
              fontSize: fontSize,
              color: color,
            ),
          ),
        );
      },
    );
  }
}
