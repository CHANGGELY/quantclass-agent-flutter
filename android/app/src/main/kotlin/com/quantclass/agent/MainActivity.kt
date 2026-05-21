package com.quantclass.agent

import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.charset.StandardCharsets
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
    private val channelName = "quantclass/python_lab"
    private val minAvailableBytesForPython = 2684354560L
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    @Volatile
    private var runningFuture: Future<Map<String, Any?>>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "runPython" -> {
                    val code = call.argument<String>("code").orEmpty()
                    val timeoutSeconds = call.argument<Int>("timeoutSeconds") ?: 20
                    scope.launch {
                        val output = runPythonScript(code, timeoutSeconds)
                        result.success(output)
                    }
                }
                "memoryStatus" -> {
                    result.success(memoryStatus())
                }
                "stopPython" -> {
                    runningFuture?.cancel(true)
                    result.success(null)
                }
                "listFiles" -> {
                    result.success(listLabFiles())
                }
                "readTextFile" -> {
                    val path = call.argument<String>("path").orEmpty()
                    result.success(readLabTextFile(path))
                }
                else -> result.notImplemented()
            }
        }
    }

    private suspend fun runPythonScript(code: String, timeoutSeconds: Int): Map<String, Any?> {
        return withContext(Dispatchers.IO) {
            val labDir = File(filesDir, "QuantClassAgent/python_lab").apply { mkdirs() }
            val memory = memoryStatus()
            val availableBytes = memory["availableBytes"] as Long
            if (availableBytes < minAvailableBytesForPython) {
                return@withContext mapOf(
                    "ok" to false,
                    "stdout" to "",
                    "stderr" to "低内存保护已拦截执行器：当前可用内存 ${formatBytes(availableBytes)}，最低要求 ${formatBytes(minAvailableBytesForPython)}。请关闭后台应用或释放本地模型后再运行。",
                    "workdir" to labDir.absolutePath,
                )
            }
            val executor = Executors.newSingleThreadExecutor()
            var future: Future<Map<String, Any?>>? = null
            try {
                future = executor.submit<Map<String, Any?>> {
                    if (!Python.isStarted()) {
                        Python.start(AndroidPlatform(this@MainActivity))
                    }
                    val py = Python.getInstance()
                    val runner = py.getModule("quant_lab_runner")
                    val jsonText = runner.callAttr("run_user_code", code, labDir.absolutePath).toString()
                    jsonToMap(jsonText)
                }
                runningFuture = future
                future.get(timeoutSeconds.coerceIn(1, 120).toLong(), TimeUnit.SECONDS)
            } catch (error: Exception) {
                future?.cancel(true)
                mapOf(
                    "ok" to false,
                    "stdout" to "",
                    "stderr" to (error.message ?: error.toString()),
                    "workdir" to labDir.absolutePath,
                )
            } finally {
                if (runningFuture == future) {
                    runningFuture = null
                }
                executor.shutdownNow()
            }
        }
    }

    private fun memoryStatus(): Map<String, Any> {
        val runtime = Runtime.getRuntime()
        val memInfo = android.app.ActivityManager.MemoryInfo()
        val activityManager = getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager
        activityManager.getMemoryInfo(memInfo)
        return mapOf(
            "availableBytes" to memInfo.availMem,
            "totalBytes" to memInfo.totalMem,
            "lowMemory" to memInfo.lowMemory,
            "javaFreeBytes" to runtime.freeMemory(),
            "javaMaxBytes" to runtime.maxMemory(),
        )
    }

    private fun formatBytes(bytes: Long): String {
        if (bytes <= 0L) {
            return "未知"
        }
        val gib = bytes.toDouble() / 1024.0 / 1024.0 / 1024.0
        if (gib >= 1.0) {
            return String.format("%.1fGB", gib)
        }
        val mib = bytes.toDouble() / 1024.0 / 1024.0
        return String.format("%.0fMB", mib)
    }

    private fun jsonToMap(text: String): Map<String, Any?> {
        val json = JSONObject(text)
        return jsonObjectToMap(json)
    }

    private fun jsonObjectToMap(json: JSONObject): Map<String, Any?> {
        return buildMap {
            for (key in json.keys()) {
                put(key, jsonValueToFlutter(json.opt(key)))
            }
        }
    }

    private fun jsonArrayToList(array: JSONArray): List<Any?> {
        return List(array.length()) { index ->
            jsonValueToFlutter(array.opt(index))
        }
    }

    private fun jsonValueToFlutter(value: Any?): Any? {
        return when (value) {
            null, JSONObject.NULL -> null
            is JSONObject -> jsonObjectToMap(value)
            is JSONArray -> jsonArrayToList(value)
            is Boolean, is Int, is Long, is Double, is String -> value
            is Float -> value.toDouble()
            is Number -> value.toDouble()
            else -> value.toString()
        }
    }

    private fun listLabFiles(): List<Map<String, Any?>> {
        val labDir = File(filesDir, "QuantClassAgent/python_lab").apply { mkdirs() }
        val rootPath = labDir.canonicalPath
        return labDir.walkTopDown()
            .filter { it.isFile }
            .filter { it.canonicalPath.startsWith(rootPath) }
            .map {
                mapOf(
                    "name" to it.name,
                    "path" to it.absolutePath,
                    "length" to it.length(),
                    "modifiedAt" to it.lastModified(),
                )
            }
            .sortedByDescending { it["modifiedAt"] as Long }
            .take(80)
            .toList()
    }

    private fun readLabTextFile(path: String): String {
        val labDir = File(filesDir, "QuantClassAgent/python_lab").apply { mkdirs() }
        val rootPath = labDir.canonicalPath
        val file = File(path)
        val canonical = file.canonicalPath
        require(canonical.startsWith(rootPath)) { "文件不在执行器工作目录内" }
        require(file.isFile) { "文件不存在" }
        require(file.length() <= 2_000_000) { "文件过大，暂不直接预览" }
        return file.readText(StandardCharsets.UTF_8)
    }
}
