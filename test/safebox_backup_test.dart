import 'dart:async';
import 'dart:io';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talky_flutter/core/services/safebox/safebox_backup_background.dart';

/// Lot 10 : la sauvegarde automatique, sans téléphone ni serveur.
void main() {
  late Directory dossier;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dossier = await Directory.systemTemp.createTemp('coffre_sauvegarde');
  });
  tearDown(() => dossier.delete(recursive: true));

  Future<File> fichier(String nom, int taille, {int graine = 1}) async {
    final f = File('${dossier.path}/$nom');
    await f.writeAsBytes(Uint8List.fromList(List<int>.generate(taille, (i) => (i * graine) % 251)));
    return f;
  }

  group('réglages', () {
    test('par défaut : photos, vidéos, documents, Wi-Fi, charge ; aller-retour', () async {
      const d = SafeboxBackupSettings();
      expect(d.enabled, isFalse);
      expect(d.families, {SafeboxFamily.photos, SafeboxFamily.videos, SafeboxFamily.documents});
      expect(d.wifiOnly && d.chargingOnly, isTrue);
      expect(d.qualityOf(SafeboxFamily.documents), SafeboxQuality.original);
      final s = d.copyWith(
        enabled: true,
        galleryFolders: {'camera'},
        documentFolders: const [SafeboxDocumentFolder(uri: 'content://x', name: 'Docs')],
        since: DateTime.utc(2026, 10, 26),
        quality: {SafeboxFamily.videos: SafeboxQuality.hd, SafeboxFamily.documents: SafeboxQuality.compressed},
        wifiOnly: false,
      );
      await s.save();
      final relu = await SafeboxBackupSettings.load();
      expect(relu.enabled, isTrue);
      expect(relu.galleryFolders, {'camera'});
      expect(relu.documentFolders.single.name, 'Docs');
      expect(relu.since, DateTime.utc(2026, 10, 26));
      expect(relu.qualityOf(SafeboxFamily.videos), SafeboxQuality.hd);
      expect(relu.qualityOf(SafeboxFamily.documents), SafeboxQuality.original, reason: 'documents toujours tels quels');
      expect(relu.wifiOnly, isFalse);
      expect(relu.copyWith(clearSince: true).since, isNull);
      // 11/11/2026 : retirer du téléphone, décoché par défaut, 30 jours.
      expect([d.removeFromPhone, d.removeAfterDays], [false, 30]);
      await s.copyWith(removeFromPhone: true, removeAfterDays: 7).save();
      final retrait = await SafeboxBackupSettings.load();
      expect([retrait.removeFromPhone, retrait.removeAfterDays], [true, 7]);
    });

    // 07/12/2026 : la tâche de fond ne se réveille que téléphone branché
    // quand rien ne peut partir sur batterie.
    test('rien ne part hors de la charge : seulement si tout est en HD ou Compressé', () {
      const hd = {SafeboxFamily.photos: SafeboxQuality.hd, SafeboxFamily.videos: SafeboxQuality.compressed};
      const s = SafeboxBackupSettings(families: {SafeboxFamily.photos, SafeboxFamily.videos}, quality: hd);
      expect(s.waitsForCharging, isTrue);
      expect(s.copyWith(chargingOnly: false).waitsForCharging, isFalse);
      expect(s.copyWith(quality: {SafeboxFamily.photos: SafeboxQuality.hd}).waitsForCharging, isFalse,
          reason: 'les vidéos en Original partent sur batterie');
      expect(s.copyWith(families: {SafeboxFamily.photos, SafeboxFamily.videos, SafeboxFamily.documents}).waitsForCharging,
          isFalse, reason: 'les documents partent toujours tels quels');
      expect(const SafeboxBackupSettings().waitsForCharging, isFalse);
    });
  });

  group('empreinte de l\'original', () {
    test('stable, et sensible au contenu, à la taille et à la fin du fichier', () async {
      final a = await fichier('a.jpg', 600 * 1024);
      final b = await fichier('b.jpg', 600 * 1024);
      final fpA = safeboxSourceFingerprintSync(a.path);
      expect(fpA, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(safeboxSourceFingerprintSync(b.path), fpA, reason: 'même contenu, même empreinte');
      // Un octet changé à la fin : une autre empreinte.
      final octets = await b.readAsBytes();
      octets[octets.length - 10] ^= 0xff;
      await b.writeAsBytes(octets);
      expect(safeboxSourceFingerprintSync(b.path), isNot(fpA));
      final petit = await fichier('p.pdf', 1000);
      expect(safeboxSourceFingerprintSync(petit.path), isNot(fpA));
      expect(await safeboxSourceFingerprint(a.path), fpA, reason: 'calculée hors du fil principal');
    });
  });

  group('estimations et formats', () {
    SafeboxDeviceItem photo(String k, int taille) => SafeboxDeviceItem(
          key: 'g:$k', name: '$k.jpg', family: SafeboxFamily.photos, size: taille, modified: DateTime(2026),
          width: 4000, height: 3000,
        );
    SafeboxDeviceItem video(String k, int taille, {double ms = 60000}) => SafeboxDeviceItem(
          key: 'g:$k', name: '$k.mp4', family: SafeboxFamily.videos, size: taille, modified: DateTime(2026),
          width: 1920, height: 1080, durationMs: ms,
        );

    test('nombre et poids par type et par format ; présélection Original si tout tient', () {
      final e = SafeboxBackupEstimate.of([photo('1', 5 << 20), photo('2', 5 << 20), video('3', 200 << 20)]);
      expect(e.countOf(SafeboxFamily.photos), 2);
      expect(e.bytesOf(SafeboxFamily.photos, SafeboxQuality.original), 10 << 20);
      expect(e.bytesOf(SafeboxFamily.videos, SafeboxQuality.hd), lessThan(200 << 20));
      expect(e.bytesOf(SafeboxFamily.photos, SafeboxQuality.compressed),
          lessThan(e.bytesOf(SafeboxFamily.photos, SafeboxQuality.hd)));
      final total = e.total((_) => SafeboxQuality.original);
      expect(safeboxBackupPreselect(e, total), SafeboxQuality.original);
      expect(safeboxBackupPreselect(e, total - 1), SafeboxQuality.hd);
    });

    test('une vidéo de plus de 1 Go en Original passe en HD', () {
      expect(safeboxBackupQualityFor(video('v', 2 << 30), SafeboxQuality.original, 1 << 30), SafeboxQuality.hd);
      expect(safeboxBackupQualityFor(video('v', 100 << 20), SafeboxQuality.original, 1 << 30), SafeboxQuality.original);
      expect(safeboxBackupQualityFor(photo('p', 2 << 30), SafeboxQuality.original, 1 << 30), SafeboxQuality.original);
    });

    test('dossiers cochés d\'office : appareil photo et WhatsApp', () {
      bool coche(String n) => SafeboxDeviceFolder(id: n, name: n, count: 1).checkedByDefault;
      expect(coche('Camera'), isTrue);
      expect(coche('WhatsApp Images'), isTrue);
      expect(coche('Screenshots'), isFalse);
      expect(coche('Download'), isFalse);
    });
  });

  group('le moteur', () {
    late _FauxTelephone tel;
    late _FauxServeur srv;
    late _Memoire store;
    late List<SafeboxBackupUpload> envoyes;
    int? libre;
    var enCharge = true;

    SafeboxBackupEngine moteur() => SafeboxBackupEngine(
          device: tel,
          api: srv,
          enqueue: (u) async {
            envoyes.add(u);
            return 'job${envoyes.length}';
          },
          freeSpace: () async => libre,
          maxFileBytes: () => 1 << 30,
          charging: () async => enCharge,
          store: store,
        );

    setUp(() {
      tel = _FauxTelephone();
      srv = _FauxServeur();
      store = _Memoire();
      envoyes = [];
      libre = 1 << 30;
      enCharge = true;
    });

    const reglages = SafeboxBackupSettings(
      enabled: true,
      families: {SafeboxFamily.photos, SafeboxFamily.videos, SafeboxFamily.documents},
      galleryFolders: {'camera'},
    );

    Future<SafeboxDeviceItem> ajouter(String id, String nom, SafeboxFamily f, int taille,
        {String dossierPhone = 'camera', int graine = 1, DateTime? modifie}) async {
      final file = await fichier(nom, taille, graine: graine);
      final it = SafeboxDeviceItem(
        key: 'g:$id', name: nom, family: f, size: -1, modified: modifie ?? DateTime(2026, 10, 1), folder: dossierPhone,
        width: 4000, height: 3000,
      );
      tel.ajouter(it, file, dossierPhone);
      return it;
    }

    test('déjà là, supprimé du coffre, ailleurs, neuf : seul le neuf part ; rien au passage suivant', () async {
      await ajouter('1', 'deja.jpg', SafeboxFamily.photos, 1000, graine: 1);
      await ajouter('2', 'supprimee.jpg', SafeboxFamily.photos, 1000, graine: 2);
      await ajouter('3', 'album.jpg', SafeboxFamily.photos, 1000, graine: 3);
      await ajouter('4', 'neuve.jpg', SafeboxFamily.photos, 1000, graine: 4);
      await ajouter('5', 'autre.jpg', SafeboxFamily.photos, 1000, dossierPhone: 'screenshots', graine: 5);
      Future<String> fp(String nom) => safeboxSourceFingerprint('${dossier.path}/$nom');
      srv.etats[await fp('deja.jpg')] = SafeboxBackupCheck.saved;
      srv.etats[await fp('supprimee.jpg')] = SafeboxBackupCheck.skip;
      srv.etats[await fp('album.jpg')] = SafeboxBackupCheck.elsewhere;

      final m = moteur();
      final r = await m.run(reglages);
      expect(r.seen, 4, reason: 'les captures d\'écran ne sont pas retenues');
      expect([r.alreadySaved, r.skipped, r.queued], [2, 1, 1]);
      expect(envoyes.single.item.name, 'neuve.jpg');
      expect(envoyes.single.quality, SafeboxQuality.original);
      expect(envoyes.single.fp, await fp('neuve.jpg'));
      expect(envoyes.single.item.size, 1000, reason: 'mesuré à l\'ouverture');
      expect(srv.liens, [true], reason: 'ajout sans copie à Photos demandé');
      final faits = await m.records();
      expect(faits['g:2']!.state, SafeboxBackupState.skip);
      expect(faits['g:4']!.state, SafeboxBackupState.queued);

      final r2 = await m.run(reglages);
      expect(r2.queued, 0);
      expect(srv.appels, 1, reason: 'le téléphone se souvient de ce qu\'il a vu');

      // L'envoi arrive : sauvegardé. Le fichier change sur le téléphone : revu.
      await m.markSaved('g:4');
      expect((await m.records())['g:4']!.state, SafeboxBackupState.saved);
      tel.toucher('g:4');
      await m.run(reglages);
      expect(srv.appels, 2);
    });

    test('compresser seulement pendant la charge ; espace plein', () async {
      await ajouter('1', 'v.mp4', SafeboxFamily.videos, 2000);
      final hd = reglages.copyWith(quality: {SafeboxFamily.videos: SafeboxQuality.hd});
      enCharge = false;
      final r = await moteur().run(hd);
      expect(r.waitingCharge, 1);
      expect(envoyes, isEmpty);
      expect(await moteur().records(), isEmpty, reason: 'repris au passage suivant');
      // 07/12/2026 : sur batterie, ni lu ni demandé au serveur.
      expect(tel.ouvertures, 0);
      expect(srv.appels, 0);
      enCharge = true;
      expect((await moteur().run(hd)).queued, 1);

      await ajouter('2', 'grosse.jpg', SafeboxFamily.photos, 5000, graine: 9);
      libre = 100;
      final plein = await moteur().run(reglages);
      expect(plein.stop, SafeboxBackupStop.spaceFull);
      expect(envoyes, hasLength(1), reason: 'rien de plus');
    });

    test('place qui manque : les plus récents d\'abord, un fichier trop gros ne bloque pas les petits', () async {
      // Ajoutés dans le désordre, et dans deux dossiers du téléphone.
      await ajouter('1', 'ancienne.jpg', SafeboxFamily.photos, 1000, graine: 1, modifie: DateTime(2026, 10, 1));
      await ajouter('2', 'grosse-recente.jpg', SafeboxFamily.photos, 5000, graine: 2, modifie: DateTime(2026, 10, 9));
      await ajouter('3', 'moyenne.jpg', SafeboxFamily.photos, 1000,
          graine: 3, modifie: DateTime(2026, 10, 5), dossierPhone: 'whatsapp');
      final deuxDossiers = reglages.copyWith(galleryFolders: {'camera', 'whatsapp'});

      // De quoi loger une seule petite : la plus récente des deux.
      libre = 1500;
      final r = await moteur().run(deuxDossiers);
      expect(envoyes.map((u) => u.item.name), ['moyenne.jpg']);
      expect(r.noRoom, 2);
      expect(r.stop, SafeboxBackupStop.spaceFull);

      // De la place pour les deux petites, pas pour la grosse : les petites partent.
      envoyes.clear();
      await store.save({});
      libre = 2500;
      final r2 = await moteur().run(deuxDossiers);
      expect(envoyes.map((u) => u.item.name), ['moyenne.jpg', 'ancienne.jpg']);
      expect(r2.noRoom, 1);
      expect(r2.stop, SafeboxBackupStop.spaceFull, reason: 'la grosse ne tient toujours pas');

      // Tout tient : plus d'« espace plein ».
      envoyes.clear();
      await store.save({});
      libre = 1 << 20;
      final r3 = await moteur().run(deuxDossiers);
      expect(envoyes.map((u) => u.item.name), ['grosse-recente.jpg', 'moyenne.jpg', 'ancienne.jpg']);
      expect(r3.stop, SafeboxBackupStop.none);
    });

    test('désactivée, ou sans accès à la galerie : rien', () async {
      await ajouter('1', 'a.jpg', SafeboxFamily.photos, 10);
      expect((await moteur().run(reglages.copyWith(enabled: false))).stop, SafeboxBackupStop.disabled);
      tel.acces = SafeboxMediaAccess.denied;
      expect((await moteur().run(reglages)).stop, SafeboxBackupStop.noAccess);
      expect(envoyes, isEmpty);
    });

    // 07/12/2026 : aussi en HD ou Compressé (avant : Original seulement),
    // signalés à l'inscrit.
    test('« Libérer la mémoire » : ce qui est arrivé dans le coffre, en Original comme en HD', () async {
      await ajouter('1', 'orig.jpg', SafeboxFamily.photos, 1000, graine: 1);
      await ajouter('2', 'hd.mp4', SafeboxFamily.videos, 1000, graine: 2);
      final m = moteur();
      await m.run(reglages.copyWith(quality: {SafeboxFamily.videos: SafeboxQuality.hd}));
      expect(await m.freeable(reglages), isEmpty, reason: 'pas encore arrivés');
      await m.markSaved('g:1');
      final liberables = await m.freeable(reglages);
      expect(liberables.map((i) => i.key), ['g:1'], reason: 'la vidéo HD est encore en route');
      await m.markSaved('g:2');
      final tous = await m.freeable(reglages);
      expect(tous.map((i) => i.key), unorderedEquals(['g:1', 'g:2']));
      expect(await m.lighterKeys(tous), {'g:2'}, reason: 'la HD est signalée');
      expect(await m.free(tous), unorderedEquals(['g:1', 'g:2']));
    });

    // 11/11/2026 : un passage enregistrait sa copie de la liste par-dessus
    // les « arrivé » notés entre-temps (4 photos sur 5 restaient « en cours »).
    test('arrivés pendant le passage : tous notés dans le coffre, tous libérables', () async {
      for (var i = 0; i < 5; i += 1) {
        await ajouter('$i', 'p$i.jpg', SafeboxFamily.photos, 1000 + i, graine: i + 3, modifie: DateTime(2026, 11, 1, 10, i));
      }
      late SafeboxBackupEngine m;
      m = SafeboxBackupEngine(
        device: tel,
        api: srv,
        // Petite photo : l'envoi se termine avant la fin du lot.
        enqueue: (u) async {
          envoyes.add(u);
          unawaited(Future<void>.delayed(Duration.zero, () => m.markSaved(u.item.key)));
          return 'job${envoyes.length}';
        },
        freeSpace: () async => libre,
        maxFileBytes: () => 1 << 30,
        charging: () async => true,
        jobAlive: (_) async => false,
        store: store,
        batchSize: 2,
      );
      await m.run(reglages);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final faits = await m.records();
      expect(faits.values.map((r) => r.state).toSet(), {SafeboxBackupState.saved});
      expect(faits.length, 5);
      expect((await m.freeable(reglages)).length, 5);
      envoyes.clear();
      await m.run(reglages);
      expect(envoyes, isEmpty, reason: 'rien ne repart');
    });

    test('envoi perdu ou en échec : relancé, l\'ancien retiré, 3 essais au plus', () async {
      await ajouter('1', 'a.jpg', SafeboxFamily.photos, 1000);
      final vivants = <String>{};
      final retires = <String>[];
      SafeboxBackupEngine m2() => SafeboxBackupEngine(
            device: tel,
            api: srv,
            enqueue: (u) async {
              envoyes.add(u);
              final id = 'job${envoyes.length}';
              vivants.add(id);
              return id;
            },
            freeSpace: () async => libre,
            maxFileBytes: () => 1 << 30,
            charging: () async => true,
            jobAlive: (id) async => vivants.contains(id),
            discardJob: (id) async => retires.add(id),
            store: store,
          );
      await m2().run(reglages);
      expect(envoyes.length, 1);
      // Encore en route : rien ne repart.
      await m2().run(reglages);
      expect(envoyes.length, 1);
      // En échec : relancé, l'ancien envoi retiré.
      vivants.clear();
      await m2().run(reglages);
      expect(envoyes.length, 2);
      expect(retires, ['job1']);
      expect((await m2().pending(reglages)), isEmpty, reason: 'job2 en route');
      vivants.clear();
      await m2().run(reglages);
      expect(envoyes.length, 3);
      expect((await store.load())['g:1']!.attempts, 3);
      vivants.clear();
      await m2().run(reglages);
      expect(envoyes.length, 3, reason: 'trois essais : il attend qu\'il change');
      expect(await m2().pending(reglages), isEmpty);
      // Arrivé quand même (relancé à la main) : noté dans le coffre.
      await m2().markSaved('g:1');
      expect((await store.load())['g:1']!.state, SafeboxBackupState.saved);
    });

    // 07/12/2026 : la tâche de fond (une dizaine de minutes) ne commence plus
    // de compression qu'Android couperait.
    test('heure d\'arrêt : plus rien de neuf n\'est lu ni confié ; le reste au passage suivant', () async {
      await ajouter('1', 'a.jpg', SafeboxFamily.photos, 1000, graine: 1, modifie: DateTime(2026, 10, 3));
      await ajouter('2', 'b.jpg', SafeboxFamily.photos, 1000, graine: 2, modifie: DateTime(2026, 10, 2));
      await ajouter('3', 'c.jpg', SafeboxFamily.photos, 1000, graine: 3, modifie: DateTime(2026, 10, 1));
      // Déjà passée : rien n'est même ouvert.
      final r0 = await moteur().run(reglages, stopAt: DateTime.now().subtract(const Duration(seconds: 1)));
      expect(r0.queued, 0);
      expect(tel.ouvertures, 0);
      expect(await moteur().records(), isEmpty);
      // Atteinte pendant la première compression : la suivante n'est pas lancée.
      final lent = SafeboxBackupEngine(
        device: tel,
        api: srv,
        enqueue: (u) async {
          envoyes.add(u);
          await Future<void>.delayed(const Duration(milliseconds: 400));
          return 'job${envoyes.length}';
        },
        freeSpace: () async => libre,
        maxFileBytes: () => 1 << 30,
        charging: () async => true,
        store: store,
      );
      final r1 = await lent.run(reglages, stopAt: DateTime.now().add(const Duration(milliseconds: 200)));
      expect(r1.queued, 1);
      expect(envoyes.map((u) => u.item.name), ['a.jpg'], reason: 'les plus récents d\'abord');
      expect((await store.load()).keys, ['g:1'], reason: 'sa fiche est écrite');
      // Passage suivant, sans heure d'arrêt : les deux autres.
      await moteur().run(reglages);
      expect(envoyes.map((u) => u.item.name), ['a.jpg', 'b.jpg', 'c.jpg']);
    });

    // 15/12/2026 : l'application s'ouvre pendant un passage de fond, qui lui
    // rend la main entre deux fichiers (la compression en cours finit).
    test('arrêt demandé (application ouverte) : plus rien de neuf après le fichier en cours', () async {
      await ajouter('1', 'a.jpg', SafeboxFamily.photos, 1000, graine: 1, modifie: DateTime(2026, 10, 3));
      await ajouter('2', 'b.jpg', SafeboxFamily.photos, 1000, graine: 2, modifie: DateTime(2026, 10, 2));
      var appOuverte = false;
      final m = SafeboxBackupEngine(
        device: tel,
        api: srv,
        enqueue: (u) async {
          envoyes.add(u);
          appOuverte = true; // pendant la première compression
          return 'job${envoyes.length}';
        },
        freeSpace: () async => libre,
        maxFileBytes: () => 1 << 30,
        charging: () async => true,
        store: store,
        batchSize: 1,
      );
      final r = await m.run(reglages, shouldStop: () => appOuverte);
      expect(r.queued, 1);
      expect(envoyes.map((u) => u.item.name), ['a.jpg']);
    });

    // 07/12/2026 : « Tout annuler », retours d'un testeur.
    test('envoi annulé par l\'inscrit : ne repart pas de lui-même, « Les renvoyer » le relance', () async {
      await ajouter('1', 'a.jpg', SafeboxFamily.photos, 1000, graine: 1);
      await ajouter('2', 'b.jpg', SafeboxFamily.photos, 1000, graine: 2);
      final vivants = <String>{};
      SafeboxBackupEngine m2() => SafeboxBackupEngine(
            device: tel,
            api: srv,
            enqueue: (u) async {
              envoyes.add(u);
              final id = 'job${envoyes.length}';
              vivants.add(id);
              return id;
            },
            freeSpace: () async => libre,
            maxFileBytes: () => 1 << 30,
            charging: () async => true,
            jobAlive: (id) async => vivants.contains(id),
            store: store,
          );
      final m = m2();
      await m.run(reglages);
      expect(envoyes.length, 2);
      expect(m.progress.value!.total, 2);
      // « Tout annuler » : noté, puis les envois partent de la liste.
      await m.markCancelled(['g:1', 'g:2']);
      vivants.clear();
      expect(await m.cancelledCount(), 2);
      expect(m.progress.value!.total, 0, reason: 'hors du compte, la barre ne reste pas à mi-chemin');
      await m.run(reglages);
      expect(envoyes.length, 2, reason: 'rien ne repart de lui-même');
      expect(await m.pending(reglages), isEmpty);
      expect(m.progress.value!.complete, isTrue);
      // Modifié sur le téléphone : il repart comme un fichier neuf.
      tel.toucher('g:2');
      await m.run(reglages);
      expect(envoyes.map((u) => u.item.name), ['a.jpg', 'b.jpg', 'b.jpg']);
      expect(await m.cancelledCount(), 1);
      // « Les renvoyer » : repart au passage suivant, essais remis à zéro.
      expect(await m.resendCancelled(), 1);
      expect(await m.cancelledCount(), 0);
      await m.run(reglages);
      expect(envoyes.map((u) => u.item.name), ['a.jpg', 'b.jpg', 'b.jpg', 'a.jpg']);
      expect((await store.load())['g:1']!.attempts, 1);
    });

    test('annulé pendant le passage qui l\'envoie, avant que sa fiche soit écrite : reste annulé', () async {
      await ajouter('1', 'a.jpg', SafeboxFamily.photos, 1000, graine: 1);
      late SafeboxBackupEngine m;
      m = SafeboxBackupEngine(
        device: tel,
        api: srv,
        enqueue: (u) async {
          envoyes.add(u);
          // L'inscrit annule aussitôt confié, la fiche n'est pas encore écrite.
          await m.markCancelled([u.item.key]);
          return 'job${envoyes.length}';
        },
        freeSpace: () async => libre,
        maxFileBytes: () => 1 << 30,
        charging: () async => true,
        jobAlive: (_) async => false,
        store: store,
      );
      await m.run(reglages);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect((await store.load())['g:1']!.state, SafeboxBackupState.cancelled);
      await m.run(reglages);
      expect(envoyes.length, 1);
    });

    // 11/11/2026 : la barre de l'accueil et de la notification.
    test('progression : sur tous les fichiers retenus, elle ne recule jamais', () async {
      await ajouter('1', 'deja.jpg', SafeboxFamily.photos, 1000, graine: 1);
      await ajouter('2', 'a.jpg', SafeboxFamily.photos, 1000, graine: 2);
      await ajouter('3', 'b.jpg', SafeboxFamily.photos, 1000, graine: 3);
      srv.etats[await safeboxSourceFingerprint('${dossier.path}/deja.jpg')] = SafeboxBackupCheck.saved;
      final m = moteur();
      expect(m.progress.value, isNull, reason: 'rien avant le premier passage');
      final vus = <SafeboxBackupProgress>[];
      m.progress.addListener(() {
        if (m.progress.value case final p?) vus.add(p);
      });
      await m.run(reglages);
      expect(vus.first.listing, isTrue, reason: 'd\'abord la recherche des fichiers');
      expect(vus.any((p) => p.analysing && p.toCheck == 3), isTrue);
      final fin = m.progress.value!;
      expect([fin.total, fin.done, fin.remaining], [3, 1, 2]);
      expect(fin.listing || fin.analysing, isFalse);
      expect(fin.complete, isFalse);
      final faits = [for (final p in vus.where((p) => !p.listing)) p.done];
      for (var i = 1; i < faits.length; i += 1) {
        expect(faits[i], greaterThanOrEqualTo(faits[i - 1]));
      }
      await m.markSaved('g:2');
      await m.markSaved('g:2');
      expect(m.progress.value!.done, 2, reason: 'compté une seule fois');
      await m.markSaved('g:3');
      expect(m.progress.value!.complete, isTrue);
      expect((await m.run(reglages.copyWith(enabled: false))).stop, SafeboxBackupStop.disabled);
      expect(m.progress.value, isNull);
    });

    test('fichier illisible : hors du compte, la barre va au bout ; lisible, il revient', () async {
      await ajouter('1', 'a.jpg', SafeboxFamily.photos, 1000, graine: 1);
      await ajouter('2', 'cloud.jpg', SafeboxFamily.photos, 1000, graine: 2);
      tel.illisibles.add('g:2');
      final m = moteur();
      await m.run(reglages);
      expect([m.progress.value!.total, m.progress.value!.unreadable], [1, 1]);
      await m.markSaved('g:1');
      expect(m.progress.value!.complete, isTrue, reason: 'l\'illisible ne bloque plus la fin');
      // Au passage suivant, toujours illisible : la barre ne recule pas.
      await m.run(reglages);
      expect(m.progress.value!.complete, isTrue);
      tel.illisibles.clear();
      await m.run(reglages);
      expect([m.progress.value!.total, m.progress.value!.unreadable, m.progress.value!.remaining], [2, 0, 1]);
      expect(envoyes.map((u) => u.item.name), ['a.jpg', 'cloud.jpg']);
    });

    // 11/11/2026 : retirer du téléphone ce qui est sauvegardé. 07/12/2026 :
    // en HD aussi, signalé.
    test('à retirer : plus vieux que le délai, encore dans le coffre, HD signalée', () async {
      final maintenant = DateTime(2026, 11, 11);
      await ajouter('1', 'vieille.jpg', SafeboxFamily.photos, 1000, graine: 1, modifie: DateTime(2026, 9, 1));
      await ajouter('2', 'recente.jpg', SafeboxFamily.photos, 1000, graine: 2, modifie: DateTime(2026, 11, 9));
      await ajouter('3', 'hd.mp4', SafeboxFamily.videos, 1000, graine: 3, modifie: DateTime(2026, 9, 1));
      await ajouter('4', 'ancienne-appli.jpg', SafeboxFamily.photos, 1000, graine: 4, modifie: DateTime(2026, 9, 1));
      await ajouter('5', 'corbeille-coffre.jpg', SafeboxFamily.photos, 1000, graine: 5, modifie: DateTime(2026, 9, 1));
      Future<String> fp(String nom) => safeboxSourceFingerprint('${dossier.path}/$nom');
      // Déjà dans le coffre : le serveur dit en quelle qualité.
      for (final n in ['vieille.jpg', 'recente.jpg', 'corbeille-coffre.jpg']) {
        srv.etats[await fp(n)] = SafeboxBackupCheck.saved;
        srv.originaux[await fp(n)] = true;
      }
      srv.etats[await fp('hd.mp4')] = SafeboxBackupCheck.saved;
      srv.originaux[await fp('hd.mp4')] = false;
      srv.etats[await fp('ancienne-appli.jpg')] = SafeboxBackupCheck.saved; // qualité inconnue
      final m = moteur();
      await m.run(reglages);
      final faits = await m.records();
      expect(faits['g:1']!.quality, SafeboxQuality.original, reason: 'qualité dite par le serveur');
      expect(faits['g:3']!.quality, SafeboxQuality.hd);
      expect(faits['g:4']!.quality, isNull);

      final candidats = await m.freeable(reglages, olderThanDays: 30, now: maintenant);
      expect(candidats.map((i) => i.key), unorderedEquals(['g:1', 'g:3', 'g:4', 'g:5']),
          reason: 'la récente reste ; la HD et l\'inconnue partent aussi');
      expect(candidats.firstWhere((i) => i.key == 'g:1').size, 1000, reason: 'taille de la fiche');
      expect((await m.freeable(reglages, now: maintenant)).length, 5, reason: 'tout de suite : la récente aussi');

      // Juste avant : mise à la corbeille du coffre entre-temps.
      srv.etats[await fp('corbeille-coffre.jpg')] = SafeboxBackupCheck.skip;
      final surs = await m.confirmInVault(candidats);
      expect(surs.map((i) => i.key), unorderedEquals(['g:1', 'g:3', 'g:4']));
      expect(srv.liens.last, isFalse, reason: 'vérifier sans rien ajouter au coffre');
      expect((await m.records())['g:5']!.state, SafeboxBackupState.skip);
      expect(await m.lighterKeys(surs), {'g:3', 'g:4'}, reason: 'HD, et qualité inconnue : signalées');
      // Le serveur apprend la qualité de l'inconnue : notée.
      srv.originaux[await fp('ancienne-appli.jpg')] = true;
      expect((await m.confirmInVault(candidats)).map((i) => i.key), unorderedEquals(['g:1', 'g:3', 'g:4']));
      expect((await m.records())['g:4']!.quality, SafeboxQuality.original);
      expect(await m.lighterKeys(surs), {'g:3'});
      // Vers la corbeille du téléphone.
      expect(await m.free([candidats.first]), {'g:1'});
    });

    // 07/12/2026 (retours d'un testeur) : un dossier de documents contenait
    // des films .mkv, envoyés tels quels comme des documents.
    test('dossier de documents : un film y est une vidéo, un PDF reste document, un doublon part une fois', () async {
      const films = SafeboxDocumentFolder(uri: 'content://films', name: 'Films');
      Future<void> document(String nom, int taille, int graine) async =>
          tel.ajouter(SafeboxDeviceItem(key: 'd:${films.uri}/$nom', name: nom, family: SafeboxFamily.documents, size: taille,
              modified: DateTime(2026, 10, 1)), await fichier(nom, taille, graine: graine), films.uri);
      await document('film.mkv', 3000, 7);
      await document('rapport.pdf', 2000, 8);
      // Le même contenu dans la galerie et dans le dossier de documents.
      await ajouter('1', 'v.mp4', SafeboxFamily.videos, 5000, graine: 9);
      await document('copie.mp4', 5000, 9);
      SafeboxFamily ranger(String nom) => switch (nom.split('.').last) {
            'mkv' || 'mp4' => SafeboxFamily.videos,
            'jpg' => SafeboxFamily.photos,
            _ => SafeboxFamily.documents,
          };
      final m = SafeboxBackupEngine(
        device: tel,
        api: srv,
        enqueue: (u) async {
          envoyes.add(u);
          return 'job${envoyes.length}';
        },
        freeSpace: () async => libre,
        maxFileBytes: () => 1 << 30,
        charging: () async => enCharge,
        classify: ranger,
        store: store,
      );
      final s = reglages.copyWith(documentFolders: const [films], quality: {SafeboxFamily.videos: SafeboxQuality.hd});

      final r = await m.run(s);
      final parNom = {for (final u in envoyes) u.item.name: u};
      expect(parNom['film.mkv']!.item.family, SafeboxFamily.videos);
      expect(parNom['film.mkv']!.quality, SafeboxQuality.hd, reason: 'compressé comme les autres vidéos');
      expect(parNom['rapport.pdf']!.item.family, SafeboxFamily.documents);
      expect(parNom['rapport.pdf']!.quality, SafeboxQuality.original);
      expect(envoyes.where((u) => u.item.name == 'v.mp4' || u.item.name == 'copie.mp4').length, 1,
          reason: 'même contenu : une seule fois');
      expect(r.queued, 3);

      // « Documents » éteint : le film reste retenu, comme vidéo ; le PDF non.
      final sansDocs = await m.selection(s.copyWith(families: {SafeboxFamily.photos, SafeboxFamily.videos}));
      expect(sansDocs.map((i) => i.name), unorderedEquals(['v.mp4', 'film.mkv', 'copie.mp4']));
      // Vidéos éteintes : le film n'est pas retenu non plus.
      final docsSeuls = await m.selection(s.copyWith(families: {SafeboxFamily.documents}));
      expect(docsSeuls.map((i) => i.name), ['rapport.pdf']);
    });

    test('dossier de documents illisible : les photos partent quand même', () async {
      await ajouter('1', 'a.jpg', SafeboxFamily.photos, 1000);
      tel.erreurDocuments = MissingPluginException('tâche de fond');
      final r = await moteur().run(reglages.copyWith(
        documentFolders: const [SafeboxDocumentFolder(uri: 'content://x', name: 'Factures')],
      ));
      expect(r.queued, 1);
      expect(envoyes.single.item.name, 'a.jpg');
    });
  });

  group('l\'application et la tâche de fond n\'envoient jamais en même temps', () {
    test('présence fraîche, puis périmée, puis retirée', () async {
      expect(await SafeboxRunLock.held(SafeboxRunLock.app), isFalse);
      await SafeboxRunLock.beat(SafeboxRunLock.app);
      expect(await SafeboxRunLock.held(SafeboxRunLock.app), isTrue);
      expect(await SafeboxRunLock.held(SafeboxRunLock.app, now: DateTime.now().add(const Duration(minutes: 3))), isFalse);
      await SafeboxRunLock.release(SafeboxRunLock.app);
      expect(await SafeboxRunLock.held(SafeboxRunLock.app), isFalse);
      expect(await SafeboxRunLock.held(SafeboxRunLock.background), isFalse);
    });

    // 07/12/2026 : le relais se reprogramme tant que des envois sont en route.
    test('envois en route : en file, en cours, en attente du réseau ; pas ceux en pause, finis ou en échec', () async {
      SafeboxUploadJob job(String id, SafeboxUploadState etat) => SafeboxUploadJob(
            id: id, folderId: 1, name: '$id.jpg', mime: null, sourcePath: '/x', sourceSize: 1,
            sourceModifiedMs: 0, ownsSource: false, plainSize: 1, originalSize: null, compressed: false,
          )..state = etat;
      final arretes = _Envois([
        job('p', SafeboxUploadState.paused),
        job('f', SafeboxUploadState.failed),
        job('c', SafeboxUploadState.completed),
      ]);
      expect(await safeboxUploadsPending(arretes), isFalse);
      for (final etat in [
        SafeboxUploadState.queued,
        SafeboxUploadState.running,
        SafeboxUploadState.waitingNetwork,
        SafeboxUploadState.waitingWifi,
      ]) {
        expect(await safeboxUploadsPending(_Envois([...arretes.jobs, job('r', etat)])), isTrue, reason: etat.name);
      }
    });
  });
}

class _Envois implements SafeboxJobStore {
  _Envois(this.jobs);
  final List<SafeboxUploadJob> jobs;
  @override
  Future<List<SafeboxUploadJob>> loadJobs() async => jobs;
  @override
  Future<void> saveJobs(List<SafeboxUploadJob> j) async {}
  @override
  Future<Uint8List?> loadKey(String jobId) async => null;
  @override
  Future<void> saveKey(String jobId, Uint8List key) async {}
  @override
  Future<void> deleteKey(String jobId) async {}
}

class _FauxTelephone implements SafeboxDeviceSource {
  SafeboxMediaAccess acces = SafeboxMediaAccess.full;
  final List<({SafeboxDeviceItem item, File file, String folder})> _elements = [];

  void ajouter(SafeboxDeviceItem it, File f, String folder) => _elements.add((item: it, file: f, folder: folder));

  /// Le fichier change sur le téléphone : nouvelle date.
  void toucher(String key) {
    final i = _elements.indexWhere((e) => e.item.key == key);
    final e = _elements[i];
    _elements[i] = (
      item: SafeboxDeviceItem(
        key: e.item.key, name: e.item.name, family: e.item.family, size: -1,
        modified: e.item.modified.add(const Duration(minutes: 1)), folder: e.item.folder,
      ),
      file: e.file,
      folder: e.folder,
    );
  }

  @override
  Future<SafeboxMediaAccess> access() async => acces;
  @override
  Future<SafeboxMediaAccess> requestAccess() async => acces;
  @override
  Future<List<SafeboxDeviceFolder>> galleryFolders() async => const [
        SafeboxDeviceFolder(id: 'camera', name: 'Camera', count: 4),
        SafeboxDeviceFolder(id: 'screenshots', name: 'Screenshots', count: 1),
      ];

  @override
  Future<List<SafeboxDeviceItem>> galleryItems({
    required Set<String> folderIds,
    required Set<SafeboxFamily> families,
    DateTime? since,
    bool withSizes = false,
  }) async =>
      [
        for (final e in _elements)
          if (folderIds.contains(e.folder) && families.contains(e.item.family))
            withSizes ? e.item.withSize(await e.file.length()) : e.item,
      ];

  @override
  Future<SafeboxDocumentFolder?> pickDocumentFolder() async => null;
  /// Le canal des documents absent (tâche de fond) ou un droit retiré.
  Object? erreurDocuments;

  @override
  Future<List<SafeboxDeviceItem>> documentItems(SafeboxDocumentFolder folder, {DateTime? since}) async {
    if (erreurDocuments != null) throw erreurDocuments!;
    return [for (final e in _elements) if (e.folder == folder.uri) e.item];
  }
  /// Illisibles (dans le cloud, supprimés entre-temps).
  final Set<String> illisibles = {};

  /// Fichiers ouverts (lus) par la sauvegarde.
  int ouvertures = 0;

  @override
  Future<File?> open(SafeboxDeviceItem item) async {
    ouvertures += 1;
    return illisibles.contains(item.key) ? null : _elements.firstWhere((e) => e.item.key == item.key).file;
  }
  @override
  Future<Set<String>> delete(List<SafeboxDeviceItem> items) async => {for (final i in items) i.key};

  @override
  Future<Set<String>> trashMedia(List<String> mediaIds) async => mediaIds.toSet();
  @override
  Future<({int free, int total})?> storage() async => (free: 1 << 30, total: 64 << 30);
}

class _FauxServeur implements SafeboxBackupApi {
  final Map<String, SafeboxBackupCheck> etats = {};

  /// Copie du coffre en Original ; absente : serveur d'avant le 11/11/2026.
  final Map<String, bool> originaux = {};
  final List<bool> liens = [];
  int appels = 0;

  @override
  Future<Map<String, SafeboxBackupStatus>> check(List<String> fps, {bool link = true}) async {
    appels += 1;
    liens.add(link);
    return {
      for (final fp in fps) fp: SafeboxBackupStatus(etats[fp] ?? SafeboxBackupCheck.unknown, original: originaux[fp]),
    };
  }

  @override
  Future<void> skip(List<String> fps) async {}
}

class _Memoire implements SafeboxBackupStore {
  Map<String, SafeboxBackupRecord> faits = {};
  @override
  Future<Map<String, SafeboxBackupRecord>> load() async => Map.of(faits);
  @override
  Future<void> save(Map<String, SafeboxBackupRecord> records) async => faits = Map.of(records);
}
