package com.zarz.mornye

/** A Froggy release has one stable signer, and always moves forward. */
internal fun updateRejection(
    installedPackage: String, candidatePackage: String,
    expectedVersion: String, candidateVersion: String?,
    installedCode: Long, candidateCode: Long,
    installedSigner: String?, candidateSigner: String?,
): String? = when {
    candidatePackage != installedPackage || expectedVersion != candidateVersion -> "invalid"
    candidateCode <= installedCode -> "notNewer"
    installedSigner.isNullOrBlank() || candidateSigner.isNullOrBlank() -> "invalid"
    installedSigner != candidateSigner -> "signerMismatch"
    else -> null
}
