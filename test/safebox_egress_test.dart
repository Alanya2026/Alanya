// Budget de sortie du coffre (13/12/2026) : la phrase du refus, avec l'heure
// de reprise, et la relecture d'un fichier reçu depuis Téléchargements sans
// le retélécharger chez MEGA.

import 'dart:io';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talky_flutter/core/errors/app_error.dart';
import 'package:talky_flutter/core/errors/error_presenter.dart';
import 'package:talky_flutter/core/services/safebox/safebox_received_files.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/talky_api_client.dart';

void main() {
  final fr = lookupAppLocalizations(const Locale('fr'));
  final en = lookupAppLocalizations(const Locale('en'));
  final zh = lookupAppLocalizations(const Locale('zh'));

  String presenter(AppLocalizations l10n, Object e) =>
      presenterErreur(l10n, e, domaine: ErrorDomain.media, journaliser: false, avecDiagnostic: false);

  TalkyException refus(String code, {Object? retryAt}) =>
      TalkyException('limite', 429, code: code, details: {'code': code, 'retryAt': retryAt, 'limitBytes': 10});

  group('phrase du refus', () {
    test('fichier trop demandé : la phrase dit quand réessayer', () {
      final demain = DateTime.now().add(const Duration(hours: 23, minutes: 59));
      final texte = presenter(fr, refus('SAFEBOX_FILE_EGRESS_LIMIT', retryAt: demain.toUtc().toIso8601String()));
      expect(texte, startsWith('Ce fichier a été très téléchargé aujourd\'hui. Réessayez '));
      expect(texte, contains(':'), reason: 'une heure');
      expect(texte, isNot(contains('limite')), reason: 'jamais la prose du serveur');
    });

    test('expéditeur au bout de son budget', () {
      expect(presenter(en, refus('SAFEBOX_SENDER_EGRESS_LIMIT')),
          "This sender's shares have reached today's limit. Try again later.");
      expect(presenter(zh, refus('SAFEBOX_SENDER_EGRESS_LIMIT')), '该发送者今天的分享已达下载上限，请稍后再试。');
    });

    test('compte au bout de son budget personnel', () {
      expect(presenter(fr, refus('SAFEBOX_PERSONAL_EGRESS_LIMIT')),
          "Vous avez beaucoup téléchargé depuis le coffre aujourd'hui. Réessayez plus tard.");
      expect(presenter(en, refus('SAFEBOX_PERSONAL_EGRESS_LIMIT')),
          "You've downloaded a lot from your SafeBox today. Try again later.");
    });

    test('limite du mois (21/12/2026) : la date du 1er, ses fichiers restent', () {
      final e = TalkyException('limite', 429, code: 'SAFEBOX_MONTHLY_EGRESS_LIMIT', details: {
        'code': 'SAFEBOX_MONTHLY_EGRESS_LIMIT',
        'resetsAt': DateTime(2027, 1, 1, 12).toUtc().toIso8601String(),
      });
      final texte = presenter(fr, e);
      expect(texte, startsWith('Vous avez atteint votre limite de téléchargement du mois. Elle se réinitialise le '));
      expect(texte, endsWith('Vos propres fichiers restent disponibles.'));
      expect(texte, anyOf(contains('janvier'), contains('01/01')));
      expect(presenter(en, TalkyException('limite', 429, code: 'SAFEBOX_MONTHLY_EGRESS_LIMIT', details: const {})),
          "You've reached your monthly download limit. Your own files stay available.");
    });

    test('3 téléchargements par partage et par jour (21/12/2026)', () {
      final e = TalkyException('limite', 429, code: 'SAFEBOX_DOWNLOAD_LIMIT', details: const {'code': 'SAFEBOX_DOWNLOAD_LIMIT', 'limit': 3});
      expect(presenter(fr, e), "Vous avez déjà téléchargé ce partage 3 fois aujourd'hui. Réessayez plus tard.");
      expect(presenter(en, e), "You've already downloaded this share 3 times today. Try again later.");
      final une = TalkyException('limite', 429, code: 'SAFEBOX_DOWNLOAD_LIMIT', details: const {'limit': 1});
      expect(presenter(en, une), "You've already downloaded this share once today. Try again later.");
    });

    test('aujourd\'hui, demain, ou plus tard', () {
      final maintenant = DateTime(2026, 12, 13, 10, 0);
      expect(safeboxRetryWhen(fr, DateTime(2026, 12, 13, 18, 5).toUtc().toIso8601String(), now: maintenant), 'à 18:05');
      expect(safeboxRetryWhen(fr, DateTime(2026, 12, 14, 9, 30).toUtc().toIso8601String(), now: maintenant),
          'demain à 09:30');
      expect(safeboxRetryWhen(en, DateTime(2026, 12, 14, 9, 30).toUtc().toIso8601String(), now: maintenant),
          'tomorrow at 09:30');
      expect(safeboxRetryWhen(fr, null, now: maintenant), 'plus tard');
      expect(safeboxRetryWhen(fr, 'pas une date', now: maintenant), 'plus tard');
    });
  });

  group('relire un fichier reçu depuis Téléchargements', () {
    late Directory tmp;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmp = await Directory.systemTemp.createTemp('coffre_recus_test');
    });
    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('adresse content:// : copie locale une fois, réutilisée, effacée en quittant', () async {
      var copies = 0;
      final recus = SafeboxReceivedFiles(
        publish: (path, name, mime, subdir) async => 'content://media/external/downloads/42',
        exists: (_) async => true,
        copy: (location, dest) async {
          copies += 1;
          await File(dest).create(recursive: true);
          await File(dest).writeAsBytes(List.filled(5, 1));
          return true;
        },
        cacheDir: () async => Directory('${tmp.path}/copies'),
      );
      final source = File('${tmp.path}/film.mp4')..writeAsBytesSync(List.filled(5, 1));
      await recus.publish(source, shareId: 7, name: 'film.mp4', family: SafeboxFamily.videos);

      final f = await recus.readable(7, name: 'film.mp4', size: 5);
      expect(f, isNotNull);
      expect(await f!.length(), 5);
      await recus.readable(7, name: 'film.mp4', size: 5);
      expect(copies, 1, reason: 'la copie déjà faite resert');

      await recus.releaseReadableCopies();
      expect(await Directory('${tmp.path}/copies').exists(), isFalse);
    });

    test('chemin ordinaire : rendu tel quel, sans copie', () async {
      final source = File('${tmp.path}/acte.pdf')..writeAsBytesSync(List.filled(3, 2));
      final recus = SafeboxReceivedFiles(
        publish: (path, name, mime, subdir) async => path,
        copy: (_, __) async => fail('pas de copie pour un chemin'),
        cacheDir: () async => Directory('${tmp.path}/copies'),
      );
      await recus.publish(source, shareId: 8, name: 'acte.pdf', family: SafeboxFamily.documents);
      expect((await recus.readable(8, name: 'acte.pdf', size: 3))!.path, source.path);
    });

    test('rien dans Téléchargements, ou copie impossible : null (on passera par MEGA)', () async {
      final recus = SafeboxReceivedFiles(
        publish: (path, name, mime, subdir) async => 'content://x/1',
        exists: (_) async => true,
        copy: (_, __) async => false,
        cacheDir: () async => Directory('${tmp.path}/copies'),
      );
      expect(await recus.readable(9, name: 'a.jpg', size: 1), isNull);
      await recus.publish(File('${tmp.path}/a.jpg')..writeAsBytesSync([1]), shareId: 9, name: 'a.jpg', family: SafeboxFamily.photos);
      expect(await recus.readable(9, name: 'a.jpg', size: 1), isNull);
    });
  });
}
