package io.github.sinoffate.null9

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.AdapterView
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.CheckBox
import android.widget.Spinner
import android.widget.Switch
import android.widget.TextView

/**
 * Where people choose the voice channels of a widget. Android opens it when they add one.
 *
 * It does not use Flutter, because the app's one engine can only draw one screen at a time.
 */
class ChooseChannelsActivity : Activity() {
    private class Channel(val id: String, val name: String, val isTemporary: Boolean)

    private class Server(val id: String, val name: String, val channels: List<Channel>)

    private var widgetId = AppWidgetManager.INVALID_APPWIDGET_ID
    private var servers = emptyList<Server>()
    private var server: Server? = null
    private val chosen = mutableSetOf<String>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        widgetId = intent.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID,
        )
        // Without an answer, the home screen adds nothing.
        answer(RESULT_CANCELED)
        val provider = AppWidgetManager.getInstance(this)?.getAppWidgetInfo(widgetId)?.provider
        if (provider?.className != VoiceWidgetProvider::class.java.name) return finish()
        setContentView(R.layout.choose_channels)
        keepClearOfBars()
        val before = VoiceWidgets.placed(this, widgetId)
        chosen += savedInstanceState?.getStringArrayList(CHOSEN)
            ?: before?.channels?.map { it.id }.orEmpty()
        findViewById<View>(R.id.back).setOnClickListener { finish() }
        findViewById<View>(R.id.cancel).setOnClickListener { finish() }
        findViewById<Button>(R.id.add).apply {
            if (before != null) setText(R.string.widget_save)
            setOnClickListener { save() }
        }
        val wanted = savedInstanceState?.getString(SERVER) ?: before?.serverId
        AppEngine.run(this)
        AppEngine.widgets?.tell("choosing", true)
        AppEngine.widgets?.tell("choices", null) { answer ->
            if (!isDestroyed) show(answer as? Map<*, *>, wanted)
        }
    }

    override fun onSaveInstanceState(state: Bundle) {
        super.onSaveInstanceState(state)
        state.putStringArrayList(CHOSEN, ArrayList(chosen))
        state.putString(SERVER, server?.id)
    }

    override fun onDestroy() {
        // After a rotation, the next one has said that it is open already.
        if (!isChangingConfigurations) {
            AppEngine.widgets?.tell("choosing", false)
            // Not now: what was told still has to arrive.
            window.decorView.postDelayed({ AppEngine.release() }, 1000)
        }
        super.onDestroy()
    }

    private fun answer(result: Int) =
        setResult(result, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId))

    /** Android 15 and newer draw apps below the bars of the system. */
    private fun keepClearOfBars() {
        if (Build.VERSION.SDK_INT < 30) return
        findViewById<View>(R.id.page).setOnApplyWindowInsetsListener { page, insets ->
            val bars = insets.getInsets(
                WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout(),
            )
            page.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            WindowInsets.CONSUMED
        }
    }

    private fun show(choices: Map<*, *>?, wanted: String?) {
        val message = findViewById<TextView>(R.id.message)
        servers = (choices?.get("servers") as? List<*>).orEmpty().map { server ->
            server as Map<*, *>
            Server(
                server["id"] as String,
                server["name"] as String,
                (server["channels"] as List<*>).map { channel ->
                    channel as Map<*, *>
                    Channel(
                        channel["id"] as String,
                        channel["name"] as String,
                        channel["isTemporary"] as Boolean,
                    )
                },
            )
        }.filter { it.channels.isNotEmpty() }
        if (servers.isEmpty()) {
            message.setText(
                when {
                    choices?.get("isSignedIn") == false -> R.string.widget_choose_sign_in
                    choices?.get("isReachable") == true -> R.string.widget_choose_none
                    else -> R.string.widget_choose_offline
                },
            )
            return
        }
        message.visibility = View.GONE
        findViewById<View>(R.id.choices).visibility = View.VISIBLE
        findViewById<Switch>(R.id.numbers).isChecked = choices?.get("showsNumbers") == true
        if (choices?.get("staysConnected") == false) {
            findViewById<View>(R.id.connect_hint).visibility = View.VISIBLE
        }
        val first = servers.indexOfFirst { it.id == wanted }.coerceAtLeast(0)
        showServer(servers[first])
        if (servers.size == 1) return
        findViewById<Spinner>(R.id.servers).apply {
            visibility = View.VISIBLE
            adapter = ArrayAdapter(
                context,
                R.layout.choose_server,
                servers.map { it.name },
            ).apply { setDropDownViewResource(R.layout.choose_server) }
            setSelection(first)
            onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
                override fun onItemSelected(list: AdapterView<*>, row: View?, at: Int, id: Long) {
                    if (servers[at] !== server) showServer(servers[at])
                }

                override fun onNothingSelected(list: AdapterView<*>) {}
            }
        }
    }

    private fun showServer(shown: Server) {
        server = shown
        // A widget has the channels of one server, and none that are gone.
        chosen.retainAll(shown.channels.map { it.id }.toSet())
        findViewById<TextView>(R.id.hint).text =
            getString(R.string.widget_choose_hint, shown.name, VoiceWidgets.MOST_CHANNELS)
        val list = findViewById<ViewGroup>(R.id.channels)
        list.removeAllViews()
        for (channel in shown.channels) {
            val row = layoutInflater.inflate(R.layout.choose_channel, list, false) as CheckBox
            row.text = if (channel.isTemporary) {
                getString(R.string.widget_temporary, channel.name)
            } else {
                channel.name
            }
            row.tag = channel.id
            row.isChecked = channel.id in chosen
            row.setOnCheckedChangeListener { _, isChecked ->
                if (isChecked) chosen += channel.id else chosen -= channel.id
                allow()
            }
            list.addView(row)
        }
        allow()
    }

    /** Only as many as fit on a widget, and at least one. */
    private fun allow() {
        val list = findViewById<ViewGroup>(R.id.channels)
        for (index in 0 until list.childCount) {
            val row = list.getChildAt(index) as CheckBox
            row.isEnabled = row.isChecked || chosen.size < VoiceWidgets.MOST_CHANNELS
        }
        findViewById<View>(R.id.add).isEnabled = chosen.isNotEmpty()
    }

    private fun save() {
        val server = server ?: return
        val channels = server.channels.filter { it.id in chosen }
        VoiceWidgets.place(
            this,
            widgetId,
            VoiceWidgets.Placed(
                server.id,
                server.name,
                channels.map { VoiceWidgets.Channel(it.id, it.name) },
            ),
        )
        VoiceWidgets.draw(this, intArrayOf(widgetId))
        AppEngine.widgets?.tell("numbers", findViewById<Switch>(R.id.numbers).isChecked)
        AppEngine.widgets?.placed()
        answer(RESULT_OK)
        finish()
    }

    private companion object {
        const val CHOSEN = "chosen"
        const val SERVER = "server"
    }
}
