import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The change log: a timeline of what was changed (by agents, by hand, by the
// system) and a comparison with the original Omarchy install, in three
// levels of detail. Content comes from `bin/omarchy-changes json` (the backend
// shipped in this folder, asked for text in the shell's language); the log file
// itself is watched, so the bar badge counts unseen changes and an open
// panel picks up new entries and finished summaries on its own.
Panel {
  id: root
  moduleName: "schnitti.changes"
  ipcTarget: "schnitti.changes"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  readonly property string dataDir: Quickshell.env("HOME") + "/.local/share/omarchy-changes"
  // The backend ships inside the plugin folder, wherever that was cloned to.
  readonly property string backend: decodeURIComponent(String(Qt.resolvedUrl("bin/omarchy-changes")).replace(/^file:\/\//, ""))
  function backendCommand(args) { return [backend, "--lang", Commons.I18n.language].concat(args) }

  // Recording is set up once, from the card the panel shows until then.
  readonly property bool needsSetup: !!log && !!log.setup && log.setup.ready === false
  property bool setupBusy: false
  property bool setupFailed: false
  function runSetup() {
    if (setupBusy) return
    setupBusy = true
    setupFailed = false
    setupProc.command = backendCommand(["setup"])
    setupProc.running = true
  }

  property var log: null
  property bool loading: false
  property bool failed: false
  property string view: "history"     // "history" | "original"
  property int level: 1                // 1 brief, 2 medium, 3 full
  property string filter: "all"        // "all" | "agent" | "agent:<name>" | "manual" | "system"

  // Per-entry and per-item overrides of the level, and revealed secrets.
  property var opens: ({})
  property var revealed: ({})

  // Shown only on request, fetched with `reveal`: a private entry's title,
  // request and lines, and the originals of masked lines. The big JSON has
  // neither. Keyed by entry id, "#baseline" for the comparison view.
  property var details: ({})
  property var shownPrivate: ({})
  property string revealLineKey: ""

  // "Seen" bookkeeping: lastSeen is persisted; freshSince is what this
  // viewing compares against, so new entries stay marked while it is open.
  property real lastSeen: 0
  property real freshSince: 0
  property int unseen: 0

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function isOpen(key, byLevel) {
    return opens[key] !== undefined ? opens[key] : byLevel
  }
  function toggleOpen(key, byLevel) {
    var m = Object.assign({}, opens)
    m[key] = !isOpen(key, byLevel)
    opens = m
  }
  function toggleReveal(key) {
    var m = Object.assign({}, revealed)
    m[key] = !m[key]
    revealed = m
  }
  function detailsKey(id) { return id ? id : "#baseline" }
  // Details still match an entry until it changes again (a later recording).
  function detailsFor(e) {
    var d = details[detailsKey(e ? e.id : "")]
    return d && (!e || d.end === e.end) ? d : null
  }
  function fetchDetails(id, lineKey) {
    if (revealProc.running) return
    revealLineKey = lineKey
    revealProc.wanted = id
    revealProc.command = backendCommand(id ? ["reveal", id] : ["reveal", "--baseline"])
    revealProc.running = true
  }
  function revealLine(entryId, key) {
    if (revealed[key] || detailsFor(entryId ? entryById(entryId) : null)) toggleReveal(key)
    else fetchDetails(entryId, key)
  }
  function rawLine(entryId, itemKey, index) {
    var d = details[detailsKey(entryId)]
    var items = d && d.items ? d.items : []
    for (var i = 0; i < items.length; i++) {
      if (items[i].key !== itemKey) continue
      var l = (items[i].lines || [])[index]
      return l ? (l.r !== undefined ? l.r : l.s) : ""
    }
    return ""
  }
  function togglePrivate(id) {
    var m = Object.assign({}, shownPrivate)
    if (m[id]) { delete m[id]; shownPrivate = m; return }
    if (detailsFor(entryById(id))) { m[id] = true; shownPrivate = m; return }
    fetchDetails(id, "")
  }
  // `p`: private or normal, the user's own choice (it wins over detection).
  function markEntry(id, makePrivate) {
    if (markProc.running || !id) return
    var m = Object.assign({}, shownPrivate)
    delete m[id]
    shownPrivate = m
    markProc.command = backendCommand(["mark", String(id), makePrivate ? "private" : "normal"])
    markProc.running = true
  }
  function markCursor() {
    var e = entryById(cursorId)
    if (e) markEntry(e.id, !e.private)
  }
  function setLevel(l) {
    level = l
    opens = ({})
  }
  function setView(v) {
    view = v
    opens = ({})
    if (scroll) scroll.contentY = 0
  }
  function setFilter(f) {
    filter = f
    if (scroll) scroll.contentY = 0
  }

  function entryTime(e) {
    var a = Date.parse(e.start || ""), b = Date.parse(e.end || "")
    return Math.max(isNaN(a) ? 0 : a, isNaN(b) ? 0 : b)
  }
  function isFresh(e) {
    return freshSince > 0 && entryTime(e) > freshSince
  }

  function markSeen() {
    freshSince = lastSeen
    lastSeen = Date.now()
    unseen = 0
    seenFile.setText(new Date(lastSeen).toISOString() + "\n")
  }

  function openFromHotkey() {
    root.controller.show()
    root.markSeen()
    root.refresh()
  }
  function close() {
    revealed = ({})
    details = ({})
    shownPrivate = ({})
    undoPlan = null
    undoResult = null
    deletePlan = null
    deleteResult = null
    root.controller.hide()
  }
  function toggle() {
    if (root.opened) root.close()
    else root.openFromHotkey()
  }
  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  function refresh() {
    if (reader.running) { refreshAgain = true; return }
    loading = true
    reader.command = backendCommand(["json"])
    reader.running = true
  }
  property bool refreshAgain: false

  // ---- Keyboard cursor over the visible history entries.
  property string cursorId: ""
  property var cards: ({})   // entry id -> EntryCard, filled by the cards themselves

  readonly property var visibleIds: {
    var out = []
    for (var i = 0; i < days.length; i++)
      for (var j = 0; j < days[i].entries.length; j++) out.push(days[i].entries[j].id)
    return out
  }
  onVisibleIdsChanged: if (visibleIds.indexOf(cursorId) < 0) cursorId = visibleIds.length > 0 ? visibleIds[0] : ""

  function registerCard(id, item) { cards[id] = item }
  function unregisterCard(id, item) { if (cards[id] === item) delete cards[id] }

  function entryById(id) {
    var entries = log && log.entries ? log.entries : []
    for (var i = 0; i < entries.length; i++) if (entries[i].id === id) return entries[i]
    return null
  }

  function moveCursor(step) {
    if (visibleIds.length === 0) return
    var i = visibleIds.indexOf(cursorId)
    i = i < 0 ? 0 : Math.max(0, Math.min(visibleIds.length - 1, i + step))
    cursorId = visibleIds[i]
    Qt.callLater(ensureVisible, cursorId)
  }

  function ensureVisible(id) {
    var card = cards[id]
    if (!card || !scroll) return
    var body = scroll.contentItem
    var y = card.mapToItem(body, 0, 0).y
    var margin = Style.space(12)
    var maxY = Math.max(0, scroll.contentHeight - scroll.height)
    if (y < scroll.contentY + margin || card.height > scroll.height)
      scroll.contentY = Math.max(0, Math.min(maxY, y - margin))
    else if (y + card.height > scroll.contentY + scroll.height - margin)
      scroll.contentY = Math.max(0, Math.min(maxY, y + card.height - scroll.height + margin))
  }

  function activateCursor() {
    if (deletePlan) return
    if (undoPlan) { confirmUndo(); return }
    if (!cursorId) return
    toggleOpen("e:" + cursorId, level >= 2)
    Qt.callLater(ensureVisible, cursorId)
  }

  function undoCursor() {
    var e = entryById(cursorId)
    if (!e || !e.undoable || e.undone) return
    var m = Object.assign({}, opens)
    m["e:" + e.id] = true
    opens = m
    planUndo(e.id)
  }

  // ---- Undo: a dry run first (shown as a preview in the card), then the real one.
  property var undoPlan: null
  property var undoResult: null
  property bool undoBusy: false

  function planUndo(id) {
    if (undoBusy) return
    undoResult = null
    undoPlan = null
    deletePlan = null
    undoBusy = true
    undoProc.dry = true
    undoProc.command = backendCommand(["undo", String(id), "--dry-run"])
    undoProc.running = true
  }
  function confirmUndo() {
    if (undoBusy || !undoPlan) return
    undoBusy = true
    undoProc.dry = false
    undoProc.command = backendCommand(["undo", String(undoPlan.id)])
    undoProc.running = true
  }
  function cancelUndo() {
    undoPlan = null
  }

  Process {
    id: undoProc
    property bool dry: true
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.undoBusy = false
        var res = null
        try { res = JSON.parse(String(text || "")) } catch (e) { res = null }
        if (!res || typeof res !== "object") res = { ok: false, error: "", id: root.undoPlan ? root.undoPlan.id : "" }
        if (undoProc.dry && res.ok) {
          root.undoPlan = res
        } else {
          if (!res.id && root.undoPlan) res.id = root.undoPlan.id
          root.undoPlan = null
          root.undoResult = res
          root.refresh()
        }
      }
    }
  }

  // ---- Delete: forget an entry, or forget it and purge the lines it added.
  // A dry run of both first (shown as a preview in the card), then the real one.
  property var deletePlan: null
  property var deleteResult: null
  property bool deleteBusy: false
  property string deleteWaiting: ""     // entry id while the preview is being made
  property string deleteChoice: "forget" // "forget" | "purge"
  property string deleteMessage: ""
  readonly property bool canPurge: !!deletePlan && !!deletePlan.purge && deletePlan.purge.ok === true

  function deleteCursor() {
    var e = entryById(cursorId)
    if (!e) return
    var m = Object.assign({}, opens)
    m["e:" + e.id] = true
    opens = m
    planDelete(e.id)
  }
  function planDelete(id) {
    if (deleteBusy || !id) return
    undoPlan = null
    deletePlan = null
    deleteResult = null
    deleteChoice = "forget"
    deleteBusy = true
    deleteWaiting = String(id)
    deleteProc.dry = true
    deleteProc.command = backendCommand(["forget", String(id), "--purge", "--dry-run"])
    deleteProc.running = true
  }
  function toggleDeleteChoice() {
    if (deletePlan) deleteChoice = deleteChoice === "forget" && canPurge ? "purge" : "forget"
  }
  function confirmDelete() {
    if (deleteBusy || !deletePlan) return
    deleteBusy = true
    deleteWaiting = String(deletePlan.id)
    deleteProc.dry = false
    deleteProc.purged = deleteChoice === "purge" && canPurge
    deleteProc.command = backendCommand(["forget", String(deletePlan.id)].concat(deleteProc.purged ? ["--purge"] : []))
    deleteProc.running = true
  }
  function cancelDelete() {
    deletePlan = null
  }
  // What the panel keeps of an entry (fetched lines, open states) goes with
  // it. A purge changes other entries too: then all fetched lines go.
  function dropCaches(id, all) {
    var d = Object.assign({}, details), s = Object.assign({}, shownPrivate), r = Object.assign({}, revealed), o = Object.assign({}, opens)
    delete d[detailsKey(id)]
    delete s[id]
    for (var k in r) if (all || k.indexOf(id + "/") === 0) delete r[k]
    for (var k2 in o) if (k2 === "e:" + id || k2.indexOf("i:" + id + "/") === 0) delete o[k2]
    details = all ? ({}) : d
    shownPrivate = s
    revealed = r
    opens = o
  }

  Process {
    id: deleteProc
    property bool dry: true
    property bool purged: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.deleteBusy = false
        var id = root.deleteWaiting
        root.deleteWaiting = ""
        var res = null
        try { res = JSON.parse(String(text || "")) } catch (e) { res = null }
        if (!res || typeof res !== "object") res = { ok: false, error: "" }
        if (!res.id) res.id = id
        if (deleteProc.dry && res.ok) {
          root.deletePlan = res
          return
        }
        root.deletePlan = null
        if (!deleteProc.dry && res.ok) {
          root.dropCaches(id, deleteProc.purged)
          root.deleteMessage = strings.t(deleteProc.purged ? "delete.donePurged" : "delete.done")
          deleteMessageTimer.restart()
        } else {
          root.deleteResult = res
        }
        root.refresh()
      }
    }
  }
  Timer {
    id: deleteMessageTimer
    interval: 6000
    onTriggered: root.deleteMessage = ""
  }

  // Counts unseen entries straight from the stored log, without the full
  // JSON build, so the bar badge costs no process.
  function countUnseen(raw) {
    var list
    try { list = JSON.parse(raw) } catch (e) { return }
    if (!Array.isArray(list)) return
    var n = 0
    for (var i = 0; i < list.length && i < 5000; i++) if (lastSeen > 0 && entryTime(list[i]) > lastSeen) n++
    unseen = root.opened ? 0 : n
  }

  // Entries from before schema 2 may have no "agent": they count as their kind.
  function entryKind(e) { return e.kind === "agent" || e.kind === "manual" ? e.kind : "system" }
  function entryAgent(e) { return e.agent && e.agent.name ? String(e.agent.name) : "" }
  function matchesFilter(e, f) {
    if (f === "all") return true
    if (f.indexOf("agent:") === 0) return entryKind(e) === "agent" && entryAgent(e) === f.slice(6)
    return entryKind(e) === f
  }
  readonly property bool agentFilter: filter === "agent" || filter.indexOf("agent:") === 0

  readonly property var counts: {
    var c = { all: 0, agent: 0, manual: 0, system: 0 }
    var entries = log && log.entries ? log.entries : []
    for (var i = 0; i < entries.length; i++) {
      c.all++
      c[entryKind(entries[i])]++
    }
    return c
  }

  // The agents in the log, most changes first: [{ name, label, count }].
  readonly property var agents: {
    var by = {}
    var out = []
    var entries = log && log.entries ? log.entries : []
    for (var i = 0; i < entries.length; i++) {
      var e = entries[i]
      if (entryKind(e) !== "agent") continue
      var n = entryAgent(e) || "unknown"
      if (!by[n]) {
        by[n] = { name: n, label: (e.agent && e.agent.label) || n, count: 0 }
        out.push(by[n])
      }
      by[n].count++
    }
    out.sort(function(a, b) { return b.count - a.count })
    return out
  }
  readonly property var filterOrder: {
    var out = ["all", "agent"]
    if (agents.length > 1) for (var i = 0; i < agents.length; i++) out.push("agent:" + agents[i].name)
    return out.concat(["manual", "system"])
  }
  function agentIcon(name) {
    if (name === "claude") return "\u{F0AF0}"
    if (name === "grok") return "\u{F0AF4}"
    if (name === "pi") return "\u{F0AFD}"
    return "\u{F167A}"
  }

  // History grouped by day, newest first, after the filter.
  readonly property var days: {
    var out = []
    var entries = log && log.entries ? log.entries : []
    var loc = Qt.locale(Commons.I18n.formatLocale)
    var today = new Date()
    var yesterday = new Date(today.getTime() - 86400000)
    function same(a, b) { return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate() }
    for (var i = 0; i < entries.length; i++) {
      var e = entries[i]
      if (!matchesFilter(e, filter)) continue
      var d = new Date(e.start)
      var label = isNaN(d.getTime()) ? "–"
        : same(d, today) ? strings.t("today") + " · " + d.toLocaleDateString(loc, strings.t("format.day"))
        : same(d, yesterday) ? strings.t("yesterday") + " · " + d.toLocaleDateString(loc, strings.t("format.day"))
        : d.toLocaleDateString(loc, strings.t("format.dayYear"))
      if (out.length === 0 || out[out.length - 1].label !== label) out.push({ label: label, entries: [] })
      out[out.length - 1].entries.push(e)
    }
    return out
  }

  readonly property string statsText: {
    if (!log || needsSetup) return ""
    var d = new Date(log.install)
    var since = isNaN(d.getTime()) ? "" : d.toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), strings.t("format.date"))
    var files = log.stats ? log.stats.files || 0 : 0
    var text = strings.t("stats").arg(since)
      .arg(strings.tn("entries", counts.all).arg(Commons.I18n.formatNumber(counts.all)))
      .arg(strings.tn("files", files).arg(Commons.I18n.formatNumber(files)))
    // Changes per agent: brand names and numbers, nothing to translate.
    for (var i = 0; i < agents.length; i++)
      text += "  ·  " + agentIcon(agents[i].name) + " " + agents[i].label + " " + Commons.I18n.formatNumber(agents[i].count)
    return text
  }

  property Flickable scroll: null

  Process {
    id: reader
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.loading = false
        var raw = String(text || "")
        if (raw.length > 0 && raw.length <= 16 * 1024 * 1024) {
          try {
            var parsed = JSON.parse(raw)
            if (!parsed || !Array.isArray(parsed.entries)) throw new Error("shape")
            root.log = parsed
            root.failed = false
          } catch (e) {
            root.failed = !root.log
          }
        } else {
          root.failed = !root.log
        }
        if (root.refreshAgain) {
          root.refreshAgain = false
          Qt.callLater(root.refresh)
        }
      }
    }
  }

  Process {
    id: revealProc
    property string wanted: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var res = null
        try { res = JSON.parse(String(text || "")) } catch (e) { res = null }
        if (!res || res.ok !== true) return
        var id = revealProc.wanted
        var d = Object.assign({}, root.details)
        d[root.detailsKey(id)] = res
        root.details = d
        if (root.revealLineKey) {
          var r = Object.assign({}, root.revealed)
          r[root.revealLineKey] = true
          root.revealed = r
        } else if (id) {
          var s = Object.assign({}, root.shownPrivate)
          s[id] = true
          root.shownPrivate = s
        }
      }
    }
  }

  Process {
    id: markProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.refresh()
    }
  }

  Process {
    id: setupProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.setupBusy = false
        var res = null
        try { res = JSON.parse(String(text || "")) } catch (e) { res = null }
        root.setupFailed = !res || res.ready !== true
        root.refresh()
      }
    }
  }

  // The backend's texts (statuses, group titles) come in the language they
  // were asked for: ask again when the language changes.
  Connections {
    target: Commons.I18n
    function onLanguageChanged() { if (root.opened) root.refresh() }
  }

  FileView {
    id: seenFile
    path: root.dataDir + "/seen"
    printErrors: false
    onLoaded: {
      var t = Date.parse(String(text()).trim())
      if (!isNaN(t)) root.lastSeen = t
      entriesFile.reload()
    }
  }

  FileView {
    id: entriesFile
    path: root.dataDir + "/entries.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      root.countUnseen(text())
      if (root.opened) liveRefresh.restart()
    }
  }

  // Several writes land together (record, then the summary): read once.
  Timer {
    id: liveRefresh
    interval: 800
    onTriggered: root.refresh()
  }

  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.openFromHotkey() }
    function close(): void { root.close() }
    function show(): void { root.openFromHotkey() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function detail(n: string): void { root.setLevel(Math.max(1, Math.min(3, Number(n) || 1))) }
    function showView(v: string): void { root.setView(v === "original" ? "original" : "history") }
    function planUndo(id: string): void { root.planUndo(id) }
    function confirmUndo(): void { root.confirmUndo() }
    function cancelUndo(): void { root.cancelUndo() }
    function planDelete(id: string): void { root.planDelete(id) }
    function confirmDelete(choice: string): void {
      root.deleteChoice = choice === "purge" && root.canPurge ? "purge" : "forget"
      root.confirmDelete()
    }
    function cancelDelete(): void { root.cancelDelete() }
    function showFilter(f: string): void {
      root.setFilter(["agent", "manual", "system"].indexOf(f) >= 0 || /^agent:[a-z][a-z0-9-]{0,19}$/.test(f) ? f : "all")
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(700))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(780))

    content: PanelKeyCatcher {
      id: keys
      anchors.fill: parent
      implicitHeight: header.implicitHeight + Style.space(12) + body.implicitHeight
      onCloseRequested: root.deletePlan ? root.cancelDelete() : root.undoPlan ? root.cancelUndo() : root.close()
      onActivateRequested: function(modifiers) { if (root.view === "history") root.activateCursor() }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onMoveRequested: function(dx, dy) {
        if (root.view === "history" && dy !== 0 && !root.undoPlan && !root.deletePlan) { root.moveCursor(dy); return }
        flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, flick.contentY + dy * Style.space(80)))
      }
      onTextKey: function(t, modifiers) {
        if (t === "1" || t === "2" || t === "3") root.setLevel(Number(t))
        else if (t === "v") root.setView(root.view === "history" ? "original" : "history")
        else if (t === "f") {
          var order = root.filterOrder
          root.setFilter(order[(order.indexOf(root.filter) + 1) % order.length])
        }
        else if (t === "r") root.refresh()
        else if (t === "u" && root.view === "history") root.undoCursor()
        else if (t === "p" && root.view === "history") root.markCursor()
        else if (t === "d" && root.view === "history") root.deleteCursor()
        else if (t === "t" && root.deletePlan) root.toggleDeleteChoice()
        else if (t === "y" && root.deletePlan) root.confirmDelete()
        else if (t === "y" && root.undoPlan) root.confirmUndo()
      }

      // ---- Header: title, stats, switches.
      Column {
        id: header
        width: parent.width
        spacing: Style.space(10)

        Item {
          width: parent.width
          height: titleText.implicitHeight
          Txt {
            id: titleText
            text: "\u{F02DA}  " + strings.t("title")
            font.pixelSize: Style.font.title
            font.bold: true
          }
          Txt {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: root.loading && root.log ? "\u{F0450}  " + root.statsText : root.statsText
            dim: 1.7
            font.pixelSize: Style.font.caption
          }
        }

        Item {
          width: parent.width
          height: Math.max(viewGroup.implicitHeight, levelGroup.implicitHeight)
          ButtonGroup {
            id: viewGroup
            focusable: false
            fontSize: Style.font.bodySmall
            options: [{ value: "history", label: "\u{F0BD4}  " + strings.t("view.history") },
                      { value: "original", label: "\u{F08AA}  " + strings.t("view.original") }]
            value: root.view
            onChanged: function(v) { root.setView(v) }
          }
          ButtonGroup {
            id: levelGroup
            anchors.right: parent.right
            focusable: false
            fontSize: Style.font.bodySmall
            options: [{ value: "1", label: strings.t("level.1") }, { value: "2", label: strings.t("level.2") }, { value: "3", label: strings.t("level.3") }]
            value: String(root.level)
            onChanged: function(v) { root.setLevel(Number(v)) }
          }
        }

        ButtonGroup {
          visible: root.view === "history"
          focusable: false
          fontSize: Style.font.caption
          spacing: Style.space(6)
          options: [
            { value: "all", label: strings.t("filter.all") + "  " + root.counts.all },
            { value: "agent", label: "\u{F167A}  " + strings.t("filter.agents") + (root.agents.length > 1 ? " \u{F0140}" : "")
                                     + "  " + root.counts.agent },
            { value: "manual", label: "\u{F06BC}  " + strings.t("kind.manual") + "  " + root.counts.manual },
            { value: "system", label: "\u{F08BB}  " + strings.t("kind.system") + "  " + root.counts.system }
          ]
          value: root.agentFilter ? "agent" : root.filter
          onChanged: function(v) { root.setFilter(v) }
        }

        // Under "Agents": one button per agent, when there is more than one.
        ButtonGroup {
          visible: root.view === "history" && root.agentFilter && root.agents.length > 1
          x: Style.space(12)
          focusable: false
          fontSize: Style.font.caption
          spacing: Style.space(6)
          options: {
            var out = [{ value: "agent", label: strings.t("filter.allAgents") + "  " + root.counts.agent }]
            for (var i = 0; i < root.agents.length; i++)
              out.push({ value: "agent:" + root.agents[i].name,
                         label: root.agentIcon(root.agents[i].name) + "  " + root.agents[i].label + "  " + root.agents[i].count })
            return out
          }
          value: root.filter
          onChanged: function(v) { root.setFilter(v) }
        }

        Txt {
          text: root.view === "history" ? strings.t("hint") : strings.t("hint.original")
          dim: 2.2
          font.pixelSize: Style.font.caption
        }

        Txt {
          visible: root.deleteMessage !== ""
          text: "\u{F012C}  " + root.deleteMessage
          color: Commons.Color.accent
          font.pixelSize: Style.font.caption
        }

        Rectangle {
          width: parent.width
          height: Style.spacing.hairline
          color: Commons.Color.popups.text
          opacity: 0.12
        }
      }

      Flickable {
        id: flick
        anchors.top: header.bottom
        anchors.topMargin: Style.space(12)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentWidth: width
        contentHeight: body.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        Component.onCompleted: root.scroll = flick

        Column {
          id: body
          width: flick.width - Style.space(8)
          spacing: Style.space(14)

          Txt {
            visible: !root.log
            text: root.failed ? strings.t("failed").arg(root.backend) : strings.t("loading")
            dim: 1.6
            font.italic: true
          }

          // ---- First run: say what setting up does, and do it on request.
          Column {
            visible: root.needsSetup
            width: body.width
            spacing: Style.space(8)

            Txt {
              text: strings.t("setup.title")
              font.pixelSize: Style.font.subtitle
              font.bold: true
            }
            Txt {
              width: parent.width
              text: strings.t("setup.text")
              wrapMode: Text.Wrap
              dim: 1.3
            }
            Repeater {
              model: !root.needsSetup ? []
                : [strings.t("setup.repo").arg(root.log.setup.data || ""), strings.t("setup.timer")]
                  .concat(root.log.setup.claude ? [strings.t("setup.hook")] : [])
                  .concat([strings.t("setup.command"), strings.t("setup.summaries")])
              Txt {
                required property var modelData
                x: Style.space(8)
                width: parent.width - x
                text: "•  " + modelData
                wrapMode: Text.Wrap
                dim: 1.5
                font.pixelSize: Style.font.bodySmall
              }
            }
            Button {
              bordered: true
              active: true
              text: root.setupBusy ? strings.t("setup.busy") : strings.t("setup.button")
              iconText: "\u{F02DA}"
              enabled: !root.setupBusy
              onClicked: root.runSetup()
            }
            Txt {
              visible: root.setupFailed
              width: parent.width
              text: strings.t("setup.failed").arg(root.backend)
              wrapMode: Text.Wrap
              color: Commons.Color.urgent
              font.pixelSize: Style.font.caption
            }
          }

          // ---- History.
          Repeater {
            model: root.view === "history" ? root.days : []

            Column {
              id: day
              required property var modelData
              width: body.width
              spacing: Style.space(2)

              Txt {
                bottomPadding: Style.space(6)
                text: day.modelData.label
                font.pixelSize: Style.font.caption
                font.bold: true
                font.capitalization: Font.AllUppercase
                font.letterSpacing: Style.space(1)
                dim: 1.6
              }

              Repeater {
                model: day.modelData.entries

                EntryCard {
                  required property var modelData
                  required property int index
                  width: day.width
                  entry: modelData
                  level: root.level
                  panel: root
                  catalog: strings
                  fresh: root.isFresh(modelData)
                  lastInDay: index === day.modelData.entries.length - 1
                  hasCursor: root.cursorId === modelData.id
                  expanded: root.isOpen("e:" + modelData.id, root.level >= 2)
                  onToggled: {
                    root.cursorId = modelData.id
                    root.toggleOpen("e:" + modelData.id, root.level >= 2)
                  }
                }
              }
            }
          }

          // ---- Compared to the original install.
          Repeater {
            model: root.view === "original" && root.log ? (root.log.baseline || []) : []

            Column {
              id: group
              required property var modelData
              readonly property string groupKey: "g:" + (modelData.id || modelData.title)
              readonly property bool groupOpen: root.isOpen(groupKey, root.level >= 2)
              width: body.width
              spacing: Style.space(6)

              Item {
                width: parent.width
                height: groupTitle.implicitHeight + Style.space(8)
                Rectangle {
                  anchors.fill: parent
                  anchors.leftMargin: -Style.space(6)
                  anchors.rightMargin: -Style.space(6)
                  radius: Style.space(6)
                  color: Commons.Color.popups.text
                  opacity: groupHover.containsMouse ? 0.06 : 0.03
                }
                MouseArea {
                  id: groupHover
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.toggleOpen(group.groupKey, root.level >= 2)
                }
                Txt {
                  id: groupTitle
                  anchors.verticalCenter: parent.verticalCenter
                  text: group.modelData.title
                  font.pixelSize: Style.font.subtitle
                  font.bold: true
                }
                Txt {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.tn("items", group.modelData.items.length).arg(Commons.I18n.formatNumber(group.modelData.items.length))
                        + "  " + (group.groupOpen ? "\u{F0140}" : "\u{F0142}")
                  dim: 1.7
                  font.pixelSize: Style.font.caption
                }
              }

              Repeater {
                model: group.groupOpen ? group.modelData.items : []
                ItemBlock {
                  required property var modelData
                  readonly property string key: "base/" + modelData.key
                  x: Style.space(8)
                  width: group.width - x
                  model: modelData
                  uid: key
                  panel: root
                  catalog: strings
                  expanded: root.isOpen("i:" + key, root.level >= 3)
                  onToggled: root.toggleOpen("i:" + key, root.level >= 3)
                }
              }
            }
          }

          Txt {
            visible: root.log && !root.needsSetup && root.view === "history" && root.days.length === 0
            text: root.filter === "all" ? strings.t("empty") : strings.t("emptyFilter")
            dim: 1.6
            font.italic: true
          }
        }
      }
    }
  }
}
