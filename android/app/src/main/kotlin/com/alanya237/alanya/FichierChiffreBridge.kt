package com.alanya237.alanya

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.ByteBuffer
import java.security.SecureRandom
import java.util.concurrent.Executors
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Chiffrement des fichiers d'un message chiffré, format « AEM1 » — le même,
 * octet pour octet, que `lib/core/e2ee/e2ee_fichier.dart` (voir sa
 * description). Canal : `com.alanya237.alanya/e2ee_fichier`.
 *
 * Pourquoi en natif : l'AES-GCM écrit en Dart plafonne à quelques Mo/s, soit
 * des dizaines de secondes pour une vidéo. `javax.crypto` utilise les
 * instructions AES du processeur.
 *
 * - `chiffrer` {source, destination, cle} ;
 * - `dechiffrer` {source, destination, cle} — erreur `illisible` si le
 *   fichier est altéré, tronqué ou d'une autre clé ; rien de partiel n'est
 *   laissé à la destination.
 *
 * Le travail se fait sur un fil à part ; la réponse revient sur le fil
 * principal, comme le canal l'exige.
 */
object FichierChiffreBridge {
    private const val CHANNEL = "com.alanya237.alanya/e2ee_fichier"
    private const val BLOC = 64 * 1024
    private const val ETIQUETTE = 16
    private const val PREFIXE = 8
    private val MAGIC = byteArrayOf(0x41, 0x45, 0x4D, 0x31) // "AEM1"
    private const val BIT_DERNIER = 0x80000000.toInt()

    private val travail = Executors.newFixedThreadPool(2)
    private val principal = Handler(Looper.getMainLooper())

    class Illisible(message: String) : Exception(message)

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            val source = call.argument<String>("source")
            val destination = call.argument<String>("destination")
            val cle = call.argument<ByteArray>("cle")
            if (source == null || destination == null || cle == null || cle.size != 32) {
                result.error("bad_args", "source, destination et clé de 32 octets attendues", null)
                return@setMethodCallHandler
            }
            val action: () -> Unit = when (call.method) {
                "chiffrer" -> { { chiffrer(File(source), File(destination), cle) } }
                "dechiffrer" -> { { dechiffrer(File(source), File(destination), cle) } }
                else -> {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
            }
            travail.execute {
                try {
                    action()
                    principal.post { result.success(null) }
                } catch (e: Illisible) {
                    principal.post { result.error("illisible", e.message, null) }
                } catch (e: Exception) {
                    principal.post { result.error("echec", e.toString(), null) }
                }
            }
        }
    }

    private fun nonce(prefixe: ByteArray, index: Int, dernier: Boolean): ByteArray {
        val compteur = (index and 0x7fffffff) or (if (dernier) BIT_DERNIER else 0)
        return ByteBuffer.allocate(12).put(prefixe).putInt(compteur).array()
    }

    private fun lireBloc(entree: InputStream, buf: ByteArray, taille: Int): Int {
        var lu = 0
        while (lu < taille) {
            val n = entree.read(buf, lu, taille - lu)
            if (n < 0) break
            lu += n
        }
        return lu
    }

    fun chiffrer(source: File, destination: File, cle: ByteArray) {
        val prefixe = ByteArray(PREFIXE).also { SecureRandom().nextBytes(it) }
        val spec = SecretKeySpec(cle, "AES")
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val total = source.length()
        val buf = ByteArray(BLOC)
        BufferedInputStream(FileInputStream(source), BLOC).use { entree ->
            BufferedOutputStream(FileOutputStream(destination), BLOC + ETIQUETTE).use { sortie ->
                sortie.write(MAGIC)
                sortie.write(prefixe)
                var lu = 0L
                var index = 0
                while (true) {
                    val taille = minOf(BLOC.toLong(), total - lu).toInt()
                    val n = lireBloc(entree, buf, taille)
                    if (n != taille) throw java.io.IOException("lecture incomplète")
                    lu += n
                    val dernier = lu >= total
                    cipher.init(Cipher.ENCRYPT_MODE, spec, GCMParameterSpec(128, nonce(prefixe, index, dernier)))
                    sortie.write(cipher.doFinal(buf, 0, n)) // chiffré | étiquette
                    index++
                    if (dernier) break
                }
            }
        }
    }

    fun dechiffrer(source: File, destination: File, cle: ByteArray) {
        val partiel = File(destination.path + ".dechiffrement")
        val spec = SecretKeySpec(cle, "AES")
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val total = source.length()
        if (total < 4 + PREFIXE + ETIQUETTE) throw Illisible("trop court")
        try {
            BufferedInputStream(FileInputStream(source), BLOC + ETIQUETTE).use { entree ->
                val entete = ByteArray(4 + PREFIXE)
                if (lireBloc(entree, entete, entete.size) != entete.size) throw Illisible("en-tête tronqué")
                for (i in 0 until 4) if (entete[i] != MAGIC[i]) throw Illisible("en-tête absent")
                val prefixe = entete.copyOfRange(4, 4 + PREFIXE)
                val buf = ByteArray(BLOC + ETIQUETTE)
                BufferedOutputStream(FileOutputStream(partiel), BLOC).use { sortie ->
                    var pos = (4 + PREFIXE).toLong()
                    var index = 0
                    while (true) {
                        val taille = minOf((BLOC + ETIQUETTE).toLong(), total - pos).toInt()
                        if (taille < ETIQUETTE) throw Illisible("bloc tronqué")
                        if (lireBloc(entree, buf, taille) != taille) throw Illisible("lecture incomplète")
                        pos += taille
                        val dernier = pos >= total
                        cipher.init(Cipher.DECRYPT_MODE, spec, GCMParameterSpec(128, nonce(prefixe, index, dernier)))
                        val clair = try {
                            cipher.doFinal(buf, 0, taille)
                        } catch (e: AEADBadTagException) {
                            throw Illisible("bloc $index altéré")
                        }
                        sortie.write(clair)
                        index++
                        if (dernier) break
                    }
                }
            }
            if (destination.exists()) destination.delete()
            if (!partiel.renameTo(destination)) throw java.io.IOException("renommage impossible")
        } catch (e: Exception) {
            partiel.delete()
            throw e
        }
    }
}
