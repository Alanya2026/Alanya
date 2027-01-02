//  Éléments communs des écrans du coffre-fort.

import 'dart:async';
import 'dart:typed_data';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/errors/afficher_erreur.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_presenter.dart';
import '../../core/services/billing/entitlements.dart';
import '../../core/services/safebox/safebox_controller.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import '../../widgets/billing/paywall_sheet.dart';

IconData safeboxRootIcon(SafeboxRoot r) => switch (r) {
      SafeboxRoot.photos => Icons.photo_library_outlined,
      SafeboxRoot.videos => Icons.video_library_outlined,
      SafeboxRoot.audios => Icons.library_music_outlined,
      SafeboxRoot.documents => Icons.description_outlined,
      SafeboxRoot.musique => Icons.queue_music_rounded,
      SafeboxRoot.albums => Icons.collections_bookmark_outlined,
      SafeboxRoot.partager => Icons.send_outlined,
      SafeboxRoot.recus => Icons.move_to_inbox_outlined,
    };

/// Icône d'un fichier sans aperçu, selon son extension.
IconData safeboxFileIcon(SafeboxFile f) {
  switch (f.ext) {
    case 'pdf':
      return Icons.picture_as_pdf_outlined;
    case 'doc':
    case 'docx':
    case 'odt':
    case 'rtf':
    case 'txt':
      return Icons.article_outlined;
    case 'xls':
    case 'xlsx':
    case 'ods':
    case 'csv':
      return Icons.table_chart_outlined;
    case 'ppt':
    case 'pptx':
    case 'odp':
      return Icons.slideshow_outlined;
    case 'zip':
    case 'rar':
    case '7z':
      return Icons.folder_zip_outlined;
    case 'apk':
      return Icons.android;
  }
  return switch (f.family) {
    SafeboxFamily.photos => Icons.image_outlined,
    SafeboxFamily.videos => Icons.movie_outlined,
    SafeboxFamily.audios => Icons.music_note_outlined,
    SafeboxFamily.documents => Icons.insert_drive_file_outlined,
  };
}

String safeboxDate(BuildContext context, DateTime? d) =>
    d == null ? '' : DateFormat.yMMMd(Localizations.localeOf(context).toString()).format(d.toLocal());

/// Aperçu d'un fichier : l'image déchiffrée si elle existe, sinon une icône.
class SafeboxFileThumb extends StatefulWidget {
  const SafeboxFileThumb({super.key, required this.file, this.size = 48, this.fill = false});

  final SafeboxFile file;
  final double size;

  /// Remplit sa case (grille) au lieu d'un carré de [size].
  final bool fill;

  @override
  State<SafeboxFileThumb> createState() => _SafeboxFileThumbState();
}

class _SafeboxFileThumbState extends State<SafeboxFileThumb> {
  Uint8List? _octets;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  @override
  void didUpdateWidget(covariant SafeboxFileThumb old) {
    super.didUpdateWidget(old);
    if (old.file.id != widget.file.id) _charger();
  }

  void _charger() {
    final cache = context.read<SafeboxController>().previews;
    _octets = cache.peek(widget.file.id);
    if (_octets != null || widget.file.previewUrl == null) return;
    cache.load(widget.file).then((b) {
      if (mounted && b != null) setState(() => _octets = b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final fond = Container(
      width: widget.fill ? null : widget.size,
      height: widget.fill ? null : widget.size,
      decoration: BoxDecoration(color: context.semantic.brandContainer, borderRadius: AppRadius.brSm),
      child: _octets == null
          ? Icon(safeboxFileIcon(widget.file), color: context.colors.primary, size: widget.fill ? AppIconSize.lg : AppIconSize.md)
          : ClipRRect(
              borderRadius: AppRadius.brSm,
              child: Image.memory(_octets!, fit: BoxFit.cover, gaplessPlayback: true),
            ),
    );
    if (widget.file.family != SafeboxFamily.videos || _octets == null) return fond;
    return Stack(
      fit: widget.fill ? StackFit.expand : StackFit.loose,
      alignment: Alignment.center,
      children: [
        fond,
        const Icon(Icons.play_circle_fill, color: Colors.white70, size: 28),
      ],
    );
  }
}

/// « 7,4 Go utilisés sur 10 Go », avec la barre.
class SafeboxQuotaBar extends StatelessWidget {
  const SafeboxQuotaBar({super.key, required this.quota});
  final SafeboxQuota quota;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ratio = quota.ratio;
    final couleur = ratio >= 0.95
        ? context.colors.error
        : ratio >= 0.8
            ? context.semantic.warning
            : context.colors.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.safeboxQuotaUsed(formatBytes(quota.usedBytes, l10n), formatBytes(quota.quotaBytes, l10n)),
          style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        AppSpacing.vGapSm,
        ClipRRect(
          borderRadius: AppRadius.brPill,
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 8,
            color: couleur,
            backgroundColor: context.colors.surfaceContainerHighest,
          ),
        ),
        AppSpacing.vGapXs,
        Text(
          [
            l10n.safeboxFreeSpace(formatBytes(quota.freeBytes, l10n)),
            if (quota.trashBytes > 0) l10n.safeboxQuotaTrash(formatBytes(quota.trashBytes, l10n)),
          ].join(' · '),
          style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// Demande un nom (dossier ou fichier). Rend null si l'inscrit annule.
Future<String?> safeboxAskName(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',
  int maxLength = 80,
}) {
  final champ = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: champ,
        autofocus: true,
        maxLength: maxLength,
        decoration: InputDecoration(labelText: label),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel)),
        FilledButton(onPressed: () => Navigator.pop(ctx, champ.text.trim()), child: Text(action)),
      ],
    ),
  ).then((v) => v == null || v.isEmpty ? null : v);
}

Future<bool> safeboxConfirm(BuildContext context, {required String message, required String action, bool danger = true}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel)),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: ctx.colors.error) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok == true;
}

void safeboxSnack(BuildContext context, String message, {bool error = false}) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(message),
    backgroundColor: error ? context.colors.error : null,
  ));
}

/// Un message en bas avec plusieurs boutons (« Ouvrir », « Annuler »). Pris sur
/// le [messenger] : l'écran d'origine peut être fermé entre-temps.
void safeboxSnackActions(ScaffoldMessengerState messenger, String message, List<(String, VoidCallback)> actions) {
  if (!messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.xs, AppSpacing.xs),
      content: Builder(
        builder: (context) => Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Text(message, maxLines: 5, overflow: TextOverflow.ellipsis),
              ),
            ),
            for (final (label, action) in actions)
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: context.colors.inversePrimary,
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                ),
                onPressed: () {
                  messenger.hideCurrentSnackBar();
                  action();
                },
                child: Text(label),
              ),
          ],
        ),
      ),
    ));
}

/// Une erreur du coffre, en SnackBar. Un refus « réservé aux abonnés » (le
/// coffre est passé en lecture seule pendant que l'écran était ouvert) ouvre
/// plutôt le panneau qui l'explique, et la vue d'ensemble se relit : le
/// bandeau de la lecture seule apparaît.
void safeboxShowError(BuildContext context, Object e) {
  if (refusAlanyaPlus(e) != null) {
    afficherErreur(context, e, domaine: ErrorDomain.media);
    unawaited(context.read<SafeboxController>().refreshOverview());
    return;
  }
  safeboxSnack(context, presenterErreur(context.l10n, e, domaine: ErrorDomain.media), error: true);
}

/// Coffre en lecture seule (lot 4 du serveur, 31/12/2026) : l'essai
/// Découverte est fini et aucun abonnement ne court. Consulter, télécharger,
/// ranger et supprimer restent permis ; ajouter (un fichier du téléphone,
/// « Garder » un partage, écrire un commentaire) est refusé par le serveur
/// (403 `SUBSCRIPTION_REQUIRED`, `feature: "safebox_write"`).
///
/// Vrai si l'on peut ajouter. Sinon ouvre le panneau qui dit pourquoi (sans
/// prix ni lien d'achat dans la version des stores) et rend faux, avant que
/// l'inscrit choisisse des fichiers pour rien. Vue d'ensemble pas encore
/// chargée : laisse faire, le serveur tranchera.
bool safeboxPeutAjouter(BuildContext context) {
  final coffre = context.read<SafeboxController>();
  if (!coffre.readOnly) return true;
  // Un abonnement pris entre-temps sur le site rouvre le coffre : la vue
  // d'ensemble se relit, l'essai suivant passe.
  unawaited(coffre.refreshOverview());
  unawaited(showPaywall(context, PlusFeature.safeboxWrite));
  return false;
}

/// Une vidéo en H.265 envoyée dans des discussions dont un membre ne lit pas
/// ce format (décision du 24/10/2026) : elle n'est pas reconvertie, on
/// prévient. Vrai pour envoyer.
Future<bool> confirmSafeboxHevcSend(BuildContext context, SafeboxFile file, List<int> conversationIds) async {
  final risque = await context.read<SafeboxController>().hevcUnreadableIn(file, conversationIds);
  if (!risque || !context.mounted) return true;
  final l10n = context.l10n;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.safeboxHevcWarningTitle),
      content: Text(l10n.safeboxHevcWarningBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
        ),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.safeboxHevcWarningSend)),
      ],
    ),
  );
  return ok == true;
}

/// Ce que sont devenus les envois d'un fichier : « Reçu par 3 sur 4 »,
/// « Reçu par tous » (on peut le supprimer sans priver personne), ou
/// « Envoyé dans 2 discussions » quand le serveur ne sait pas qui l'a reçu.
class SafeboxSentBadge extends StatelessWidget {
  const SafeboxSentBadge({super.key, required this.sent});
  final SafeboxSent sent;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tous = sent.receivedByAll;
    final texte = sent.received == null
        ? l10n.safeboxSendDone(sent.shares)
        : tous
            ? l10n.safeboxSentAll
            : l10n.safeboxSentReceived(sent.received!, sent.recipients);
    final couleur = tous ? context.semantic.success : context.colors.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(tous ? Icons.done_all : Icons.send_outlined, size: 14, color: couleur),
        AppSpacing.hGapXs,
        Flexible(
          child: Text(texte, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall?.copyWith(color: couleur)),
        ),
      ],
    );
  }
}

/// « Fichier endommagé » : son contenu a disparu chez l'hébergeur.
class SafeboxLostBadge extends StatelessWidget {
  const SafeboxLostBadge({super.key});

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.broken_image_outlined, size: 14, color: context.colors.error),
          AppSpacing.hGapXs,
          Text(context.l10n.safeboxFileLost, style: context.text.bodySmall?.copyWith(color: context.colors.error)),
        ],
      );
}

/// Une ligne qui rappelle le commentaire d'une photo dans la liste : le début
/// du texte, et la durée de l'audio s'il y en a un.
class SafeboxNoteLine extends StatelessWidget {
  const SafeboxNoteLine({super.key, required this.note});
  final SafeboxNote note;

  @override
  Widget build(BuildContext context) {
    final couleur = context.colors.onSurfaceVariant;
    final texte = note.text?.replaceAll('\n', ' ');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(note.audio != null && texte == null ? Icons.mic_none : Icons.chat_bubble_outline, size: 14, color: couleur),
        AppSpacing.hGapXs,
        if (texte != null)
          Flexible(
            child: Text(texte, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: context.text.bodySmall?.copyWith(color: couleur, fontStyle: FontStyle.italic)),
          ),
        if (note.audio != null) ...[
          if (texte != null) ...[AppSpacing.hGapXs, Icon(Icons.mic_none, size: 14, color: couleur)],
          Text(' ${note.audio!.durationLabel}', style: context.text.bodySmall?.copyWith(color: couleur)),
        ],
      ],
    );
  }
}
