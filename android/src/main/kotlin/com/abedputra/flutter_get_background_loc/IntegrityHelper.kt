package com.abedputra.flutter_get_background_loc

import android.content.Context
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.StandardIntegrityManager.PrepareIntegrityTokenRequest
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenProvider
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenRequest

/**
 * Play Integrity API (standard request). Only produces the encrypted token;
 * the verdict (app/device/account integrity, e.g. MEETS_DEVICE_INTEGRITY)
 * must be decoded and checked on YOUR SERVER via Google's
 * `decodeIntegrityToken` endpoint – never trust a device-side verdict.
 */
internal object IntegrityHelper {
    private val providers = HashMap<Long, StandardIntegrityTokenProvider>()

    fun request(ctx: Context, cloudProjectNumber: Long, requestHash: String?, cb: (String?, String?) -> Unit) {
        val cached = providers[cloudProjectNumber]
        if (cached != null) return tokenFrom(cached, cloudProjectNumber, requestHash, cb)
        val manager = IntegrityManagerFactory.createStandard(ctx.applicationContext)
        manager.prepareIntegrityToken(
            PrepareIntegrityTokenRequest.builder().setCloudProjectNumber(cloudProjectNumber).build(),
        ).addOnSuccessListener { provider ->
            providers[cloudProjectNumber] = provider
            tokenFrom(provider, cloudProjectNumber, requestHash, cb)
        }.addOnFailureListener { e -> cb(null, e.message ?: e.javaClass.simpleName) }
    }

    private fun tokenFrom(p: StandardIntegrityTokenProvider, project: Long, hash: String?, cb: (String?, String?) -> Unit) {
        val b = StandardIntegrityTokenRequest.builder()
        if (hash != null) b.setRequestHash(hash)
        p.request(b.build())
            .addOnSuccessListener { cb(it.token(), null) }
            .addOnFailureListener { e ->
                providers.remove(project) // provider may be stale; prepare again next time
                cb(null, e.message ?: e.javaClass.simpleName)
            }
    }
}
