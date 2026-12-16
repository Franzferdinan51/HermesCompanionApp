package com.duckets.hermescompanion.ui

import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter

/** Renders a QR code for a display-card payload (zxing, on-device). */
@Composable
fun QrImage(payload: String, modifier: Modifier = Modifier) {
    val bitmap = remember(payload) {
        try {
            val size = 512
            val matrix = QRCodeWriter().encode(payload, BarcodeFormat.QR_CODE, size, size)
            val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.RGB_565)
            for (x in 0 until size) {
                for (y in 0 until size) {
                    bmp.setPixel(
                        x, y,
                        if (matrix.get(x, y)) android.graphics.Color.BLACK
                        else android.graphics.Color.WHITE,
                    )
                }
            }
            bmp.asImageBitmap()
        } catch (_: Exception) {
            null
        }
    }
    if (bitmap != null) {
        Image(bitmap = bitmap, contentDescription = "QR code", modifier = modifier)
    } else {
        Text(payload, style = MaterialTheme.typography.bodySmall)
    }
}

/** The round hold-to-talk button: press starts, release sends. */
@Composable
fun HoldToTalkButton(onStart: () -> Unit, onRelease: () -> Unit) {
    Surface(
        modifier = Modifier
            .size(84.dp)
            .pointerInput(Unit) {
                detectTapGestures(
                    onPress = {
                        onStart()
                        tryAwaitRelease()
                        onRelease()
                    },
                )
            },
        shape = CircleShape,
        color = HermesGold,
        contentColor = MaterialTheme.colorScheme.onPrimary,
    ) {
        Box(contentAlignment = Alignment.Center) {
            Text("Hold\nto talk", style = MaterialTheme.typography.labelLarge)
        }
    }
}
