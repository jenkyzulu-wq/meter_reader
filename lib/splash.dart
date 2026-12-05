import 'dart:async';

import 'package:flutter/material.dart';

import 'screens/home_screen.dart';

/// Indítóképernyő: a teljes méretű grafika rövid ideig látszik, aztán áttűnik a
/// kezdőlapra. Egy koppintással át lehet ugrani.
class SplashGate extends StatefulWidget {
  const SplashGate({super.key});

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  static const _asset = 'assets/branding/splash.jpg';
  static const _cream = Color(0xFFF4ECD8);

  Timer? _timer;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 1600), _finish);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // előre betöltjük, hogy ne ugorjon be késve
    precacheImage(const AssetImage(_asset), context);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _finish() {
    if (mounted && !_done) setState(() => _done = true);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 450),
      child: _done
          ? const HomeScreen(key: ValueKey('home'))
          : GestureDetector(
              key: const ValueKey('splash'),
              behavior: HitTestBehavior.opaque,
              onTap: _finish,
              child: Scaffold(
                backgroundColor: _cream,
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.asset(
                      _asset,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      frameBuilder: (context, child, frame, sync) => AnimatedOpacity(
                        opacity: (frame != null || sync) ? 1 : 0,
                        duration: const Duration(milliseconds: 300),
                        child: child,
                      ),
                    ),
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 48,
                      child: Text(
                        'Óraleolvasó',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.2,
                          shadows: [Shadow(color: Color(0x66000000), blurRadius: 8)],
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
