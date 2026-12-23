// Course du démarrage : un renouvellement du jeton pose le neuf en mémoire,
// puis met du temps à le réécrire dans le stockage sécurisé (Keystore). Une
// relecture du stockage pendant ce temps ne doit pas remettre l'ancien sous
// les appels qui rejouent — sur le Redmi, ils finissaient tous en
// « Session expirée » juste avant que la session soit restaurée.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talky_flutter/core/services/storage_service.dart';
import 'package:talky_flutter/talky_api_client.dart';

/// Stockage sécurisé en mémoire dont on retient les écritures à volonté,
/// comme un Keystore lent.
class _CoffreLent extends Fake implements FlutterSecureStorage {
  _CoffreLent(this.valeurs);

  final Map<String, String> valeurs;
  Completer<void>? retenue;
  int ecrituresCommencees = 0;

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      valeurs[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    ecrituresCommencees++;
    final r = retenue;
    if (r != null) await r.future;
    if (value == null) {
      valeurs.remove(key);
    } else {
      valeurs[key] = value;
    }
  }
}

Future<void> _attendre(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(condition(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _CoffreLent coffre;
  late List<String> vus;
  late int renouvellements;

  TalkyApiClient client() {
    final api = TalkyApiClient(
      client: MockClient((req) async {
        final jeton = req.headers['Authorization'] ?? '';
        vus.add('${req.url.path} $jeton');
        if (req.url.path.endsWith('/auth/refresh')) {
          renouvellements++;
          return http.Response(
            jsonEncode({'accessToken': 'neuf', 'refreshToken': 'r2'}),
            200,
          );
        }
        if (jeton == 'Bearer neuf') return http.Response('{"alanyaID":10}', 200);
        return http.Response('{"error":"expiré","code":"TOKEN_EXPIRED"}', 401);
      }),
      storage: StorageService(secureStorage: coffre),
    );
    return api
      ..setToken('vieux')
      ..setRefreshToken('r1');
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    coffre = _CoffreLent({'access_token': 'vieux', 'refresh_token': 'r1'});
    vus = [];
    renouvellements = 0;
  });

  test('relecture du stockage pendant l’écriture du jeton neuf : il reste en mémoire', () async {
    final api = client();
    coffre.retenue = Completer<void>();

    // Un écran demande son profil avec le jeton expiré : 401, renouvellement,
    // puis écriture du neuf, retenue.
    final profil = api.getMe();
    await _attendre(() => coffre.ecrituresCommencees > 0);
    expect(api.accessToken, 'neuf');

    // La validation de session relit le stockage, qui tient encore l'ancien.
    final restauree = api.refreshSessionFromStorage();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(api.accessToken, 'neuf', reason: 'l’ancien jeton ne doit pas revenir');

    coffre.retenue!.complete();
    expect(await profil, {'alanyaID': 10});
    expect(await restauree, isTrue);
    expect(api.accessToken, 'neuf');
    expect(coffre.valeurs['access_token'], 'neuf');
    expect(renouvellements, 1, reason: 'la relecture rejoint le renouvellement en cours');
  });

  test('relecture après un renouvellement terminé : rien d’écrasé, pas de second renouvellement', () async {
    final api = client();
    final generation = api.generationJetons;
    final restauree = api.refreshSessionFromStorage();
    // Renouvelé par un autre appel pendant la lecture.
    api.setToken('neuf');
    expect(await restauree, isTrue);
    expect(api.generationJetons, greaterThan(generation));
    expect(api.accessToken, 'neuf');
    expect(renouvellements, 0);
  });

  test('401 alors que le jeton a déjà été renouvelé entre-temps : on rejoue sans renouveler', () async {
    final lent = Completer<void>();
    var premier = true;
    final api = TalkyApiClient(
      client: MockClient((req) async {
        final jeton = req.headers['Authorization'] ?? '';
        vus.add('${req.url.path} $jeton');
        if (req.url.path.endsWith('/auth/refresh')) {
          renouvellements++;
          return http.Response(jsonEncode({'accessToken': 'autre', 'refreshToken': 'r3'}), 200);
        }
        if (premier) {
          premier = false;
          await lent.future;
        }
        if (jeton == 'Bearer neuf') return http.Response('{"alanyaID":10}', 200);
        return http.Response('{"code":"TOKEN_EXPIRED"}', 401);
      }),
      storage: StorageService(secureStorage: coffre),
    )
      ..setToken('vieux')
      ..setRefreshToken('r1');

    final profil = api.getMe();
    await _attendre(() => vus.isNotEmpty);
    api.setToken('neuf'); // un autre appel vient de renouveler
    lent.complete();

    expect(await profil, {'alanyaID': 10});
    expect(renouvellements, 0);
    expect(vus, ['/api/auth/me Bearer vieux', '/api/auth/me Bearer neuf']);
  });

  test('déconnexion pendant la relecture : la session ne ressuscite pas', () async {
    final api = client();
    final restauree = api.refreshSessionFromStorage();
    api.logout();
    expect(await restauree, isFalse);
    expect(api.accessToken, isNull);
    expect(api.currentRefreshToken, isNull);
  });
}
