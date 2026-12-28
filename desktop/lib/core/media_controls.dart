// Les touches multimédias du clavier et le panneau de lecture du système
// (28/12/2026) : lecture, pause, suivant, précédent, même quand la fenêtre est
// cachée.
//
//  - Windows : SystemMediaTransportControls, par le code natif
//    (windows/runner/media_controls.cpp, canal « alanya/media »).
//  - Linux : MPRIS, sur le bus de la session ; GNOME et KDE y envoient les
//    touches et montrent le morceau près de l'horloge.
//  - Ni l'un ni l'autre : les touches du clavier, quand la fenêtre est devant.

import 'dart:async';
import 'dart:io';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Ce que le système montre du lecteur, et ses touches.
abstract class SystemMedia {
  /// Rend faux si le système n'en veut pas ; [onButton] : play, pause,
  /// toggle, stop, next, previous.
  Future<bool> start(SafeboxMusicPlayer player, void Function(String button) onButton);

  /// Le lecteur a changé (jusqu'à plusieurs fois par seconde).
  void update();
  Future<void> close();
}

class MediaControls {
  /// [onRaise] : montrer la fenêtre (un clic sur le panneau, Linux).
  MediaControls(this.player, {SystemMedia? system, void Function()? onRaise})
      : _systeme = system ??
            (Platform.isWindows
                ? WindowsMedia()
                : Platform.isLinux
                    ? MprisMedia(onRaise: onRaise)
                    : null) {
    unawaited(_demarrer());
  }

  final SafeboxMusicPlayer player;
  final SystemMedia? _systeme;
  bool _relie = false;
  bool _secours = false;
  bool _ferme = false;

  Future<void> _demarrer() async {
    try {
      _relie = await _systeme?.start(player, button) ?? false;
    } catch (e) {
      debugPrint('[Bureau] panneau de lecture du système indisponible : $e');
    }
    if (_ferme) {
      if (_relie) await _systeme!.close();
      return;
    }
    if (_relie) {
      player.addListener(_systeme!.update);
      _systeme.update();
    } else {
      // Seulement en secours : sinon un appui compterait deux fois.
      _secours = true;
      HardwareKeyboard.instance.addHandler(_touche);
    }
  }

  static final _touches = {
    LogicalKeyboardKey.mediaPlayPause: 'toggle',
    LogicalKeyboardKey.mediaPlay: 'play',
    LogicalKeyboardKey.mediaPause: 'pause',
    LogicalKeyboardKey.mediaStop: 'stop',
    LogicalKeyboardKey.mediaTrackNext: 'next',
    LogicalKeyboardKey.mediaTrackPrevious: 'previous',
  };

  bool _touche(KeyEvent e) {
    final b = _touches[e.logicalKey];
    if (e is! KeyDownEvent || b == null || !player.active) return false;
    button(b);
    return true;
  }

  @visibleForTesting
  void button(String b) {
    if (!player.active) return;
    switch (b) {
      case 'play':
        unawaited(player.resume());
      // « Stop » garde la file : la croix de la barre la vide.
      case 'pause' || 'stop':
        unawaited(player.pause());
      case 'toggle':
        unawaited(player.togglePlay());
      case 'next':
        unawaited(player.next());
      case 'previous':
        unawaited(player.previous());
    }
  }

  void dispose() {
    if (_ferme) return;
    _ferme = true;
    if (_secours) HardwareKeyboard.instance.removeHandler(_touche);
    if (_relie) {
      player.removeListener(_systeme!.update);
      unawaited(_systeme.close());
    }
  }
}

/// Le panneau de lecture de Windows.
class WindowsMedia implements SystemMedia {
  static const _canal = MethodChannel('alanya/media');
  late SafeboxMusicPlayer _lecteur;
  Map<String, Object?>? _envoye;

  @override
  Future<bool> start(SafeboxMusicPlayer player, void Function(String button) onButton) async {
    _lecteur = player;
    _canal.setMethodCallHandler((appel) async {
      if (appel.method == 'button') onButton(appel.arguments as String);
    });
    final ok = await _canal.invokeMethod<bool>('start') ?? false;
    if (!ok) _canal.setMethodCallHandler(null);
    return ok;
  }

  @override
  void update() {
    final f = _lecteur.current;
    final etat = <String, Object?>{
      'active': f != null,
      if (f != null) ...{
        'title': safeboxTrackTitle(f),
        'artist': safeboxTrackArtist(f) ?? _lecteur.queueTitle ?? '',
        'playing': _lecteur.playing,
        'next': _lecteur.repeat || _lecteur.upNext.isNotEmpty,
      },
    };
    // La position avance sans arrêt : rien à redire.
    if (mapEquals(etat, _envoye)) return;
    _envoye = etat;
    unawaited(_canal.invokeMethod<void>('update', etat).catchError((Object e) {
      debugPrint('[Bureau] panneau de lecture : $e');
    }));
  }

  @override
  Future<void> close() async {
    _canal.setMethodCallHandler(null);
    await _canal.invokeMethod<void>('update', {'active': false});
  }
}

/// MPRIS : https://specifications.freedesktop.org/mpris-spec/latest/
class MprisMedia extends DBusObject implements SystemMedia {
  MprisMedia({DBusClient? client, this.onRaise})
      : _client = client,
        super(DBusObjectPath('/org/mpris/MediaPlayer2'));

  static const busName = 'org.mpris.MediaPlayer2.alanya_coffre';
  static const _racine = 'org.mpris.MediaPlayer2';
  static const _iface = 'org.mpris.MediaPlayer2.Player';

  final void Function()? onRaise;
  DBusClient? _client;
  late SafeboxMusicPlayer _lecteur;
  late void Function(String) _bouton;
  Map<String, DBusValue> _envoye = const {};
  Duration _position = Duration.zero;
  final Stopwatch _depuis = Stopwatch();

  @override
  Future<bool> start(SafeboxMusicPlayer player, void Function(String button) onButton) async {
    _lecteur = player;
    _bouton = onButton;
    final c = _client ??= DBusClient.session();
    try {
      await c.registerObject(this);
      // Une seule instance de l'application : le nom est libre.
      final r = await c.requestName(busName, flags: {DBusRequestNameFlag.doNotQueue});
      if (r == DBusRequestNameReply.primaryOwner || r == DBusRequestNameReply.alreadyOwner) return true;
    } catch (e) {
      debugPrint('[Bureau] MPRIS indisponible : $e');
    }
    await c.close();
    return false;
  }

  @override
  Future<void> close() async => _client?.close();

  @override
  void update() {
    final maintenant = _proprietes();
    final change = {
      for (final e in maintenant.entries)
        if (_envoye[e.key] != e.value) e.key: e.value,
    };
    // Un saut dans le morceau se dit à part ; l'avance normale, jamais.
    final attendu = _position + (_lecteur.playing ? _depuis.elapsed : Duration.zero);
    final saut = change.isEmpty && (_lecteur.position - attendu).abs() > const Duration(seconds: 2);
    _position = _lecteur.position;
    _depuis
      ..reset()
      ..start();
    if (change.isNotEmpty) {
      _envoye = maintenant;
      unawaited(_dire(() => emitPropertiesChanged(_iface, changedProperties: change)));
    }
    if (saut) unawaited(_dire(() => emitSignal(_iface, 'Seeked', [DBusInt64(_position.inMicroseconds)])));
  }

  Future<void> _dire(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      debugPrint('[Bureau] MPRIS : $e');
    }
  }

  DBusObjectPath get _morceau => DBusObjectPath('/com/alanya/coffre/morceau/${_lecteur.rank}');

  /// Tout, sauf la position (elle se demande).
  Map<String, DBusValue> _proprietes() {
    final f = _lecteur.current;
    final artiste = f == null ? null : safeboxTrackArtist(f);
    return {
      'PlaybackStatus': DBusString(f == null
          ? 'Stopped'
          : _lecteur.playing
              ? 'Playing'
              : 'Paused'),
      'LoopStatus': DBusString(_lecteur.repeat ? 'Playlist' : 'None'),
      'Rate': const DBusDouble(1),
      'MinimumRate': const DBusDouble(1),
      'MaximumRate': const DBusDouble(1),
      'Shuffle': DBusBoolean(_lecteur.shuffle),
      'Volume': DBusDouble(_lecteur.volume),
      'Metadata': DBusDict.stringVariant({
        if (f != null) ...{
          'mpris:trackid': _morceau,
          'xesam:title': DBusString(safeboxTrackTitle(f)),
          if (artiste != null) 'xesam:artist': DBusArray.string([artiste]),
          if (_lecteur.queueTitle != null) 'xesam:album': DBusString(_lecteur.queueTitle!),
          if (_lecteur.duration != null) 'mpris:length': DBusInt64(_lecteur.duration!.inMicroseconds),
        },
      }),
      'CanGoNext': DBusBoolean(f != null && (_lecteur.repeat || _lecteur.upNext.isNotEmpty)),
      'CanGoPrevious': DBusBoolean(f != null),
      // GNOME cache le panneau tant que rien ne peut jouer.
      'CanPlay': DBusBoolean(f != null),
      'CanPause': DBusBoolean(f != null),
      'CanSeek': DBusBoolean(f != null),
      'CanControl': const DBusBoolean(true),
    };
  }

  static const _identite = <String, DBusValue>{
    'CanQuit': DBusBoolean(false),
    'CanRaise': DBusBoolean(true),
    'HasTrackList': DBusBoolean(false),
    'Identity': DBusString('AlanyaBox'),
  };

  Map<String, DBusValue> _lire(String interface) => switch (interface) {
        _racine => {
            ..._identite,
            'SupportedUriSchemes': DBusArray.string(const []),
            'SupportedMimeTypes': DBusArray.string(const []),
          },
        _iface => {..._proprietes(), 'Position': DBusInt64(_lecteur.position.inMicroseconds)},
        _ => const {},
      };

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final v = _lire(interface)[name];
    return v == null ? DBusMethodErrorResponse.unknownProperty() : DBusGetPropertyResponse(v);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async => DBusGetAllPropertiesResponse(_lire(interface));

  @override
  Future<DBusMethodResponse> setProperty(String interface, String name, DBusValue value) async {
    if (interface != _iface) return DBusMethodErrorResponse.unknownProperty();
    switch ((name, value)) {
      case ('Shuffle', DBusBoolean(value: final v)):
        if (v != _lecteur.shuffle) _lecteur.toggleShuffle();
      case ('LoopStatus', DBusString(value: final v)):
        if ((v != 'None') != _lecteur.repeat) _lecteur.toggleRepeat();
      case ('Volume', DBusDouble(value: final v)):
        unawaited(_lecteur.setVolume(v));
      case ('Rate', _):
        break;
      default:
        return DBusMethodErrorResponse.propertyReadOnly();
    }
    return DBusMethodSuccessResponse();
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    if (methodCall.interface == _racine) {
      switch (methodCall.name) {
        case 'Raise':
          onRaise?.call();
        case 'Quit':
          break;
        default:
          return DBusMethodErrorResponse.unknownMethod();
      }
      return DBusMethodSuccessResponse();
    }
    if (methodCall.interface != _iface) return DBusMethodErrorResponse.unknownInterface();
    switch ((methodCall.name, methodCall.values)) {
      case ('Play', _):
        _bouton('play');
      case ('Pause', _):
        _bouton('pause');
      case ('PlayPause', _):
        _bouton('toggle');
      case ('Stop', _):
        _bouton('stop');
      case ('Next', _):
        _bouton('next');
      case ('Previous', _):
        _bouton('previous');
      case ('Seek', [DBusInt64(value: final d)]):
        if (_lecteur.active) unawaited(_aller(_lecteur.position + Duration(microseconds: d)));
      case ('SetPosition', [DBusObjectPath(value: final m), DBusInt64(value: final p)]):
        // Le morceau a changé entre-temps : la demande ne compte plus.
        if (_lecteur.active && m == _morceau.value) unawaited(_aller(Duration(microseconds: p)));
      case ('Seek' || 'SetPosition' || 'OpenUri', _):
        return DBusMethodErrorResponse.invalidArgs();
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
    return DBusMethodSuccessResponse();
  }

  Future<void> _aller(Duration p) async {
    final fin = _lecteur.duration;
    if (fin != null && p > fin) return _lecteur.next();
    await _lecteur.seek(p < Duration.zero ? Duration.zero : p);
  }

  @override
  List<DBusIntrospectInterface> introspect() {
    const lire = DBusPropertyAccess.read;
    DBusIntrospectProperty p(String nom, String type, [DBusPropertyAccess acces = lire]) =>
        DBusIntrospectProperty(nom, DBusSignature(type), access: acces);
    DBusIntrospectArgument entree(String nom, String type) =>
        DBusIntrospectArgument(DBusSignature(type), DBusArgumentDirection.in_, name: nom);
    const ecrire = DBusPropertyAccess.readwrite;
    return [
      DBusIntrospectInterface(_racine, methods: [
        DBusIntrospectMethod('Raise'),
        DBusIntrospectMethod('Quit'),
      ], properties: [
        for (final n in const ['CanQuit', 'CanRaise', 'HasTrackList']) p(n, 'b'),
        p('Identity', 's'),
        p('SupportedUriSchemes', 'as'),
        p('SupportedMimeTypes', 'as'),
      ]),
      DBusIntrospectInterface(_iface, methods: [
        for (final n in const ['Next', 'Previous', 'Pause', 'PlayPause', 'Stop', 'Play']) DBusIntrospectMethod(n),
        DBusIntrospectMethod('Seek', args: [entree('Offset', 'x')]),
        DBusIntrospectMethod('SetPosition', args: [entree('TrackId', 'o'), entree('Position', 'x')]),
      ], signals: [
        DBusIntrospectSignal('Seeked', args: [
          DBusIntrospectArgument(DBusSignature('x'), DBusArgumentDirection.out, name: 'Position'),
        ]),
      ], properties: [
        p('PlaybackStatus', 's'),
        p('LoopStatus', 's', ecrire),
        p('Rate', 'd', ecrire),
        p('Shuffle', 'b', ecrire),
        p('Metadata', 'a{sv}'),
        p('Volume', 'd', ecrire),
        p('Position', 'x'),
        p('MinimumRate', 'd'),
        p('MaximumRate', 'd'),
        for (final n in const ['CanGoNext', 'CanGoPrevious', 'CanPlay', 'CanPause', 'CanSeek', 'CanControl']) p(n, 'b'),
      ]),
    ];
  }
}
