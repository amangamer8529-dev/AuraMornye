package com.zarz.mornye

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class FroggyUpdatePolicyTest {
    private fun checkUpdate(
        pkg: String = "com.amangamer.froggy",
        version: String? = "5.5.10",
        code: Long = 20188,
        signer: String? = "Froggy",
    ) = updateRejection(
        "com.amangamer.froggy", pkg, "5.5.10", version,
        20187, code, "Froggy", signer,
    )

    @Test fun acceptsNextSignedRelease() = assertNull(checkUpdate())

    @Test fun stopsMismatchedAndIncompletePackages() {
        assertEquals("invalid", checkUpdate(pkg = "other.app"))
        assertEquals("invalid", checkUpdate(version = "5.5.11"))
        assertEquals("invalid", checkUpdate(signer = null))
        assertEquals("signerMismatch", checkUpdate(signer = "new debug key"))
        assertEquals("notNewer", checkUpdate(code = 20187))
        assertEquals("notNewer", checkUpdate(code = 20186))
    }
}
