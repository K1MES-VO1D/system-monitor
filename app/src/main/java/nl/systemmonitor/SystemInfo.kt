package nl.systemmonitor

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.StatFs
import java.io.File

data class CpuInfo(
    val name: String,
    val cores: Int,
    val temperature: Float?,
    val frequencies: String,
    val usagePercent: Int,
)

data class BatteryInfo(
    val level: Int,
    val health: String,
    val temperature: Float,
    val status: String,
    val power: String,
    val voltageMv: Int,
    val cycles: Int?,
    val capacityMah: Int?,
)

data class MemInfo(val total: Long, val available: Long) {
    val used get() = total - available
    val usedPercent get() = if (total > 0) (used * 100 / total).toInt() else 0
    val availablePercent get() = 100 - usedPercent
}

data class StorageInfo(val total: Long, val free: Long) {
    val used get() = total - free
    val usedPercent get() = if (total > 0) (used * 100 / total).toInt() else 0
    val freePercent get() = 100 - usedPercent
}

object SystemInfo {

    private fun readFile(path: String): String? = try {
        File(path).takeIf { it.canRead() }?.readText()?.trim()
    } catch (_: Exception) {
        null
    }

    private fun coreDirs() = (0 until Runtime.getRuntime().availableProcessors())
        .map { "/sys/devices/system/cpu/cpu$it/cpufreq" }

    fun cpu(): CpuInfo {
        val cores = Runtime.getRuntime().availableProcessors()
        val curKhz = coreDirs().map { readFile("$it/scaling_cur_freq")?.toLongOrNull() }
        val maxKhz = coreDirs().map { readFile("$it/cpuinfo_max_freq")?.toLongOrNull() }

        // Groepeer de maximale frequenties zoals "4 x 2.80 GHz, 1 x 3.19 GHz"
        val frequencies = maxKhz.filterNotNull()
            .groupingBy { it }.eachCount()
            .toSortedMap(compareByDescending { it })
            .entries.joinToString(", ") { (khz, n) -> "$n x %.2f GHz".format(khz / 1_000_000.0) }
            .ifEmpty { "Onbekend" }

        // /proc/stat is niet leesbaar op moderne Android; schat belasting via huidige/maximale frequentie
        val ratios = curKhz.indices.mapNotNull { i ->
            val c = curKhz[i]
            val m = maxKhz[i]
            if (c != null && m != null && m > 0) c.toDouble() / m else null
        }
        val usage = if (ratios.isEmpty()) 0 else (ratios.average() * 100).toInt().coerceIn(0, 100)

        val name = if (Build.VERSION.SDK_INT >= 31 && Build.SOC_MODEL.isNotBlank() &&
            Build.SOC_MODEL != Build.UNKNOWN
        ) {
            "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}"
        } else {
            Build.HARDWARE
        }
        return CpuInfo(name, cores, cpuTemperature(), frequencies, usage)
    }

    private fun cpuTemperature(): Float? {
        val zones = File("/sys/class/thermal").listFiles { f -> f.name.startsWith("thermal_zone") }
            ?: return null
        val temps = zones.mapNotNull { z ->
            val type = readFile("${z.path}/type") ?: return@mapNotNull null
            if (!type.contains("cpu", true) && !type.contains("soc", true)) return@mapNotNull null
            readFile("${z.path}/temp")?.toFloatOrNull()
        }.map { if (it > 1000) it / 1000f else it }.filter { it in 1f..150f }
        return temps.maxOrNull()
    }

    fun battery(context: Context): BatteryInfo {
        val i: Intent? = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = i?.getIntExtra(BatteryManager.EXTRA_LEVEL, 0) ?: 0
        val scale = i?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val health = when (i?.getIntExtra(BatteryManager.EXTRA_HEALTH, 0)) {
            BatteryManager.BATTERY_HEALTH_GOOD -> "Goed"
            BatteryManager.BATTERY_HEALTH_OVERHEAT -> "Oververhit"
            BatteryManager.BATTERY_HEALTH_DEAD -> "Defect"
            BatteryManager.BATTERY_HEALTH_OVER_VOLTAGE -> "Overspanning"
            BatteryManager.BATTERY_HEALTH_COLD -> "Koud"
            BatteryManager.BATTERY_HEALTH_UNSPECIFIED_FAILURE -> "Storing"
            else -> "Onbekend"
        }
        val status = when (i?.getIntExtra(BatteryManager.EXTRA_STATUS, 0)) {
            BatteryManager.BATTERY_STATUS_CHARGING -> "Opladen"
            BatteryManager.BATTERY_STATUS_DISCHARGING -> "Ontladen"
            BatteryManager.BATTERY_STATUS_FULL -> "Vol"
            BatteryManager.BATTERY_STATUS_NOT_CHARGING -> "Niet opladen"
            else -> "Onbekend"
        }
        val power = when (i?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0)) {
            BatteryManager.BATTERY_PLUGGED_AC -> "Netstroom"
            BatteryManager.BATTERY_PLUGGED_USB -> "USB"
            BatteryManager.BATTERY_PLUGGED_WIRELESS -> "Draadloos"
            else -> "Niet aangesloten"
        }
        val cycles = if (Build.VERSION.SDK_INT >= 34) {
            i?.getIntExtra(BatteryManager.EXTRA_CYCLE_COUNT, -1)?.takeIf { it >= 0 }
        } else null
        return BatteryInfo(
            level = if (scale > 0) level * 100 / scale else level,
            health = health,
            temperature = (i?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0) / 10f,
            status = status,
            power = power,
            voltageMv = i?.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0) ?: 0,
            cycles = cycles,
            capacityMah = designCapacity(context),
        )
    }

    // Het ontwerpvermogen staat in het (verborgen) PowerProfile van het systeem
    private fun designCapacity(context: Context): Int? = try {
        val cls = Class.forName("com.android.internal.os.PowerProfile")
        val profile = cls.getConstructor(Context::class.java).newInstance(context)
        val value = cls.getMethod("getBatteryCapacity").invoke(profile) as Double
        value.toInt().takeIf { it > 0 }
    } catch (_: Throwable) {
        null
    }

    fun memory(context: Context): MemInfo {
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val mi = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        return MemInfo(mi.totalMem, mi.availMem)
    }

    fun storage(): StorageInfo {
        val s = StatFs(Environment.getDataDirectory().path)
        return StorageInfo(s.totalBytes, s.availableBytes)
    }

    fun gb(bytes: Long) = "%.2f GB".format(bytes / 1_073_741_824.0)
}
