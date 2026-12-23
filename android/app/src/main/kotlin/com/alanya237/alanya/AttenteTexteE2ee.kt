package com.alanya237.alanya

import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Affichages différés des notifications de messages chiffrés.
 *
 * Le serveur ne lit pas un message chiffré : sa poussée porte le libellé
 * neutre « 🔒 Message chiffré ». Afficher la notification aussitôt montrait ce
 * libellé, puis le vrai texte une fraction de seconde plus tard, quand
 * l'isolate Dart avait ouvert l'enveloppe (`remplacerTexte`).
 *
 * On retient donc l'affichage d'un message chiffré au plus [DELAI_MS] :
 * - le texte déchiffré arrive ([signaler] via `remplacerTexte`) → affichage
 *   immédiat, avec lui ;
 * - l'isolate dit qu'il n'aura pas de texte ([signaler] via
 *   `texteIndisponible`) ou rien dans le délai → affichage de « Nouveau
 *   message », que `remplacerTexte` pourra encore remplacer plus tard. Le
 *   libellé neutre du serveur n'est jamais affiché ;
 * - la conversation est lue entre-temps ([annulerConversation]) → rien.
 *
 * Le service FCM n'attend pas : il rend la main tout de suite, l'affichage
 * part du [planificateur]. Bloquer `onMessageReceived` aurait pu retenir la
 * diffusion dont dépend le réveil de l'isolate Dart, donc le texte attendu.
 *
 * Chaque affichage enregistré part exactement une fois, ou jamais s'il est
 * annulé.
 */
class AttenteTexteE2ee(
    private val planificateur: ScheduledExecutorService,
    private val delaiMs: Long = DELAI_MS,
) {
    private class Attente(val convId: Int, val afficher: () -> Unit) {
        var minuterie: ScheduledFuture<*>? = null
    }

    private val verrou = Any()
    private val attentes = HashMap<Int, Attente>()

    // Signaux arrivés AVANT l'enregistrement de leur affichage (l'isolate a
    // devancé le service natif) : retenus un moment pour ne pas attendre
    // tout le délai ensuite. msgID → instant du signal. Sous [verrou].
    private val signauxEnAvance = object : LinkedHashMap<Int, Long>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Int, Long>?): Boolean =
            size > MAX_SIGNAUX_EN_AVANCE
    }

    /**
     * Retient [afficher] pour [msgID] au plus [delaiMs]. [dejaPret] est relu
     * APRÈS l'enregistrement : un texte arrivé juste avant ne fait pas
     * attendre pour rien. Rend `false` si ce message attend déjà (doublon de
     * poussée : la déduplication de l'affichage s'en charge).
     */
    fun differer(msgID: Int, convId: Int, dejaPret: () -> Boolean, afficher: () -> Unit): Boolean {
        val attente = Attente(convId, afficher)
        val signale: Boolean
        synchronized(verrou) {
            if (attentes.containsKey(msgID)) return false
            attentes[msgID] = attente
            attente.minuterie = planificateur.schedule({ declencher(msgID) }, delaiMs, TimeUnit.MILLISECONDS)
            val le = signauxEnAvance.remove(msgID)
            signale = le != null && maintenant() - le <= VALIDITE_SIGNAL_MS
        }
        if (signale || dejaPret()) signaler(msgID)
        return true
    }

    /**
     * Le texte de [msgID] est prêt, ou n'existera pas : son affichage part
     * maintenant. Sans affichage retenu, le signal est gardé un moment pour
     * celui qui va s'enregistrer.
     */
    fun signaler(msgID: Int) {
        val attente = synchronized(verrou) {
            attentes[msgID] ?: run {
                signauxEnAvance[msgID] = maintenant()
                null
            }
        } ?: return
        attente.minuterie?.cancel(false)
        planificateur.execute { declencher(msgID) }
    }

    private fun maintenant(): Long = System.nanoTime() / 1_000_000L

    /** La conversation a été lue : ses affichages retenus n'auront pas lieu. */
    fun annulerConversation(convId: Int) {
        synchronized(verrou) {
            val it = attentes.entries.iterator()
            while (it.hasNext()) {
                val (_, attente) = it.next()
                if (attente.convId == convId) {
                    attente.minuterie?.cancel(false)
                    it.remove()
                }
            }
        }
    }

    fun enAttente(msgID: Int): Boolean = synchronized(verrou) { attentes.containsKey(msgID) }

    private fun declencher(msgID: Int) {
        val attente = synchronized(verrou) { attentes.remove(msgID) } ?: return
        try {
            attente.afficher()
        } catch (e: Exception) {
            android.util.Log.e("NotifE2ee", "affichage différé msgID=$msgID", e)
        }
    }

    companion object {
        /**
         * Attente maximale du texte déchiffré avant d'afficher « Nouveau
         * message ». Couvre un démarrage à froid du moteur Flutter plus un
         * aller-retour réseau ; un échec connu de l'isolate n'attend pas.
         */
        const val DELAI_MS = 8_000L

        private const val MAX_SIGNAUX_EN_AVANCE = 50
        private const val VALIDITE_SIGNAL_MS = 60_000L

        val instance: AttenteTexteE2ee by lazy {
            AttenteTexteE2ee(
                Executors.newSingleThreadScheduledExecutor { r ->
                    Thread(r, "notif-e2ee-attente").apply { isDaemon = true }
                },
            )
        }
    }
}
