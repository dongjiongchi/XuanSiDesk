package com.xuansidesk.android

import android.os.Build
import android.os.Bundle
import android.view.SurfaceView
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.xuansidesk.android.bridge.XuanSiCoreBridge

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            XuanSiTheme {
                XuanSiAndroidRoot()
            }
        }
    }
}

@Composable
fun XuanSiTheme(content: @Composable () -> Unit) {
    val darkTheme = isSystemInDarkTheme()
    val context = LocalContext.current
    val colorScheme = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }
        darkTheme -> darkColorScheme(primary = Color(0xFF4DD0E1), secondary = Color(0xFF80CBC4))
        else -> lightColorScheme(primary = Color(0xFF006978), secondary = Color(0xFF4A6367))
    }
    MaterialTheme(colorScheme = colorScheme, content = content)
}

@Composable
fun XuanSiAndroidRoot() {
    var activeSessionTarget by remember { mutableStateOf<String?>(null) }

    Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        if (activeSessionTarget == null) {
            HomeConnectScreen(onStartSession = { activeSessionTarget = it })
        } else {
            RemoteSessionScreen(
                targetLabel = activeSessionTarget!!,
                onDisconnect = { activeSessionTarget = null }
            )
        }
    }
}

@Composable
fun HomeConnectScreen(onStartSession: (String) -> Unit) {
    val deviceId = remember { XuanSiCoreBridge.generateDeviceId() }
    var targetInput by remember { mutableStateOf("") }
    var autoVirtualDisplay by remember { mutableStateOf(true) }
    val parsed = remember(targetInput) { XuanSiCoreBridge.parseTarget(targetInput) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp)
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("悬丝桌面", style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold)
            Text(
                "端到端加密 · 默认 P2P 打洞 · 最高 4K @ 144Hz",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }

        ElevatedCard(
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(24.dp)
        ) {
            Column(modifier = Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("本机设备 ID", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
                Text(
                    deviceId,
                    fontSize = 28.sp,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.SemiBold
                )
                Text(
                    "Rust 核心引擎 ABI v${XuanSiCoreBridge.abiVersion()} · Material 3 Dynamic Color",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }

        ElevatedCard(
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(24.dp)
        ) {
            Column(modifier = Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text("连接远程设备", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                OutlinedTextField(
                    value = targetInput,
                    onValueChange = { targetInput = it },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    shape = RoundedCornerShape(16.dp),
                    label = { Text("9 位设备 ID 或 IP 地址") },
                    placeholder = { Text("如 192.168.1.50 或 123 456 789") }
                )

                if (targetInput.isNotBlank()) {
                    val hint = if (parsed.ok) {
                        val mode = if (parsed.kind == "device_id") "ID 服务器打洞直连" else "IP 零服务器直连"
                        "$mode: ${parsed.value}"
                    } else {
                        parsed.error ?: "格式无效"
                    }
                    Text(
                        hint,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (parsed.ok) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error
                    )
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("自动匹配最佳虚拟屏", style = MaterialTheme.typography.bodyMedium)
                    Switch(checked = autoVirtualDisplay, onCheckedChange = { autoVirtualDisplay = it })
                }

                Button(
                    onClick = { parsed.value?.let(onStartSession) },
                    enabled = parsed.ok,
                    modifier = Modifier.fillMaxWidth().height(52.dp),
                    shape = RoundedCornerShape(16.dp)
                ) {
                    Text("立即加密连接", fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

@Composable
fun RemoteSessionScreen(targetLabel: String, onDisconnect: () -> Unit) {
    var touchpadMode by remember { mutableStateOf(true) }
    var showShortcutBar by remember { mutableStateOf(true) }

    Box(modifier = Modifier.fillMaxSize().background(Color.Black)) {
        // Hardware-accelerated MediaCodec SurfaceView + Touch/Trackpad Gesture Capture
        AndroidView(
            factory = { context -> SurfaceView(context) },
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(touchpadMode) {
                    detectTapGestures(onTap = { /* dispatch left click via JNI */ })
                }
                .pointerInput(touchpadMode) {
                    detectDragGestures { _, _ -> /* dispatch relative/absolute move via JNI */ }
                }
        )

        // Top Floating Control Pill (Material 3 Expressive)
        Surface(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .statusBarsPadding()
                .padding(top = 12.dp),
            shape = RoundedCornerShape(50),
            color = MaterialTheme.colorScheme.surfaceContainerHigh.copy(alpha = 0.88f),
            tonalElevation = 6.dp
        ) {
            Row(
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(targetLabel, style = MaterialTheme.typography.labelMedium, fontFamily = FontFamily.Monospace)
                FilledTonalButton(
                    onClick = { touchpadMode = !touchpadMode },
                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 2.dp)
                ) {
                    Text(if (touchpadMode) "触控板" else "直触", style = MaterialTheme.typography.labelSmall)
                }
                FilledTonalButton(
                    onClick = { showShortcutBar = !showShortcutBar },
                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 2.dp)
                ) {
                    Text("快捷键", style = MaterialTheme.typography.labelSmall)
                }
                Button(
                    onClick = onDisconnect,
                    colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error),
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 2.dp)
                ) {
                    Text("断开", style = MaterialTheme.typography.labelSmall)
                }
            }
        }

        // Bottom Floating Shortcut Keyboard Bar
        if (showShortcutBar) {
            Surface(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(bottom = 14.dp),
                shape = RoundedCornerShape(20.dp),
                color = MaterialTheme.colorScheme.surfaceContainerHigh.copy(alpha = 0.88f)
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    listOf("Esc", "Tab", "Ctrl", "Alt", "Win/Cmd", "↑", "↓", "←", "→").forEach { key ->
                        AssistChip(onClick = { /* dispatch HID key via JNI */ }, label = { Text(key) })
                    }
                }
            }
        }
    }
}
