package dev.yuxinqiao.kumone

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import dev.yuxinqiao.kumone.data.AppSettings
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.ui.I18n
import dev.yuxinqiao.kumone.ui.PinelyApp
import dev.yuxinqiao.kumone.ui.PinelyTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        RunLog.init(applicationContext)
        RunLog.info("app", "Pinely 启动")
        // One AppSettings instance drives theme + every settings switch.
        // Sync the in-app language before the first frame so a persisted
        // non-system language does not flash the system language first.
        val settings = AppSettings(applicationContext)
        I18n.sync(settings)
        setContent {
            PinelyTheme(appearance = settings.appearance) {
                PinelyApp(settings = settings)
            }
        }
    }
}
