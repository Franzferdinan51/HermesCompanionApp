package com.duckets.hermescompanion.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.duckets.hermescompanion.HermesNativeApp
import com.duckets.hermescompanion.data.SecureStore

/**
 * Settings: every persisted field of the Flutter build — gateway,
 * display, voice, permissions the agent holds, USB, Home Assistant,
 * MQTT, wake word, and the secrets (which live in the encrypted
 * SecureStore, never in plain prefs).
 */
@Composable
fun SettingsScreen(app: HermesNativeApp, onBack: () -> Unit) {
    val settings by app.settings.settingsFlow.collectAsState()
    var host by remember { mutableStateOf(app.settings.loadGatewayHost() ?: "100.68.208.113") }
    var port by remember { mutableStateOf((app.settings.loadGatewayPort() ?: 8765).toString()) }
    var openRouterKey by remember { mutableStateOf(app.secure.read(SecureStore.KEY_OPENROUTER_API_KEY) ?: "") }
    var haToken by remember { mutableStateOf(app.secure.read(SecureStore.KEY_HOME_ASSISTANT_TOKEN) ?: "") }
    var mqttPassword by remember { mutableStateOf(app.secure.read(SecureStore.KEY_MQTT_PASSWORD) ?: "") }
    var sensitivity by remember {
        mutableStateOf(app.settings.rawPrefs().getFloat("hermes_wake_word_sensitivity", 0.5f))
    }

    Column(Modifier.fillMaxSize().padding(16.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text("Settings", style = MaterialTheme.typography.headlineSmall)
            TextButton(onClick = onBack) { Text("Back") }
        }
        Column(
            Modifier.verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SettingsCard("Gateway") {
                OutlinedTextField(host, { host = it }, label = { Text("Host") }, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(port, { port = it }, label = { Text("Port") }, modifier = Modifier.fillMaxWidth())
                HermesButton(onClick = {
                    app.settings.saveGateway(host.trim(), port.toIntOrNull() ?: 8765)
                    app.service.restart()
                }) { Text("Save & reconnect") }
            }
            SettingsCard("Display & voice") {
                ToggleRow("Keep screen on", settings.keepScreenOn) {
                    app.settings.updateSettings { s -> s.copy(keepScreenOn = it) }
                }
                ToggleRow("Speak replies", settings.speakReplies) {
                    app.settings.updateSettings { s -> s.copy(speakReplies = it) }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("system", "light", "dark").forEach { theme ->
                        HermesButton(onClick = {
                            app.settings.updateSettings { s -> s.copy(theme = theme) }
                        }) { Text(theme) }
                    }
                }
                OutlinedTextField(
                    settings.speechVoice ?: "",
                    { v -> app.settings.updateSettings { s -> s.copy(speechVoice = v.ifEmpty { null }) } },
                    label = { Text("Speech voice (Android TTS voice name)") },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    settings.voiceProvider ?: "",
                    { v -> app.settings.updateSettings { s -> s.copy(voiceProvider = v.ifEmpty { null }) } },
                    label = { Text("Voice provider (android | openrouter | local)") },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    settings.openRouterModel ?: "",
                    { v -> app.settings.updateSettings { s -> s.copy(openRouterModel = v.ifEmpty { null }) } },
                    label = { Text("OpenRouter TTS model") },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    settings.openRouterVoice ?: "",
                    { v -> app.settings.updateSettings { s -> s.copy(openRouterVoice = v.ifEmpty { null }) } },
                    label = { Text("OpenRouter / local TTS voice") },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    settings.localTtsBase ?: "",
                    { v -> app.settings.updateSettings { s -> s.copy(localTtsBase = v.ifEmpty { null }) } },
                    label = { Text("Local TTS base URL") },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    openRouterKey,
                    { openRouterKey = it },
                    label = { Text("OpenRouter API key") },
                    visualTransformation = PasswordVisualTransformation(),
                    modifier = Modifier.fillMaxWidth(),
                )
                HermesButton(onClick = {
                    if (openRouterKey.isEmpty()) app.secure.delete(SecureStore.KEY_OPENROUTER_API_KEY)
                    else app.secure.write(SecureStore.KEY_OPENROUTER_API_KEY, openRouterKey)
                }) { Text("Save API key") }
            }
            SettingsCard("Agent permissions") {
                ToggleRow("Allow placing calls", settings.allowCalls) {
                    app.settings.updateSettings { s -> s.copy(allowCalls = it) }
                }
                ToggleRow("Allow sending SMS", settings.allowSendSms) {
                    app.settings.updateSettings { s -> s.copy(allowSendSms = it) }
                }
                ToggleRow("ADB info sharing", settings.adbInfoSharingEnabled) {
                    app.settings.updateSettings { s -> s.copy(adbInfoSharingEnabled = it) }
                }
            }
            SettingsCard("Camera") {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("back", "front").forEach { facing ->
                        HermesButton(onClick = {
                            app.settings.updateSettings { s -> s.copy(cameraFacing = facing) }
                        }) { Text(facing) }
                    }
                }
                ToggleRow("Auto-capture photos", settings.autoCaptureEnabled) {
                    app.settings.updateSettings { s -> s.copy(autoCaptureEnabled = it) }
                }
                OutlinedTextField(
                    settings.autoCaptureIntervalMinutes.toString(),
                    { v ->
                        v.toIntOrNull()?.let { minutes ->
                            app.settings.updateSettings { s -> s.copy(autoCaptureIntervalMinutes = minutes) }
                        }
                    },
                    label = { Text("Auto-capture interval (minutes)") },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            SettingsCard("USB") {
                ToggleRow("USB storage (OTG drives)", settings.usbStorageEnabled) {
                    app.settings.updateSettings { s -> s.copy(usbStorageEnabled = it) }
                }
                ToggleRow("USB serial devices", settings.usbSerialEnabled) {
                    app.settings.updateSettings { s -> s.copy(usbSerialEnabled = it) }
                }
            }
            SettingsCard("Home Assistant") {
                ToggleRow("Enabled", settings.homeAssistantEnabled) {
                    app.settings.updateSettings { s -> s.copy(homeAssistantEnabled = it) }
                }
                OutlinedTextField(
                    settings.homeAssistantBaseUrl ?: "",
                    { v -> app.settings.updateSettings { s -> s.copy(homeAssistantBaseUrl = v.ifEmpty { null }) } },
                    label = { Text("Base URL") },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    haToken,
                    { haToken = it },
                    label = { Text("Long-lived access token") },
                    visualTransformation = PasswordVisualTransformation(),
                    modifier = Modifier.fillMaxWidth(),
                )
                HermesButton(onClick = {
                    if (haToken.isEmpty()) app.secure.delete(SecureStore.KEY_HOME_ASSISTANT_TOKEN)
                    else app.secure.write(SecureStore.KEY_HOME_ASSISTANT_TOKEN, haToken)
                }) { Text("Save token") }
            }
            SettingsCard("MQTT") {
                ToggleRow("Enabled", settings.mqttEnabled) {
                    app.settings.updateSettings { s -> s.copy(mqttEnabled = it) }
                }
                OutlinedTextField(
                    settings.mqttHost ?: "",
                    { v -> app.settings.updateSettings { s -> s.copy(mqttHost = v.ifEmpty { null }) } },
                    label = { Text("Broker host") },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    (settings.mqttPort ?: 1883).toString(),
                    { v ->
                        v.toIntOrNull()?.let { p ->
                            app.settings.updateSettings { s -> s.copy(mqttPort = p) }
                        }
                    },
                    label = { Text("Broker port") },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    settings.mqttUsername ?: "",
                    { v -> app.settings.updateSettings { s -> s.copy(mqttUsername = v.ifEmpty { null }) } },
                    label = { Text("Username") },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    mqttPassword,
                    { mqttPassword = it },
                    label = { Text("Password") },
                    visualTransformation = PasswordVisualTransformation(),
                    modifier = Modifier.fillMaxWidth(),
                )
                HermesButton(onClick = {
                    if (mqttPassword.isEmpty()) app.secure.delete(SecureStore.KEY_MQTT_PASSWORD)
                    else app.secure.write(SecureStore.KEY_MQTT_PASSWORD, mqttPassword)
                }) { Text("Save password") }
                OutlinedTextField(
                    settings.mqttTopicPrefix ?: "hermes_companion",
                    { v -> app.settings.updateSettings { s -> s.copy(mqttTopicPrefix = v.ifEmpty { null }) } },
                    label = { Text("Topic prefix") },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            SettingsCard("Wake word") {
                ToggleRow("Listen for “Hey Jarvis”", settings.wakeWordEnabled) {
                    app.settings.updateSettings { s -> s.copy(wakeWordEnabled = it) }
                    app.syncWakeWord()
                }
                Text("Sensitivity ${(sensitivity * 100).toInt()}%")
                Slider(
                    value = sensitivity,
                    onValueChange = { value ->
                        sensitivity = value
                        app.settings.rawPrefs().edit()
                            .putFloat("hermes_wake_word_sensitivity", value).apply()
                        app.syncWakeWord()
                    },
                )
                val wakeStatus by app.wakeWord.status.collectAsState()
                Text("Engine: ${wakeStatus.name.lowercase()}")
            }
        }
    }
}

@Composable
private fun SettingsCard(title: String, content: @Composable () -> Unit) {
    HermesCard(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            content()
        }
    }
}

@Composable
private fun ToggleRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        Text(label)
        Switch(checked = checked, onCheckedChange = onChange)
    }
}
