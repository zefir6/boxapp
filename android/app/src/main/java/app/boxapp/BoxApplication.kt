package app.boxapp

import android.app.Application
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import app.boxapp.ai.PrivatemodeEngine
import app.boxapp.backend.LocalBackend
import app.boxapp.core.PlainPrefs
import app.boxapp.core.SecretPrefs
import app.boxapp.store.AppSettings
import app.boxapp.store.AppStore
import java.io.File
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

class BoxApplication : Application() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** Created on first use, on the main thread. */
    val store by lazy {
        val settings = AppSettings(PlainPrefs(this), SecretPrefs(this), PrivatemodeEngine(this), LocalBackend(File(filesDir, "library")))
        if (BuildConfig.DEBUG) {
            runCatching { assets.open("dev.env").bufferedReader().readText() }.onSuccess { settings.adoptEnvironment(AppSettings.parseEnv(it)) }
        }
        AppStore(settings, filesDir, scope)
    }

    private val network = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) { scope.launch(Dispatchers.Main) { store.resume() } }
    }

    fun enteredForeground() {
        store.resume()
        getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(network)
    }

    fun leftForeground() {
        getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(network)
        if (store.hasWaitingWork && store.settings.isConnected) SyncWorker.schedule(this)
    }
}

/** Finishes recognition and uploads after the app was left, once there is a connection. */
class SyncWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result = withContext(Dispatchers.Main) {
        val store = (applicationContext as BoxApplication).store
        store.resume()
        withTimeoutOrNull(TimeUnit.MINUTES.toMillis(9)) { // Android stops workers after ten
            store.sync()
            while (store.isBusy) delay(500)
        }
        if (store.hasWaitingWork && runAttemptCount < 10) Result.retry() else Result.success()
    }

    companion object {
        fun schedule(context: Context) {
            val request = OneTimeWorkRequestBuilder<SyncWorker>()
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 1, TimeUnit.MINUTES).build()
            WorkManager.getInstance(context).enqueueUniqueWork("sync", ExistingWorkPolicy.REPLACE, request)
        }
    }
}
