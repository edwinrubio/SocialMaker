package com.edwinrubio.bg_camera

/**
 * Skin smoothing and tone lift for every camera, each from 0 (off) to 1
 * (strong). The identity skips the stage entirely.
 */
data class Beauty(
    val smoothing: Float,
    val brightness: Float,
) {
    val isIdentity get() = smoothing <= 0f && brightness <= 0f
}
