package nl.systemmonitor

import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.horizontalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

private val Green = Color(0xFF4CAF7D)
private val GreenLight = Color(0xFFD6EFE0)
private val Dark = Color(0xFF2B3036)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme(colorScheme = lightColorScheme(primary = Green)) {
                Surface(Modifier.fillMaxSize(), color = Color.White) { App() }
            }
        }
    }
}

private enum class Tab(val label: String, val icon: ImageVector) {
    Dashboard("Dashboard", Icons.Default.Dashboard),
    Cpu("CPU", Icons.Default.Memory),
    Memory("Geheugen", Icons.Default.Storage),
    Battery("Batterij", Icons.Default.BatteryFull),
}

// Ververst elke seconde alle systeemgegevens en bewaart een CPU-historie voor de grafiek
private class Snapshot(
    val cpu: CpuInfo,
    val battery: BatteryInfo,
    val memory: MemInfo,
    val storage: StorageInfo,
    val cpuHistory: List<Int>,
)

@Composable
private fun rememberSnapshot(): Snapshot {
    val context = LocalContext.current.applicationContext
    var snap by remember { mutableStateOf(read(context, emptyList())) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(1000)
            snap = read(context, snap.cpuHistory)
        }
    }
    return snap
}

private fun read(context: Context, history: List<Int>): Snapshot {
    val cpu = SystemInfo.cpu()
    return Snapshot(
        cpu, SystemInfo.battery(context), SystemInfo.memory(context), SystemInfo.storage(),
        (history + cpu.usagePercent).takeLast(60),
    )
}

@Composable
private fun App() {
    var tab by remember { mutableStateOf(Tab.Dashboard) }
    val snap = rememberSnapshot()

    Column(Modifier.fillMaxSize().statusBarsPadding().padding(horizontal = 16.dp)) {
        Spacer(Modifier.height(12.dp))
        Box(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp))
                .background(Color(0xFFF3F5F7)).padding(horizontal = 16.dp, vertical = 16.dp)
        ) {
            Text("SYSTEM MONITOR", fontWeight = FontWeight.ExtraBold, fontSize = 18.sp, color = Dark)
        }
        Spacer(Modifier.height(12.dp))
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Tab.entries.forEach { t ->
                val selected = t == tab
                Row(
                    Modifier.clip(RoundedCornerShape(16.dp))
                        .background(if (selected) Dark else Color.Transparent)
                        .clickable { tab = t }
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(t.icon, null, tint = if (selected) Color.White else Dark, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(t.label, color = if (selected) Color.White else Dark, fontWeight = FontWeight.Medium)
                }
            }
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(bottom = 16.dp)) {
            when (tab) {
                Tab.Dashboard -> {
                    CpuSection(snap, withGraph = true)
                    BatterySection(snap.battery)
                    MemorySection(snap.memory)
                    StorageSection(snap.storage)
                }
                Tab.Cpu -> CpuSection(snap, withGraph = true)
                Tab.Memory -> { MemorySection(snap.memory); StorageSection(snap.storage) }
                Tab.Battery -> BatterySection(snap.battery)
            }
        }
    }
}

@Composable
private fun SectionTitle(text: String) {
    Row(Modifier.padding(top = 20.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(width = 6.dp, height = 22.dp).clip(RoundedCornerShape(3.dp)).background(Green))
        Spacer(Modifier.width(10.dp))
        Text(text, color = Green, fontSize = 20.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun InfoRow(label: String, value: String, extra: String? = null) {
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(6.dp).background(Color.LightGray))
        Spacer(Modifier.width(10.dp))
        Text(label, Modifier.weight(1f), color = Dark, fontSize = 16.sp)
        Text(value, color = if (extra == null) Green else Dark, fontSize = 16.sp, fontWeight = FontWeight.Medium)
        if (extra != null) {
            Text(extra, Modifier.width(48.dp), color = Dark, fontSize = 16.sp,
                fontWeight = FontWeight.Medium, textAlign = androidx.compose.ui.text.style.TextAlign.End)
        }
    }
}

@Composable
private fun CpuSection(s: Snapshot, withGraph: Boolean) {
    SectionTitle("CPU-overzicht")
    InfoRow("CPU-naam", s.cpu.name)
    InfoRow("CPU-kernen", s.cpu.cores.toString())
    InfoRow("CPU-temperatuur", s.cpu.temperature?.let { "%.0f°C".format(it) } ?: "n.v.t.")
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text("CPU-frequentie", color = Dark, fontSize = 16.sp)
            Text(s.cpu.frequencies, color = Green, fontSize = 14.sp)
        }
        Text("${s.cpu.usagePercent}%", fontSize = 32.sp, fontWeight = FontWeight.Bold, color = Dark)
    }
    if (withGraph) {
        Spacer(Modifier.height(12.dp))
        LineGraph(s.cpuHistory)
    }
}

@Composable
private fun LineGraph(values: List<Int>) {
    Canvas(Modifier.fillMaxWidth().height(110.dp)) {
        val dot = Color(0xFFBBBBBB)
        var y = 6f
        while (y < size.height) {
            var x = 6f
            while (x < size.width) { drawCircle(dot, 1.5f, Offset(x, y)); x += 24f }
            y += 24f
        }
        if (values.size < 2) return@Canvas
        val step = size.width / 59f
        val line = Path()
        val fill = Path()
        values.forEachIndexed { i, v ->
            val p = Offset(i * step, size.height * (1 - v / 100f))
            if (i == 0) { line.moveTo(p.x, p.y); fill.moveTo(p.x, size.height); fill.lineTo(p.x, p.y) }
            else { line.lineTo(p.x, p.y); fill.lineTo(p.x, p.y) }
        }
        fill.lineTo((values.size - 1) * step, size.height)
        fill.close()
        drawPath(fill, GreenLight.copy(alpha = 0.7f))
        drawPath(line, Green, style = Stroke(width = 3f, cap = StrokeCap.Round))
    }
}

@Composable
private fun BatterySection(b: BatteryInfo) {
    SectionTitle("Batterij-overzicht")
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            InfoRow("Niveau", "${b.level}%")
            InfoRow("Gezondheid", b.health)
            InfoRow("Temperatuur", "%.0f°C".format(b.temperature))
            InfoRow("Status", b.status)
            InfoRow("Voeding", b.power)
            InfoRow("Spanning", "${b.voltageMv} mV")
            InfoRow("Laadcycli", b.cycles?.toString() ?: "n.v.t.")
            InfoRow("Capaciteit", b.capacityMah?.let { "$it mAh" } ?: "n.v.t.")
        }
        Spacer(Modifier.width(16.dp))
        Box(
            Modifier.size(width = 90.dp, height = 190.dp).clip(RoundedCornerShape(16.dp))
                .background(Color(0xFFF3F5F7)).padding(6.dp),
            contentAlignment = Alignment.BottomCenter,
        ) {
            Box(
                Modifier.fillMaxWidth().fillMaxHeight(b.level.coerceIn(2, 100) / 100f)
                    .clip(RoundedCornerShape(12.dp)).background(Green)
            )
        }
    }
}

@Composable
private fun MemorySection(m: MemInfo) {
    SectionTitle("Geheugen-overzicht")
    InfoRow("Totaal geheugen", SystemInfo.gb(m.total))
    InfoRow("Gebruikt geheugen", SystemInfo.gb(m.used), "${m.usedPercent}%")
    InfoRow("Beschikbaar geheugen", SystemInfo.gb(m.available), "${m.availablePercent}%")
}

@Composable
private fun StorageSection(s: StorageInfo) {
    SectionTitle("Opslag-overzicht")
    InfoRow("Totale opslag", SystemInfo.gb(s.total))
    InfoRow("Gebruikte opslag", SystemInfo.gb(s.used), "${s.usedPercent}%")
    InfoRow("Beschikbare opslag", SystemInfo.gb(s.free), "${s.freePercent}%")
}
