package app.boxapp.ui

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.edit

/** A choice on a screen that is remembered between app starts. */
@Composable
fun <T> rememberChoice(key: String, read: (String?) -> T, write: (T) -> String): MutableState<T> {
    val prefs = LocalContext.current.getSharedPreferences("choices", Context.MODE_PRIVATE)
    return remember(key) {
        val state = mutableStateOf(read(prefs.getString(key, null)))
        object : MutableState<T> by state {
            override var value: T
                get() = state.value
                set(value) { state.value = value; prefs.edit { putString(key, write(value)) } }
        }
    }
}

@Composable
fun rememberFlag(key: String) = rememberChoice(key, { it == "true" }, { it.toString() })

@Composable
inline fun <reified T : Enum<T>> rememberEnum(key: String, default: T) =
    rememberChoice(key, { saved -> enumValues<T>().firstOrNull { it.name == saved } ?: default }, { it.name })
