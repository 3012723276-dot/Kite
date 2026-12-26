package dev.yuxinqiao.kumone.ui.pages

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.yuxinqiao.kumone.ui.PinelyGlyph
import dev.yuxinqiao.kumone.ui.PinelyIcon

/**
 * Shared building blocks for the second-stage pages (settings, accounts,
 * plugins, library...). Visual language matches PinelyApp: large bold
 * title, grouped white cards on the tinted background, monochrome emphasis
 * (black in light / white in dark), red only for favorites/delete, blue
 * only for the specified exceptions.
 *
 * Small explanatory text rule (user, 2026-12-26): only captions that exist
 * verbatim in iOS may appear; never invent explanatory small text.
 */

/** Bottom space for the floating glass mini player + tab capsule. */
val PageBottomSpace = 190.dp

@Composable
fun PageHeader(title: String, onBack: () -> Unit, trailing: @Composable (() -> Unit)? = null) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 4.dp, end = 14.dp, top = 4.dp, bottom = 0.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(RoundedCornerShape(17.dp))
                .clickable { onBack() },
            contentAlignment = Alignment.Center,
        ) {
            PinelyIcon(
                glyph = PinelyGlyph.ChevronLeft,
                color = MaterialTheme.colorScheme.onBackground,
                size = 20.dp,
            )
        }
        Text(
            text = title,
            fontSize = 21.sp,
            lineHeight = 25.sp,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onBackground,
            modifier = Modifier.weight(1f),
        )
        if (trailing != null) trailing()
    }
}

/** Full-page scaffold: header + lazy list with bottom glass-bar space. */
@Composable
fun PageScaffold(
    title: String,
    onBack: () -> Unit,
    trailing: @Composable (() -> Unit)? = null,
    content: LazyListScope.() -> Unit,
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background),
    ) {
        PageHeader(title = title, onBack = onBack, trailing = trailing)
        LazyColumn(modifier = Modifier.fillMaxSize()) {
            content()
            item { Spacer(Modifier.height(PageBottomSpace)) }
        }
    }
}

@Composable
fun PageSectionHeader(title: String) {
    Text(
        text = title,
        style = MaterialTheme.typography.titleSmall,
        fontSize = 12.sp,
        lineHeight = 15.sp,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(start = 28.dp, end = 14.dp, top = 12.dp, bottom = 4.dp),
    )
}

/** iOS verbatim caption under a section. Do not invent new ones. */
@Composable
fun PageCaption(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.bodySmall,
        fontSize = 11.sp,
        lineHeight = 14.sp,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(start = 28.dp, end = 28.dp, top = 4.dp),
    )
}

@Composable
fun PageCard(content: @Composable () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp)
            .clip(RoundedCornerShape(13.dp))
            .background(MaterialTheme.colorScheme.surface),
    ) {
        content()
    }
}

@Composable
fun PageDivider(startIndent: Int = 14) {
    HorizontalDivider(
        modifier = Modifier.padding(start = startIndent.dp),
        thickness = 0.5.dp,
        color = MaterialTheme.colorScheme.outlineVariant,
    )
}

@Composable
fun PageRow(
    title: String,
    value: String? = null,
    glyph: PinelyGlyph? = null,
    glyphColor: Color? = null,
    titleColor: Color? = null,
    showChevron: Boolean = true,
    showDivider: Boolean = true,
    onClick: (() -> Unit)? = null,
) {
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .then(if (onClick != null) Modifier.clickable { onClick() } else Modifier)
                .padding(horizontal = 14.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (glyph != null) {
                PinelyIcon(
                    glyph = glyph,
                    color = glyphColor ?: MaterialTheme.colorScheme.onSurface,
                    size = 19.dp,
                )
                Spacer(Modifier.size(9.dp))
            }
            Text(
                text = title,
                fontSize = 14.sp,
                lineHeight = 18.sp,
                color = titleColor ?: MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.weight(1f),
            )
            if (value != null) {
                Text(
                    text = value,
                    style = MaterialTheme.typography.bodyMedium,
                    fontSize = 12.5.sp,
                    lineHeight = 16.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (showChevron) {
                Spacer(Modifier.size(4.dp))
                PinelyIcon(
                    glyph = PinelyGlyph.ChevronRight,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    size = 14.dp,
                )
            }
        }
        if (showDivider) PageDivider(startIndent = if (glyph != null) 42 else 14)
    }
}

@Composable
fun PageSwitchRow(
    title: String,
    checked: Boolean,
    enabled: Boolean = true,
    showDivider: Boolean = true,
    onCheckedChange: (Boolean) -> Unit,
) {
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = title,
                fontSize = 14.sp,
                lineHeight = 18.sp,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.weight(1f),
            )
            // M3 Switch draws a 52x32 track but reserves a 48dp touch
            // target, inflating the row. Pin it to the track size inside a
            // 45x28 box and scale the drawing to ~45x28 (iOS 51x31
            // proportion, one density step down).
            Box(
                modifier = Modifier.size(width = 45.dp, height = 28.dp),
                contentAlignment = Alignment.Center,
            ) {
                Switch(
                    checked = checked,
                    onCheckedChange = onCheckedChange,
                    enabled = enabled,
                    modifier = Modifier
                        .requiredSize(width = 52.dp, height = 32.dp)
                        .scale(0.86f),
                    colors = SwitchDefaults.colors(
                        checkedThumbColor = Color.White,
                        checkedTrackColor = Color(0xFF34C759),
                        uncheckedThumbColor = Color.White,
                    ),
                )
            }
        }
        if (showDivider) PageDivider()
    }
}

/** Option-picker row: tap cycles through a dropdown anchored to the row. */
@Composable
fun PageValueRow(
    title: String,
    value: String,
    showDivider: Boolean = true,
    onClick: () -> Unit,
) {
    PageRow(
        title = title,
        value = value,
        showChevron = false,
        showDivider = showDivider,
        onClick = onClick,
    )
}
