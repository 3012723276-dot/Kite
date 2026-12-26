package dev.yuxinqiao.kumone.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.sp

/**
 * Pinely color rules (mirrors iOS):
 * - Emphasis is monochrome and follows light/dark mode (black in light, white in dark).
 * - Favorite hearts are always red.
 * - Blue is reserved for the specified exceptions only: bottom tab selected state,
 *   「我的」已下载/资料库 row icons, 漫游「开始漫游」button, 添加账号,
 *   and active items in the player bottom bar. Nothing else may use blue.
 */
object PinelyColors {
    /** 收藏爱心 / 「我喜欢的音乐」. */
    val FavoriteRed: Color = Color(0xFFFF2D55)

    /** Specified blue exceptions only (see above). iOS system blue, readable in both modes. */
    val SpecifiedBlue: Color = Color(0xFF0A84FF)

    /** 私人漫游大卡紫（推荐页横滑卡，与 iOS 截图一致，非强调色）. */
    val RoamPurpleStart: Color = Color(0xFF5B5BD6)
    val RoamPurpleEnd: Color = Color(0xFF3D3A8F)

    /** SVIP 金徽章. */
    val VipGold: Color = Color(0xFFC9973F)
}

private val PinelyLightColors = lightColorScheme(
    primary = Color(0xFF000000),
    onPrimary = Color(0xFFFFFFFF),
    primaryContainer = Color(0xFFE9E9EC),
    onPrimaryContainer = Color(0xFF000000),
    secondary = Color(0xFF3A3A3C),
    onSecondary = Color(0xFFFFFFFF),
    secondaryContainer = Color(0xFFE9E9EC),
    onSecondaryContainer = Color(0xFF1C1C1E),
    tertiary = Color(0xFF3A3A3C),
    onTertiary = Color(0xFFFFFFFF),
    tertiaryContainer = Color(0xFFE9E9EC),
    onTertiaryContainer = Color(0xFF1C1C1E),
    // iOS 截图底色：浅灰粉。surface = 分组白卡，surfaceVariant = 多平台货架灰卡。
    background = Color(0xFFF2EDF0),
    onBackground = Color(0xFF000000),
    surface = Color(0xFFFCF9FB),
    onSurface = Color(0xFF000000),
    surfaceVariant = Color(0xFFE9E3E8),
    onSurfaceVariant = Color(0xFF8A828C),
    outline = Color(0xFFC9BFC8),
    outlineVariant = Color(0xFFDED5DC),
    error = Color(0xFFFF3B30),
    onError = Color(0xFFFFFFFF),
    errorContainer = Color(0xFFFFE5E3),
    onErrorContainer = Color(0xFF7A0C07),
    inverseSurface = Color(0xFF1C1C1E),
    inverseOnSurface = Color(0xFFFFFFFF),
    inversePrimary = Color(0xFFFFFFFF),
    scrim = Color(0xFF000000),
)

private val PinelyDarkColors = darkColorScheme(
    primary = Color(0xFFFFFFFF),
    onPrimary = Color(0xFF000000),
    primaryContainer = Color(0xFF2C2C2E),
    onPrimaryContainer = Color(0xFFFFFFFF),
    secondary = Color(0xFFD1D1D6),
    onSecondary = Color(0xFF000000),
    secondaryContainer = Color(0xFF2C2C2E),
    onSecondaryContainer = Color(0xFFFFFFFF),
    tertiary = Color(0xFFD1D1D6),
    onTertiary = Color(0xFF000000),
    tertiaryContainer = Color(0xFF2C2C2E),
    onTertiaryContainer = Color(0xFFFFFFFF),
    // 深色对应深灰（带一点粉灰，与浅色同族），不是纯黑。
    background = Color(0xFF171416),
    onBackground = Color(0xFFFFFFFF),
    surface = Color(0xFF262124),
    onSurface = Color(0xFFFFFFFF),
    surfaceVariant = Color(0xFF322C30),
    onSurfaceVariant = Color(0xFFA79EA6),
    outline = Color(0xFF4A434A),
    outlineVariant = Color(0xFF3B343B),
    error = Color(0xFFFF453A),
    onError = Color(0xFFFFFFFF),
    errorContainer = Color(0xFF5C1712),
    onErrorContainer = Color(0xFFFFD9D6),
    inverseSurface = Color(0xFFFFFFFF),
    inverseOnSurface = Color(0xFF000000),
    inversePrimary = Color(0xFF000000),
    scrim = Color(0xFF000000),
)

private val PinelyTypography = Typography(
    displayLarge = TextStyle(
        fontSize = 34.sp,
        lineHeight = 40.sp,
        fontWeight = FontWeight.Bold,
        letterSpacing = (-0.5).sp,
    ),
    displayMedium = TextStyle(
        fontSize = 29.sp,
        lineHeight = 35.sp,
        fontWeight = FontWeight.Bold,
        letterSpacing = (-0.4).sp,
    ),
    displaySmall = TextStyle(
        fontSize = 26.sp,
        lineHeight = 32.sp,
        fontWeight = FontWeight.Bold,
        letterSpacing = (-0.3).sp,
    ),
    headlineLarge = TextStyle(
        fontSize = 24.sp,
        lineHeight = 30.sp,
        fontWeight = FontWeight.Bold,
        letterSpacing = (-0.3).sp,
    ),
    headlineMedium = TextStyle(
        fontSize = 21.sp,
        lineHeight = 27.sp,
        fontWeight = FontWeight.Bold,
        letterSpacing = (-0.2).sp,
    ),
    headlineSmall = TextStyle(
        fontSize = 18.sp,
        lineHeight = 24.sp,
        fontWeight = FontWeight.SemiBold,
    ),
    titleLarge = TextStyle(
        fontSize = 18.sp,
        lineHeight = 24.sp,
        fontWeight = FontWeight.SemiBold,
    ),
    titleMedium = TextStyle(
        fontSize = 15.sp,
        lineHeight = 20.sp,
        fontWeight = FontWeight.SemiBold,
    ),
    titleSmall = TextStyle(
        fontSize = 13.5.sp,
        lineHeight = 18.sp,
        fontWeight = FontWeight.SemiBold,
    ),
    bodyLarge = TextStyle(
        fontSize = 15.sp,
        lineHeight = 21.sp,
        fontWeight = FontWeight.Normal,
    ),
    bodyMedium = TextStyle(
        fontSize = 13.5.sp,
        lineHeight = 19.sp,
        fontWeight = FontWeight.Normal,
    ),
    bodySmall = TextStyle(
        fontSize = 12.sp,
        lineHeight = 16.sp,
        fontWeight = FontWeight.Normal,
    ),
    labelLarge = TextStyle(
        fontSize = 13.sp,
        lineHeight = 18.sp,
        fontWeight = FontWeight.SemiBold,
    ),
    labelMedium = TextStyle(
        fontSize = 11.5.sp,
        lineHeight = 15.sp,
        fontWeight = FontWeight.Medium,
    ),
    labelSmall = TextStyle(
        fontSize = 10.5.sp,
        lineHeight = 13.5.sp,
        fontWeight = FontWeight.Medium,
    ),
)

/**
 * Pinely theme: monochrome emphasis. Appearance follows the in-app setting
 * （设置 → 外观 → 主题）: auto follows the system, light/dark pin the mode.
 * [uiScale] （设置 → 外观 → 界面大小， Android-only) scales the whole UI
 * through LocalDensity.
 */
@Composable
fun PinelyTheme(
    appearance: dev.yuxinqiao.kumone.data.AppAppearance =
        dev.yuxinqiao.kumone.data.AppAppearance.AUTO,
    uiScale: Float = 1f,
    content: @Composable () -> Unit,
) {
    val darkTheme = when (appearance) {
        dev.yuxinqiao.kumone.data.AppAppearance.AUTO -> isSystemInDarkTheme()
        dev.yuxinqiao.kumone.data.AppAppearance.LIGHT -> false
        dev.yuxinqiao.kumone.data.AppAppearance.DARK -> true
    }
    val baseColors = if (darkTheme) PinelyDarkColors else PinelyLightColors
    // 主界面环境色: dye the main background with the playing artwork's
    // colour (设置 switch + 背景色强度 slider consumed live in
    // AmbientBackground.kt; off restores the default background above).
    val ambientBackground = rememberAmbientBackgroundColor(
        base = baseColors.background,
        darkTheme = darkTheme,
    )
    // Overall UI scale: multiply density only, keep fontScale untouched.
    // sp already resolves as sp * density * fontScale, so scaling density
    // alone grows text and controls by the same factor; scaling fontScale
    // as well would square the effect on text (200% -> 400% type).
    val baseDensity = LocalDensity.current
    val scaledDensity = remember(baseDensity, uiScale) {
        Density(
            density = baseDensity.density * uiScale.coerceIn(0.5f, 2f),
            fontScale = baseDensity.fontScale,
        )
    }
    CompositionLocalProvider(LocalDensity provides scaledDensity) {
        MaterialTheme(
            colorScheme = baseColors.copy(background = ambientBackground),
            typography = PinelyTypography,
            content = content,
        )
    }
}
