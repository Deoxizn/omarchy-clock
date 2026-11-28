import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "Model.js" as Model

// Date/time label for the bar, and the host for the calendar popup.
//
// Left click reveals the calendar — asking "what is the date?" is what a
// click on a clock means — right click walks the common label formats, and
// middle click opens the timezone picker.
BarWidget {
  id: root
  moduleName: "pizza.dirty.clock"

  property date displayDate: clock.date

  readonly property string configuredFormat: vertical
    ? setting("verticalFormat", "HH\n—\nmm")
    : setting("format", "dddd HH:mm")
  readonly property string configuredAltFormat: vertical
    ? setting("verticalFormatAlt", "dd\nMMM\n'W'ww\n''yy")
    : setting("formatAlt", "d MMMM 'W'ww yyyy")

  readonly property var formatRing: Model.clockFormatRing(configuredFormat, configuredAltFormat, Model.clockFormats(vertical))

  // What the bar shows is what shell.json stores, so a cycled format is the
  // format from then on rather than something that reverts on restart.
  readonly property string activeFormat: configuredFormat
  readonly property string displayText: formatted(displayDate)
  readonly property var verticalLines: displayText.split("\n")

  readonly property int badgeMinutes: Number(setting("badgeMinutes", 60))
  property var eventsData: null
  property string countdownBadge: ""

  readonly property string fullLabel: countdownBadge !== ""
    ? displayText + " • " + countdownBadge
    : displayText

  // Hover shows today's agenda instead of a version stamp: the date, each
  // timed event with its start time, then a count of all-day events.
  // Day matching mirrors Panel.qml's index: an event belongs to today when
  // today falls between its dateKey and endDateKey.
  readonly property string todayTooltip: {
    var dateLabel = Qt.formatDate(displayDate, "ddd d MMM")
    if (!eventsData || !eventsData.events) return dateLabel + "\nNo events today"
    var key = Model.keyForDate(displayDate)
    var lines = [dateLabel]
    var allDayCount = 0
    var evs = eventsData.events
    for (var i = 0; i < evs.length; i++) {
      var ev = evs[i]
      var startKey = ev.dateKey || ""
      var endKey = ev.endDateKey || startKey
      if (startKey === "" || key < startKey || key > endKey) continue
      if (ev.allDay) {
        allDayCount++
      } else if (startKey === key) {
        var t = Qt.formatDateTime(new Date(ev.startTs * 1000), "h:mm AP")
        lines.push(t + "  " + (ev.summary || "Event"))
      } else {
        lines.push("ongoing  " + (ev.summary || "Event"))
      }
    }
    if (allDayCount === 1) lines.push("1 all-day event")
    else if (allDayCount > 1) lines.push(allDayCount + " all-day events")
    if (lines.length === 1) lines.push("No events today")
    return lines.join("\n")
  }

  readonly property string omarchyPath: Quickshell.env("OMARCHY_PATH") || ""
  readonly property var pyEnv: ["HOME", "TZ", "LANG", "XDG_CONFIG_HOME", "XDG_CACHE_HOME"]
  readonly property var notifyEnv: ["HOME", "XDG_RUNTIME_DIR", "WAYLAND_DISPLAY", "DBUS_SESSION_BUS_ADDRESS", "OMARCHY_PATH"]

  readonly property alias manageProc: manageProc

  Launch {
    id: fetchProc
    exe: "/usr/bin/python3"
    args: [Model.helperPath("fetch-events.py")]
    envKeys: root.pyEnv
    deadlineMs: 60000
    // The cache file often does not exist when the widget first loads, so
    // the FileView's change watch never fires for the first fetch. Reload
    // the cache explicitly whenever a fetch finishes so the tooltip and
    // badge pick the fresh events up.
    onRunningChanged: if (!running) eventsCache.reload()
  }

  Launch {
    id: manageProc
    exe: "/usr/bin/python3"
    envKeys: root.pyEnv
    deadlineMs: 20000
  }

  Launch {
    id: notifyProc
    exe: root.omarchyPath !== "" ? root.omarchyPath + "/bin/hexciri-notification-send" : ""
    envKeys: root.notifyEnv
    deadlineMs: 10000
  }

  function notify(title, message) {
    if (!root.omarchyPath || root.omarchyPath === "") return
    var truncTitle = String(title || "").slice(0, 200)
    var truncMsg = String(message || "").slice(0, 200)
    notifyProc.args = [truncTitle, truncMsg]
    notifyProc.launch()
  }

  function runFetch() {
    if (!fetchProc.running) {
      fetchProc.launch()
    }
  }

  FileView {
    id: calendarsConfig
    path: Quickshell.env("HOME") + "/.config/pizza.dirty.clock/calendars.json"
    watchChanges: true
    printErrors: false
    onFileChanged: root.runFetch()
  }

  FileView {
    id: localIcsWatcher
    path: Quickshell.env("HOME") + "/.config/pizza.dirty.clock/local.ics"
    watchChanges: true
    printErrors: false
    onFileChanged: root.runFetch()
  }

  FileView {
    id: eventsCache
    path: Quickshell.env("HOME") + "/.cache/pizza.dirty.clock/events.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.handleCacheLoaded(text())
    onLoadFailed: root.handleCacheLoaded("")
  }

  function handleCacheLoaded(content) {
    if (!content || content.trim() === "") {
      eventsData = null
      recalculateBadge()
      return
    }
    try {
      eventsData = JSON.parse(content)
    } catch (e) {
      eventsData = null
    }
    recalculateBadge()
  }

  function recalculateBadge() {
    if (badgeMinutes <= 0 || !eventsData) {
      countdownBadge = ""
      return
    }
    var nowSec = Math.floor(displayDate.getTime() / 1000)
    var evs = eventsData.events || []
    var candidate = null
    var minDiff = 999999
    var inProg = false

    for (var i = 0; i < evs.length; i++) {
      var ev = evs[i]
      if (ev.allDay) continue
      var start = ev.startTs
      var end = ev.endTs
      if (start <= nowSec && nowSec < end) {
        candidate = ev
        inProg = true
        break
      } else if (start > nowSec) {
        var diffMin = Math.floor((start - nowSec) / 60)
        if (diffMin <= badgeMinutes && diffMin < minDiff) {
          minDiff = diffMin
          candidate = ev
        }
      }
    }

    if (!candidate) {
      countdownBadge = ""
      return
    }

    var summary = candidate.summary || "Event"
    if (inProg) {
      countdownBadge = summary + " now"
    } else if (minDiff <= 0) {
      countdownBadge = summary + " now"
    } else {
      countdownBadge = summary + " in " + minDiff + "m"
    }
  }

  onDisplayDateChanged: recalculateBadge()

  Timer {
    id: fetchTimer
    interval: 15 * 60 * 1000
    running: true
    repeat: true
    onTriggered: root.runFetch()
  }

  Component.onCompleted: {
    runFetch()
  }

  function checkFetchOnOpen() {
    var nowSec = Math.floor(Date.now() / 1000)
    if (eventsData && eventsData.updatedAt && (nowSec - eventsData.updatedAt > 300)) {
      runFetch()
    } else if (!eventsData) {
      runFetch()
    }
  }

  function refresh() {
    clock.enabled = false
    clock.enabled = true
    displayDate = new Date()
    recalculateBadge()
    runFetch()
    if (panelLoader.item && panelLoader.item.refresh) panelLoader.item.refresh()
  }

  // Same catch-up as refresh(), minus the parts that would disturb the
  // calendar: no event refetch, and the panel gets resync() (re-arm only),
  // not refresh() (which would send a browsed month back to today).
  // The timer stops during suspend, so after a wake the label kept the time
  // from before it for up to a minute. Re-reading displayDate puts the
  // result on the label via onDisplayDateChanged.
  function resync() {
    clock.enabled = false
    clock.enabled = true
    displayDate = new Date()
    recalculateBadge()
    if (panelLoader.item && panelLoader.item.resync) panelLoader.item.resync()
  }

  function broadcastClock(method) {
    var fn = bar ? (bar.moduleWidgets || bar._moduleWidgets) : null
    var candidates = [root.moduleName, "pizza.dirty.clock"]
    var items = []
    for (var c = 0; c < candidates.length; c++) {
      if (typeof fn === "function") {
        var found = fn(candidates[c])
        if (found && found.length > 0) {
          items = found
          break
        }
      }
    }
    if (!items || items.length === 0) items = [root]
    for (var i = 0; i < items.length; i++) {
      if (items[i] && typeof items[i][method] === "function") {
        items[i][method]()
      }
    }
  }

  function cycleFormat() {
    var current = String(configuredFormat)
    var next = Model.nextClockFormat(formatRing, current)
    if (next === "" || next === current) return

    var entry = { id: root.moduleName }
    for (var key in root.settings) if (key !== "id") entry[key] = root.settings[key]
    entry[vertical ? "verticalFormat" : "format"] = next

    // Applied locally first so the label changes on the click itself; the
    // shell.json write comes back through the bar as the same value.
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  function formatted(date) {
    return Qt.formatDateTime(date, activeFormat.replace(/ww/g, Model.isoWeekLiteral(date.getFullYear(), date.getMonth(), date.getDate())))
  }

  // ---- Calendar popup. Shape contract for shell.summon/hide/toggle
  //      routing: Bar.findPanelWidget requires open/close/opened on the
  //      bar-widget root.
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false

  function open() {
    checkFetchOnOpen()
    if (panelLoader.item) panelLoader.item.open()
  }

  function close() {
    if (panelLoader.item) panelLoader.item.close()
  }

  function togglePanel() {
    checkFetchOnOpen()
    if (panelLoader.item) panelLoader.item.toggle()
  }

  function toggleWeekStart() {
    if (panelLoader.item) panelLoader.item.toggleWeekStart()
  }

  // Standalone settings: Shift+right-click the clock opens the
  // ClockSettings window. It is the same controls as the bar's settings
  // window Calendar tab (the clock is the calendar, basically), so the
  // plugin is usable on its own (stock bar, no Nyxiri bar), where there
  // is no bar settings window. A plain right-click cycles the label
  // format again (2026-11-24, Devi: the settings popup stole the
  // right-click that used to swap formats); the cycle is also available
  // over IPC (pizza.dirty.clock cycleFormat).
  property bool settingsOpen: false

  function toggleSettings() {
    root.settingsOpen = !root.settingsOpen
  }

  // The clock fills more slot than it paints a mark for, at both
  // orientations: horizontally it is a text label in a padded slot, so the
  // dot takes the label width; vertically it is a stack of icon-sized lines,
  // so the dot takes one line — the same mark every icon widget gets, rather
  // than a rule running the height of the whole stack.
  readonly property real openPanelIndicatorWidth: button.labelWidth
  readonly property real openPanelIndicatorHeight: Math.max(Style.space(10), Math.round(Style.bar.iconSlot * 0.55))

  // Forwarded so this widget can stand in for the panel as the bar's popout
  // identity: Bar.requestPopout prefers closeForPopoutSwitch over close, and
  // KeyboardPanel reads popoutSwitchClosing back off its owner.
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false

  function closeForPopoutSwitch() {
    if (panelLoader.item) panelLoader.item.closeForPopoutSwitch()
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

  SystemClock {
    id: clock
    precision: SystemClock.Minutes
    onDateChanged: root.displayDate = date
  }

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  // The standalone settings window, one per bar surface. It opens on
  // Shift+right-click and closes from its own Close button or Escape.
  ClockSettings {
    bar: root.bar
    hostWidget: root
    visible: root.settingsOpen
    screen: {
      var window = root.QsWindow.window
      return window ? window.screen : null
    }
  }

  IpcHandler {
    target: "pizza.dirty.clock"

    function refresh(): void { root.broadcastClock("refresh") }
    function resync(): void { root.broadcastClock("resync") }
    function cycleFormat(): void { root.cycleFormat() }
    function toggleWeekStart(): void { root.toggleWeekStart() }
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.togglePanel() }
    function selectDate(key: string): void {
      if (panelLoader.item && panelLoader.item.selectDateString) {
        panelLoader.item.selectDateString(key)
        root.open()
      }
    }
    function copyAgenda(): void {
      if (panelLoader.item && panelLoader.item.copyDayMarkdown) {
        panelLoader.item.copyDayMarkdown()
      }
    }
    function openAddEvent(): void {
      root.open()
      if (panelLoader.item && panelLoader.item.openAddEvent) {
        panelLoader.item.openAddEvent()
      }
    }
    function closeAddEvent(): void {
      if (panelLoader.item && panelLoader.item.closeAddEvent) {
        panelLoader.item.closeAddEvent()
      }
    }
    function filterAccount(account: string): void {
      if (panelLoader.item) {
        panelLoader.item.selectedAccount = account
      }
    }
    function createEvent(summary: string, date: string, allDay: string, startTime: string, endTime: string, location: string): void {
      if (manageProc.running) {
        root.notify("Calendar Busy", "Another calendar update is in progress")
        return
      }
      var isAllDay = (allDay === "true" || allDay === "1" || allDay === "yes")
      var script = Model.helperPath("manage-event.py")
      var args = [script, "add", "--date", date, "--summary", summary]
      if (isAllDay) {
        args.push("--all-day")
      } else {
        args.push("--start-time", startTime || "09:00")
        args.push("--end-time", endTime || "10:00")
      }
      if (location && location.trim() !== "") {
        args.push("--location", location.trim())
      }
      manageProc.args = args
      manageProc.launch()
      root.notify("Event Added", summary + " (" + date + ")")
    }
    function deleteEvent(uid: string): void {
      if (manageProc.running) {
        root.notify("Calendar Busy", "Another calendar update is in progress")
        return
      }
      var script = Model.helperPath("manage-event.py")
      manageProc.args = [script, "delete", "--uid", uid]
      manageProc.launch()
      root.notify("Event Deleted", "Local event removed")
    }
  }

  IpcHandler {
    target: "pizza.dirty.clock"

    function refresh(): void { root.broadcastClock("refresh") }
    function resync(): void { root.broadcastClock("resync") }
    function cycleFormat(): void { root.cycleFormat() }
    function toggleWeekStart(): void { root.toggleWeekStart() }
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.togglePanel() }
    function selectDate(key: string): void {
      if (panelLoader.item && panelLoader.item.selectDateString) {
        panelLoader.item.selectDateString(key)
        root.open()
      }
    }
    function copyAgenda(): void {
      if (panelLoader.item && panelLoader.item.copyDayMarkdown) {
        panelLoader.item.copyDayMarkdown()
      }
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.vertical ? "" : root.fullLabel
    tooltipText: root.todayTooltip
    labelVisible: !root.vertical
    hasVisualContent: root.vertical ? root.verticalLines.length > 0 : text !== ""
    fixedHeight: root.vertical ? root.verticalLines.length * Style.bar.iconSlot : -1
    horizontalMargin: 8.75
    verticalPadding: 8.75

    // WidgetButton forwards the click modifiers (fork patch,
    // hexciri v2/install.sh), so Shift+right-click is distinguishable
    // from a plain right-click. Plain right-click cycles the label
    // format; Shift+right-click opens the standalone settings window.
    onPressed: function(b, modifiers) {
      if (b === Qt.RightButton) {
        if (modifiers & Qt.ShiftModifier) { root.toggleSettings(); return }
        root.cycleFormat(); return
      }
      else if (b === Qt.MiddleButton) { if (root.bar) root.bar.run("hexciri-menu-timezone") }
      else root.togglePanel()
    }

    Column {
      visible: root.vertical
      anchors.fill: parent

      Repeater {
        model: root.verticalLines

        OpticalGlyph {
          required property string modelData
          width: button.width
          height: Style.bar.iconSlot
          text: modelData
          fontFamily: button.fontFamily
          fontSize: modelData.length > 3
            ? button.fontSize * 0.9
            : button.fontSize
          color: button.foreground
        }
      }
    }
  }
}
