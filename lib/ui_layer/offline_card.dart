import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';

/// Checks for *real* internet access, not just an active wifi/data connection.
class ConnectivityService {
  static Future<bool> hasInternet() async {
    final results = await Connectivity().checkConnectivity();
    if (results.contains(ConnectivityResult.none)) return false;

    try {
      final lookup = await InternetAddress.lookup(
        'google.com',
      ).timeout(const Duration(seconds: 4));
      return lookup.isNotEmpty && lookup.first.rawAddress.isNotEmpty;
    } on SocketException {
      return false;
    } on TimeoutException {
      return false;
    }
  }
}

/// Shows the offline card and only returns once the device is back online.
Future<void> showOfflineCard(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: const Color(0xCC2C3545),
    builder: (_) => const OfflineCard(),
  );
}

class OfflineCard extends StatefulWidget {
  const OfflineCard({super.key});

  @override
  State<OfflineCard> createState() => _OfflineCardState();
}

class _OfflineCardState extends State<OfflineCard> {
  StreamSubscription<List<ConnectivityResult>>? _sub;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    // Auto-close as soon as the connection comes back.
    _sub = Connectivity().onConnectivityChanged.listen((_) => _recheck());
  }

  Future<void> _recheck() async {
    if (_checking) return;
    setState(() => _checking = true);
    final online = await ConnectivityService.hasInternet();
    if (!mounted) return;
    if (online) {
      Navigator.of(context).pop();
    } else {
      setState(() => _checking = false);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false, // back button can't dismiss it while offline
      child: Dialog(
        backgroundColor: const Color(0xFFF9F6EA),
        insetPadding: const EdgeInsets.symmetric(horizontal: 32),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // TODO: point this to your cloud asset (add it to pubspec.yaml)
              Image.asset(
                'assets/images/icons/night_cloud_fluffy.png',
                width: 240,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 28),
              const Text(
                "No internet connection.\nPlease check your wifi or data\nand try again.",
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  height: 1.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF6B6770),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _checking ? null : _recheck,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFFFA726),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: _checking
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Try again',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
