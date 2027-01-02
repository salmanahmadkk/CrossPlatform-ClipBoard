package io.crossp.clip_app

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit
import kotlin.properties.ReadWriteProperty
import kotlin.reflect.KProperty

/** What the Android side has to remember. Everything else is in the files that Dart writes. */
internal class Memory(context: Context) {
    private val values = context.getSharedPreferences("android_side", Context.MODE_PRIVATE)

    /** Whether there is any paired device, so that [SyncService] has something to do. */
    var isPaired by values.flag()

    /** Whether the tile is in the Quick Settings. */
    var hasTile by values.flag()

    var hasAskedForNotifications by values.flag()

    private fun SharedPreferences.flag() = object : ReadWriteProperty<Any?, Boolean> {
        override fun getValue(thisRef: Any?, property: KProperty<*>) = getBoolean(property.name, false)

        override fun setValue(thisRef: Any?, property: KProperty<*>, value: Boolean) {
            edit { putBoolean(property.name, value) }
        }
    }
}
