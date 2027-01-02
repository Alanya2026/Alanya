// Adresses publiques (lot 7) : site alanyabox.com pour les pages et les liens
// fabriqués, ancien hôte encore lu, support lu dans le back-office.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:talky_flutter/core/config/app_niveau.dart';
import 'package:talky_flutter/core/config/legal_urls.dart';
import 'package:talky_flutter/core/services/groups/group_invite_link.dart';
import 'package:talky_flutter/core/services/stickers/sticker_share_link.dart';
import 'package:talky_flutter/core/services/support_contact.dart';
import 'package:talky_flutter/talky_api_client.dart';

void main() {
  group('LegalUrls', () {
    test('pages du site alanyabox.com, adresses propres', () {
      expect(LegalUrls.baseHost, 'https://alanyabox.com');
      expect(LegalUrls.termsOfService, 'https://alanyabox.com/app/conditions');
      expect(LegalUrls.privacyPolicy, 'https://alanyabox.com/app/confidentialite');
      expect(LegalUrls.openSourceLicenses, 'https://alanyabox.com/app/licences');
      expect(LegalUrls.helpCenter, 'https://alanyabox.com/app/aide');
      expect(LegalUrls.androidDownload, 'https://alanyabox.com/android');
      expect(LegalUrls.desktopVault, 'https://alanyabox.com/app/coffre');
      expect(kLienApkParDefaut, LegalUrls.androidDownload);
    });

    test('liens lus : le site et l\'ancien nom, rien d\'autre', () {
      expect(LegalUrls.linkHosts, {'alanyabox.com', 'www.alanya237.com'});
    });

    test('l\'API ne change pas d\'hôte', () {
      expect(TalkyApiClient.baseUrl, 'https://private.alanya.cloud/api');
    });
  });

  group('liens fabriqués et lus', () {
    const groupe = 'K7mQ2pVt9LwR4hZc';
    const pack = 'AbCdEfGh_-0123456789xYzQ';

    test('pack : fabriqué sur alanyabox.com, relu', () {
      final lien = StickerShareLink.build(pack);
      expect(lien, 'https://alanyabox.com/s/$pack');
      expect(StickerShareLink.parse(lien), pack);
    });

    test('groupe : les deux hôtes, et seulement eux', () {
      expect(GroupInviteLink.parse('Rejoins : https://alanyabox.com/g/$groupe !'), groupe);
      expect(GroupInviteLink.parse('https://www.alanya237.com/g/$groupe'), groupe);
      for (final u in [
        'https://www.alanyabox.com/g/$groupe',
        'https://alanyabox.com.evil.example/g/$groupe',
        'https://alanya237.com/g/$groupe',
        'https://user@alanyabox.com/g/$groupe',
        'https://alanyabox.com:8443/g/$groupe',
        'https://alanyabox.com/s/$groupe',
      ]) {
        expect(GroupInviteLink.fromUri(Uri.parse(u)), isNull, reason: u);
      }
    });
  });

  group('SupportContact', () {
    setUp(SupportContact.oublier);

    MockClient serveur(int statut, Object corps, {List<Uri>? appels}) => MockClient((req) async {
          appels?.add(req.url);
          return http.Response.bytes(
            utf8.encode(corps is String ? corps : jsonEncode(corps)),
            statut,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

    test('adresse lue dans le contenu public du site, gardée pour la session', () async {
      final appels = <Uri>[];
      final client = serveur(200, {
        'reglages': {'supportEmail': ' aide@exemple.test ', 'achatOuvert': false},
      }, appels: appels);
      expect(await SupportContact.adresse(client: client), 'aide@exemple.test');
      expect(await SupportContact.adresse(client: client), 'aide@exemple.test');
      expect(appels, [Uri.parse('https://private.alanya.cloud/api/site/contenu')]);
    });

    test('mailto avec sujet', () {
      final uri = SupportContact.cible('aide@exemple.test');
      expect(uri.scheme, 'mailto');
      expect(uri.path, 'aide@exemple.test');
      expect(uri.queryParameters['subject'], 'Support AlanyaBox');
    });

    test('illisible : centre d\'aide du site, nouvel essai au prochain appui', () async {
      final cas = <MockClient>[
        serveur(503, {'error': 'x'}),
        serveur(200, 'pas du json'),
        serveur(200, ['liste']),
        serveur(200, {'reglages': null}),
        serveur(200, {'reglages': {'supportEmail': 42}}),
        serveur(200, {'reglages': {'supportEmail': 'pas une adresse'}}),
        serveur(200, {'reglages': {'supportEmail': 'a@b.c<script>'}}),
        MockClient((_) async => throw http.ClientException('hors ligne')),
      ];
      for (final client in cas) {
        expect(await SupportContact.adresse(client: client), isNull);
      }
      expect(SupportContact.cible(null), Uri.parse('https://alanyabox.com/app/aide'));
      final ok = serveur(200, {'reglages': {'supportEmail': 'aide@exemple.test'}});
      expect(await SupportContact.adresse(client: ok), 'aide@exemple.test');
    });
  });
}
