import 'package:flutter/material.dart';

/// Logo AlanyaBox (connexion, inscription), 23/12/2026.
///
/// Le logo est dessiné sur fond blanc : l'intérieur de la bulle communique
/// avec l'extérieur par les fins espaces autour du combiné, un fond
/// transparent viderait donc aussi la bulle. Il est posé sur une carte
/// blanche arrondie, lisible en mode clair comme en mode sombre.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 120});

  static const assetPath = 'assets/images/alanyabox_logo.png';

  /// Le symbole sur pastille blanche ronde — réservé aux QR.
  static const qrAssetPath = 'assets/images/alanyabox_qr.png';

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.08),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.22),
      ),
      child: Image.asset(assetPath, fit: BoxFit.contain),
    );
  }
}
