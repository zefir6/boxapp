package app.boxapp.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.List
import androidx.compose.material.icons.rounded.Inbox
import androidx.compose.material.icons.rounded.Inventory2
import androidx.compose.material.icons.rounded.PhotoCamera
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag

private enum class Tab(val title: String, val icon: ImageVector) {
    Capture("Capture", Icons.Rounded.PhotoCamera),
    Inbox("Inbox", Icons.Rounded.Inbox),
    Items("Items", Icons.AutoMirrored.Rounded.List),
    Browse("Browse", Icons.Rounded.Inventory2),
    Settings("Settings", Icons.Rounded.Settings),
}

@Composable
fun Root() {
    val store = LocalStore.current
    if (!store.settings.isConnected) return SettingsScreen()

    var tab by rememberSaveable { mutableStateOf(Tab.Capture) }
    // Kept here so that switching tabs does not lose the place in a list.
    val items = remember { ItemsState() }
    val browse = remember { BrowseState() }
    BackHandler(tab != Tab.Capture) { tab = Tab.Capture }
    Scaffold(
        contentWindowInsets = WindowInsets(0),
        bottomBar = {
            NavigationBar {
                for (entry in Tab.entries) NavigationBarItem(
                    selected = tab == entry, onClick = { tab = entry }, label = { Text(entry.title) }, modifier = Modifier.testTag("tab${entry.name}"),
                    icon = {
                        val count = if (entry == Tab.Inbox) store.state.drafts.size else 0
                        BadgedBox({ if (count > 0) Badge { Text("$count") } }) { Icon(entry.icon, null) }
                    },
                )
            }
        },
    ) { padding ->
        Box(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding)) {
            when (tab) {
                Tab.Capture -> CaptureScreen { tab = Tab.Inbox }
                Tab.Inbox -> InboxScreen()
                Tab.Items -> ItemsScreen(items)
                Tab.Browse -> BrowseScreen(browse) { tab = Tab.Capture }
                Tab.Settings -> SettingsScreen()
            }
        }
    }
}
