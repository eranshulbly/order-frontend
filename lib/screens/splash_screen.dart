import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/config.dart';
import '../core/theme.dart';
import '../state/auth.dart';

/// Shown while auth state restores a persisted token on boot.
///
/// This screen is the app's only unavoidable wait, so it must never be a bare
/// spinner: the router holds every route here until the session resolves, and a
/// backend that is down or slow used to leave the app on that spinner with no
/// message and no way out. It now says what it is waiting for once the wait
/// stops looking normal, and offers a retry / sign-out when it fails outright.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  // How long a silent spinner is acceptable before we explain the delay. Short
  // enough to beat the 15s connect timeout, so a stalled connection says
  // something before it fails.
  static const _hintAfter = Duration(seconds: 6);

  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_hintAfter, () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final error = auth.restoreError;

    return Scaffold(
      backgroundColor: AppTheme.canvas,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: error == null
                ? _Connecting(slow: _slow)
                : _RestoreFailed(
                    message: error,
                    onRetry: () {
                      setState(() => _slow = false);
                      _timer?.cancel();
                      _timer = Timer(_hintAfter, () {
                        if (mounted) setState(() => _slow = true);
                      });
                      ref.read(authProvider.notifier).retryRestore();
                    },
                    onSignOut: () => ref.read(authProvider.notifier).logout(),
                  ),
          ),
        ),
      ),
    );
  }
}

class _Connecting extends StatelessWidget {
  const _Connecting({required this.slow});
  final bool slow;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(),
        // Reserve nothing until the wait is actually long, so a normal fast boot
        // doesn't flash a "this is slow" message.
        if (slow) ...[
          const SizedBox(height: 24),
          const Text(
            'Still connecting…',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            'Waiting for ${AppConfig.apiBaseUrl}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
          ),
        ],
      ],
    );
  }
}

class _RestoreFailed extends StatelessWidget {
  const _RestoreFailed({
    required this.message,
    required this.onRetry,
    required this.onSignOut,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.cloud_off_outlined, size: 40, color: AppTheme.amber),
        const SizedBox(height: 16),
        const Text(
          "Can't reach the server",
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13.5, color: Color(0xFF6B7280), height: 1.4),
        ),
        const SizedBox(height: 6),
        Text(
          AppConfig.apiBaseUrl,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, color: Color(0xFF9AA0AA)),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: const Text('Try again'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
        const SizedBox(height: 10),
        TextButton(onPressed: onSignOut, child: const Text('Sign in again')),
      ],
    );
  }
}
