package com.alanya237.enginehook;

import android.util.Log;

import io.flutter.embedding.engine.plugins.FlutterPlugin;

/**
 * Les canaux natifs de l'application (compression vidéo, dossiers de
 * documents du coffre) n'étaient branchés que sur le moteur de l'écran
 * principal (MainActivity.configureFlutterEngine) : la sauvegarde de fond,
 * que WorkManager lance dans un moteur à part, ne compressait pas les vidéos
 * et ne lisait pas les dossiers de documents (07/12/2026, retours d'un
 * testeur).
 *
 * Un plugin, lui, est branché par Android sur CHAQUE moteur. Celui-ci ne fait
 * rien par lui-même : l'application lui confie au démarrage ce qu'il faut
 * brancher ({@link #setHook}, appelé dans TalkyApplication.onCreate, avant
 * tout moteur), et il le débranche quand le moteur s'arrête.
 */
public final class AlanyaEngineHookPlugin implements FlutterPlugin {
    private static final String TAG = "AlanyaEngineHook";

    /** Ce que l'application branche sur un moteur ; rend de quoi le débrancher (ou null). */
    public interface Hook {
        AutoCloseable attach(FlutterPluginBinding binding) throws Exception;
    }

    private static volatile Hook hook;

    public static void setHook(Hook h) {
        hook = h;
    }

    private AutoCloseable branche;

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        final Hook h = hook;
        if (h == null) return;
        try {
            branche = h.attach(binding);
        } catch (Exception e) {
            Log.w(TAG, "branchement impossible : " + e.getMessage(), e);
        }
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        final AutoCloseable b = branche;
        branche = null;
        if (b == null) return;
        try {
            b.close();
        } catch (Exception e) {
            Log.w(TAG, "débranchement : " + e.getMessage());
        }
    }
}
