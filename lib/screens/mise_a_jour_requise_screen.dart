import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config/app_niveau.dart';
import '../core/theme/app_theme.dart';
import '../widgets/app_logo.dart';

/// Recouvre toute l'application dès que le serveur refuse cette version
/// ([MiseAJourRequise.lien] non nul).
///
/// Posé dans le `builder` de `MaterialApp`, au-dessus du navigateur : l'écran
/// ne se ferme pas d'un retour arrière et rien en dessous ne reste
/// accessible. L'arbre de l'application est gardé vivant sous le cache ; la
/// session locale n'est pas touchée et reprend après la mise à jour.
class MiseAJourRequiseGarde extends StatelessWidget {
  const MiseAJourRequiseGarde({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: MiseAJourRequise.lien,
      child: child,
      builder: (context, lien, child) {
        if (lien == null) return child!;
        return Stack(
          fit: StackFit.expand,
          children: [
            ExcludeSemantics(child: child!),
            MiseAJourRequiseScreen(lien: lien),
          ],
        );
      },
    );
  }
}

/// Écran « Mettez à jour Alanya » : logo, explication et lien de l'APK.
class MiseAJourRequiseScreen extends StatefulWidget {
  const MiseAJourRequiseScreen({super.key, required this.lien});

  final String lien;

  @override
  State<MiseAJourRequiseScreen> createState() => _MiseAJourRequiseScreenState();
}

class _MiseAJourRequiseScreenState extends State<MiseAJourRequiseScreen> {
  /// Le lien n'a pas pu s'ouvrir : on l'affiche, copiable.
  bool _echec = false;

  Future<void> _ouvrir() async {
    final uri = Uri.tryParse(widget.lien);
    var ok = false;
    if (uri != null) {
      try {
        ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        ok = false;
      }
    }
    if (!ok && mounted) setState(() => _echec = true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = context.colors;
    final text = context.text;
    return Material(
      color: colors.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const AppLogo(size: 96),
                  const SizedBox(height: 32),
                  Text(
                    l10n.miseAJourRequiseTitre,
                    textAlign: TextAlign.center,
                    style: text.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    l10n.miseAJourRequiseTexte,
                    textAlign: TextAlign.center,
                    style: text.bodyLarge?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 32),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _ouvrir,
                      icon: const Icon(Icons.download_outlined),
                      label: Text(l10n.miseAJourRequiseBouton),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                      ),
                    ),
                  ),
                  if (_echec) ...[
                    const SizedBox(height: 24),
                    Text(
                      l10n.miseAJourRequiseLienEchec,
                      textAlign: TextAlign.center,
                      style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: () => Clipboard.setData(ClipboardData(text: widget.lien)),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        // Pas de SelectableText : au-dessus du navigateur, il
                        // n'y a pas d'Overlay pour sa barre de sélection.
                        // Un appui copie le lien.
                        child: Text(
                          widget.lien,
                          textAlign: TextAlign.center,
                          style: text.bodySmall?.copyWith(color: colors.primary),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
