package dev.yuxinqiao.kumone

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import dev.yuxinqiao.kumone.ui.PinelyApp
import dev.yuxinqiao.kumone.ui.PinelyTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            PinelyTheme {
                PinelyApp()
            }
        }
    }
}
