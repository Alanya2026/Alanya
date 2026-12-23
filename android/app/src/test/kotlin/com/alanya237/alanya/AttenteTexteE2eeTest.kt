package com.alanya237.alanya

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class AttenteTexteE2eeTest {

    private val planificateur = Executors.newSingleThreadScheduledExecutor()

    @After
    fun fermer() {
        planificateur.shutdownNow()
    }

    /** Vide la file du planificateur : tout ce qui y est déjà soumis a tourné. */
    private fun vider() {
        planificateur.submit {}.get(2, TimeUnit.SECONDS)
    }

    @Test
    fun `le texte arrive avant le delai - affichage immediat, une seule fois`() {
        val attente = AttenteTexteE2ee(planificateur, delaiMs = 5_000L)
        val affichages = AtomicInteger()
        val fait = CountDownLatch(1)
        val debut = System.nanoTime()

        assertTrue(attente.differer(42, 7, dejaPret = { false }) { affichages.incrementAndGet(); fait.countDown() })
        attente.signaler(42)

        assertTrue(fait.await(2, TimeUnit.SECONDS))
        assertTrue(TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - debut) < 2_000L)
        attente.signaler(42)
        vider()
        assertEquals(1, affichages.get())
        assertFalse(attente.enAttente(42))
    }

    @Test
    fun `rien dans le delai - affichage du libelle neutre a l echeance`() {
        val attente = AttenteTexteE2ee(planificateur, delaiMs = 100L)
        val affichages = AtomicInteger()
        val fait = CountDownLatch(1)

        attente.differer(42, 7, dejaPret = { false }) { affichages.incrementAndGet(); fait.countDown() }

        assertTrue(fait.await(2, TimeUnit.SECONDS))
        attente.signaler(42) // texte en retard : plus rien à déclencher ici
        vider()
        assertEquals(1, affichages.get())
    }

    @Test
    fun `texte deja pret avant l enregistrement - pas d attente`() {
        val attente = AttenteTexteE2ee(planificateur, delaiMs = 5_000L)
        val fait = CountDownLatch(1)

        attente.differer(42, 7, dejaPret = { true }) { fait.countDown() }

        assertTrue(fait.await(2, TimeUnit.SECONDS))
    }

    @Test
    fun `signal arrive avant l enregistrement - pas d attente`() {
        val attente = AttenteTexteE2ee(planificateur, delaiMs = 5_000L)
        val fait = CountDownLatch(1)

        attente.signaler(42) // l'isolate a devancé le service natif
        attente.differer(42, 7, dejaPret = { false }) { fait.countDown() }

        assertTrue(fait.await(2, TimeUnit.SECONDS))
    }

    @Test
    fun `conversation lue pendant l attente - rien ne s affiche`() {
        val attente = AttenteTexteE2ee(planificateur, delaiMs = 100L)
        val affichages = AtomicInteger()
        val autre = CountDownLatch(1)

        attente.differer(42, 7, dejaPret = { false }) { affichages.incrementAndGet() }
        attente.differer(43, 8, dejaPret = { false }) { autre.countDown() }
        attente.annulerConversation(7)
        attente.signaler(42)

        assertTrue(autre.await(2, TimeUnit.SECONDS)) // l'autre conversation, elle, s'affiche
        Thread.sleep(200)
        vider()
        assertEquals(0, affichages.get())
    }

    @Test
    fun `poussee en double - le second affichage n est pas retenu`() {
        val attente = AttenteTexteE2ee(planificateur, delaiMs = 5_000L)
        val affichages = AtomicInteger()

        assertTrue(attente.differer(42, 7, dejaPret = { false }) { affichages.incrementAndGet() })
        assertFalse(attente.differer(42, 7, dejaPret = { false }) { affichages.incrementAndGet() })
        attente.signaler(42)
        vider()
        vider()
        assertEquals(1, affichages.get())
    }
}
