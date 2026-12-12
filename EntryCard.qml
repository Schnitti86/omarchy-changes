import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// One entry of the history, drawn on a timeline: time on the left, a dot in
// the colour of who made the change on the rail, the short statement on the
// right. Expanded it becomes a card with a meta line (who, when, how much),
// the summary, the request that started it and the changed things. A
// private entry shows only who, when and how many files until "Show"
// fetches the rest.
Item {
  id: card

  property var entry: ({})
  property bool expanded: false
  property bool fresh: false
  property bool lastInDay: false
  property bool hasCursor: false

  Component.onCompleted: if (panel) panel.registerCard(entry.id, card)
  Component.onDestruction: if (panel) panel.unregisterCard(entry.id, card)
  property int level: 1
  property var panel: null
  property var catalog: null

  signal toggled()

  readonly property int timeWidth: Style.space(46)
  readonly property int railWidth: Style.space(26)
  readonly property int contentX: timeWidth + railWidth
  readonly property color kindColor: entry.kind === "agent" ? Commons.Color.accent
                                   : entry.kind === "manual" ? Commons.Color.warning
                                   : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.6)
  readonly property bool isPrivate: entry.private === true
  readonly property var shown: isPrivate && panel && panel.shownPrivate[entry.id] ? panel.detailsFor(entry) : null
  readonly property bool hidden: isPrivate && !shown
  // Title, summary, request and items: the entry's own, or a private one's once shown.
  readonly property var content: shown || entry
  readonly property int fileCount: {
    if (entry.fileCount !== undefined) return entry.fileCount
    var n = 0
    var items = entry.items || []
    for (var i = 0; i < items.length; i++) if (items[i].kind !== "command") n++
    return n
  }

  implicitHeight: column.implicitHeight + Style.space(14)

  readonly property var plan: panel && panel.undoPlan && panel.undoPlan.id === entry.id ? panel.undoPlan : null
  readonly property var result: panel && panel.undoResult && panel.undoResult.id === entry.id ? panel.undoResult : null
  readonly property var dplan: panel && panel.deletePlan && panel.deletePlan.id === entry.id ? panel.deletePlan : null
  readonly property var dresult: panel && panel.deleteResult && panel.deleteResult.id === entry.id ? panel.deleteResult : null
  readonly property bool purging: !!dplan && panel.deleteChoice === "purge"
  // The preview of a purge: what it takes out, which other entries change.
  readonly property var purgePlan: dplan && dplan.purge ? dplan.purge : null
  readonly property var purgeOthers: {
    var out = []
    var list = purgePlan && purgePlan.ok ? purgePlan.entries || [] : []
    for (var i = 0; i < list.length; i++) if (list[i].id !== entry.id) out.push(list[i])
    return out
  }
  // Still there afterwards: the agent's own log, summaries sent, copies of the log.
  readonly property var leftovers: {
    var out = []
    if (!dplan || !catalog) return out
    var r = dplan.remains || {}
    var logs = r.transcripts || []
    for (var i = 0; i < logs.length && i < 3; i++) out.push(catalog.t("delete.transcript").arg(logs[i]))
    var p = purging && purgePlan ? purgePlan.remains || {} : {}
    var sent = Math.max(r.summaries_sent || 0, p.summaries_sent || 0)
    if (sent > 0) out.push(catalog.tn("delete.summaries", sent).arg(Commons.I18n.formatNumber(sent)))
    if ((p.agent_logs || []).length > 0) out.push(catalog.t("delete.agentLogs").arg(p.agent_logs.join(", ")))
    var b = []
    for (var j = 0; j < (p.backups || []).length; j++) b.push(p.backups[j].folder)
    if (b.length > 0) out.push(catalog.t("delete.backups").arg(b.join(", ")))
    return out
  }
  readonly property bool needsPassword: {
    var r = plan ? plan.restore || [] : []
    for (var i = 0; i < r.length; i++) if (r[i].root) return true
    return false
  }

  // Who made it. Entries from before schema 2 may have no "agent".
  readonly property var agentInfo: entry.agent || ({})
  readonly property string whoText: {
    if (!catalog) return ""
    if (entry.kind !== "agent") return catalog.t("kind." + (entry.kind || "system"))
    var who = agentInfo.label || catalog.t("kind.agent")
    return agentInfo.modelLabel ? who + " · " + agentInfo.modelLabel : who
  }

  function kindIcon(k) {
    if (entry.undoes) return "\u{F054C}"
    if (k === "agent") return panel ? panel.agentIcon(agentInfo.name || "") : "\u{F167A}"
    if (k === "manual") return "\u{F06BC}"
    return "\u{F08BB}"
  }

  function timeText(iso) {
    var d = new Date(iso)
    if (isNaN(d.getTime())) return ""
    return d.toLocaleTimeString(Qt.locale(Commons.I18n.formatLocale), "HH:mm")
  }

  function metaText() {
    if (!catalog) return ""
    var parts = [whoText]
    if ((entry.steps || 0) > 1) parts.push(catalog.t("step").arg(Commons.I18n.formatNumber(entry.step)).arg(Commons.I18n.formatNumber(entry.steps)))
    var a = timeText(entry.start), b = timeText(entry.end)
    parts.push(b && b !== a ? a + "–" + b : a)
    if (fileCount > 0) parts.push(catalog.tn("files", fileCount).arg(Commons.I18n.formatNumber(fileCount)))
    var subs = agentInfo.subagents || 0
    if (subs > 0) parts.push(catalog.tn("subagents", subs).arg(Commons.I18n.formatNumber(subs)))
    var more = agentInfo.models || []
    if (more.length > 0) parts.push(catalog.t("models.also").arg(more.join(", ")))
    return parts.join("  ·  ")
  }

  // ---- Timeline rail: a line through the day, a dot per entry.
  Rectangle {
    x: card.timeWidth + card.railWidth / 2 - width / 2
    y: Style.space(14)
    width: Style.space(2)
    height: card.lastInDay ? 0 : card.height - Style.space(6)
    color: Commons.Color.popups.text
    opacity: 0.12
  }
  Rectangle {
    id: dot
    x: card.timeWidth + card.railWidth / 2 - width / 2
    y: Style.space(4)
    width: Style.space(18)
    height: width
    radius: width / 2
    color: Commons.Color.popups.background
    border.width: Style.space(2)
    border.color: card.kindColor
    Txt {
      anchors.centerIn: parent
      text: card.kindIcon(card.entry.kind)
      color: card.kindColor
      font.pixelSize: Style.font.caption
    }
  }

  // ---- Card background when open, hover when closed.
  Rectangle {
    x: card.contentX - Style.space(8)
    width: card.width - x
    height: column.implicitHeight + Style.space(8)
    radius: Style.space(8)
    color: Commons.Color.popups.text
    opacity: card.expanded ? 0.045 : (headHover.containsMouse || card.hasCursor ? 0.06 : 0)
  }
  // The keyboard cursor: a thin accent frame around the card.
  Rectangle {
    visible: card.hasCursor
    x: card.contentX - Style.space(8)
    width: card.width - x
    height: column.implicitHeight + Style.space(8)
    radius: Style.space(8)
    color: "transparent"
    border.width: Style.space(1)
    border.color: Commons.Color.accent
    opacity: 0.55
  }

  Txt {
    width: card.timeWidth
    y: Style.space(5)
    text: card.timeText(card.entry.start)
    dim: 1.8
    font.pixelSize: Style.font.bodySmall
  }

  Column {
    id: column
    x: card.contentX
    y: Style.space(4)
    width: card.width - x - Style.space(8)
    spacing: Style.space(7)

    // Header: the short statement.
    Item {
      width: parent.width
      height: Math.max(title.implicitHeight, Style.space(20))

      MouseArea {
        id: headHover
        anchors.fill: parent
        anchors.margins: -Style.space(4)
        cursorShape: Qt.PointingHandCursor
        hoverEnabled: true
        onClicked: card.toggled()
      }

      Txt {
        id: title
        anchors.left: parent.left
        anchors.right: badges.left
        anchors.rightMargin: Style.space(8)
        text: (card.isPrivate ? "\u{F033E}  " : "") + (card.content.title || "")
        wrapMode: Text.Wrap
        font.pixelSize: Style.font.subtitle
        font.bold: card.expanded
      }
      Row {
        id: badges
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.topMargin: Style.space(2)
        spacing: Style.space(8)

        // The agent and its model, short: "Opus 5.5".
        Txt {
          visible: card.entry.kind === "agent" && text !== ""
          anchors.verticalCenter: parent.verticalCenter
          text: card.agentInfo.modelLabel || card.agentInfo.label || ""
          color: card.kindColor
          opacity: 0.8
          font.pixelSize: Style.font.caption
        }
        Rectangle {
          visible: card.fresh
          width: freshText.implicitWidth + Style.space(10)
          height: freshText.implicitHeight + Style.space(2)
          radius: height / 2
          color: Commons.Color.accent
          Txt {
            id: freshText
            anchors.centerIn: parent
            text: card.catalog ? card.catalog.t("new") : ""
            color: Commons.Color.popups.background
            font.pixelSize: Style.font.caption
            font.bold: true
          }
        }
        Txt {
          text: card.expanded ? "\u{F0140}" : "\u{F0142}"
          dim: 1.6
        }
      }
    }

    // Body.
    Column {
      visible: card.expanded
      width: parent.width
      spacing: Style.space(8)

      Txt {
        text: card.metaText()
        color: card.kindColor
        font.pixelSize: Style.font.caption
      }

      // Private: why, and the choice to show it or to make it normal again.
      Row {
        visible: card.isPrivate
        width: parent.width
        spacing: Style.space(10)
        Txt {
          anchors.verticalCenter: parent.verticalCenter
          text: card.catalog && card.isPrivate
                ? "\u{F033E}  " + card.catalog.t("private.why").arg(card.entry.why || "") + (card.hidden ? "  ·  " + card.catalog.t("private.hidden") : "")
                : ""
          dim: 1.4
          font.pixelSize: Style.font.caption
        }
        Button {
          bordered: true
          text: card.catalog ? card.catalog.t(card.hidden ? "private.show" : "private.hide") : ""
          iconText: card.hidden ? "\u{F0208}" : "\u{F0209}"
          fontSize: Style.font.caption
          iconSize: Style.font.bodySmall
          onClicked: if (card.panel) card.panel.togglePrivate(card.entry.id)
        }
      }

      Txt {
        width: parent.width
        visible: !card.isPrivate && (card.entry.hint || "") !== ""
        text: card.entry.hint || ""
        wrapMode: Text.Wrap
        dim: 1.9
        font.pixelSize: Style.font.caption
        font.italic: true
      }

      Txt {
        width: parent.width
        visible: text !== ""
        text: card.content.summary || (card.entry.pending && !card.isPrivate && card.catalog ? card.catalog.t("pending") : "")
        wrapMode: Text.Wrap
        dim: card.content.summary ? 1.1 : 1.8
        font.italic: !card.content.summary
        lineHeight: 1.15
      }

      // The request that started it, as a quote.
      Item {
        width: parent.width
        visible: card.entry.kind === "agent" && (card.content.prompts || []).length > 0
        height: visible ? quote.implicitHeight : 0
        Rectangle {
          width: Style.space(2)
          height: parent.height
          color: card.kindColor
          opacity: 0.5
        }
        Txt {
          id: quote
          x: Style.space(10)
          width: parent.width - x
          text: card.catalog && parent.visible
                ? card.catalog.t("request").arg(String(card.content.prompts[0]).slice(0, 240) + (String(card.content.prompts[0]).length > 240 ? " …" : ""))
                : ""
          wrapMode: Text.Wrap
          dim: 1.7
          font.pixelSize: Style.font.caption
          font.italic: true
        }
      }

      Repeater {
        model: card.expanded ? (card.content.items || []) : []

        ItemBlock {
          required property var modelData
          readonly property string key: card.entry.id + "/" + modelData.key
          width: parent.width
          model: modelData
          uid: key
          entryId: card.entry.id
          panel: card.panel
          catalog: card.catalog
          expanded: card.panel ? card.panel.isOpen("i:" + key, card.level >= 3) : false
          onToggled: if (card.panel) card.panel.toggleOpen("i:" + key, card.level >= 3)
        }
      }

      // ---- Undo: button, confirmation with a preview, result.
      Item { width: 1; height: Style.space(2) }

      Txt {
        visible: !!card.entry.undone
        text: card.catalog && visible ? "\u{F054C}  " + card.catalog.t("undo.done").arg(card.timeText(card.entry.undone)) : ""
        dim: 1.6
        font.pixelSize: Style.font.caption
        font.italic: true
      }

      Row {
        visible: !card.plan && !card.dplan
        spacing: Style.space(10)
        Button {
          visible: !!card.entry.undoable && !card.entry.undone
          bordered: true
          text: card.catalog ? card.catalog.t("undo.button") : ""
          iconText: "\u{F054C}"
          fontSize: Style.font.caption
          iconSize: Style.font.bodySmall
          enabled: card.panel && !card.panel.undoBusy
          onClicked: card.panel.planUndo(card.entry.id)
        }
        Txt {
          visible: !card.entry.undoable && !card.entry.undone && card.fileCount > 0 && card.entry.kind !== "system"
          text: card.catalog ? card.catalog.t("undo.unavailable") : ""
          dim: 2
          font.pixelSize: Style.font.caption
          font.italic: true
        }
        // Same as the key p.
        Button {
          text: card.catalog ? card.catalog.t(card.isPrivate ? "private.unmake" : "private.make") : ""
          iconText: card.isPrivate ? "\u{F033F}" : "\u{F033E}"
          fontSize: Style.font.caption
          iconSize: Style.font.bodySmall
          onClicked: if (card.panel) card.panel.markEntry(card.entry.id, !card.isPrivate)
        }
        // Same as the key d.
        Button {
          text: card.catalog ? card.catalog.t("delete.button") : ""
          iconText: "\u{F0A7A}"
          fontSize: Style.font.caption
          iconSize: Style.font.bodySmall
          enabled: card.panel && !card.panel.deleteBusy
          onClicked: if (card.panel) card.panel.planDelete(card.entry.id)
        }
      }

      Txt {
        visible: !!card.panel && card.panel.deleteWaiting === card.entry.id && !card.dplan
        text: card.catalog && visible ? "\u{F0450}  " + card.catalog.t("delete.checking") : ""
        dim: 1.7
        font.pixelSize: Style.font.caption
        font.italic: true
      }

      // ---- Delete: forget, or forget and purge; a preview first.
      Rectangle {
        visible: !!card.dplan
        width: parent.width
        height: visible ? dconfirm.implicitHeight + Style.space(20) : 0
        radius: Style.space(8)
        color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.07)
        border.width: Style.spacing.hairline
        border.color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.45)

        Column {
          id: dconfirm
          x: Style.space(12)
          y: Style.space(10)
          width: parent.width - Style.space(24)
          spacing: Style.space(6)

          Txt {
            text: card.catalog ? card.catalog.t("delete.ask") : ""
            font.bold: true
          }
          Row {
            spacing: Style.space(8)
            Button {
              bordered: true
              selected: !card.purging
              active: !card.purging
              text: card.catalog ? card.catalog.t("delete.forget") : ""
              fontSize: Style.font.caption
              onClicked: if (card.panel) card.panel.deleteChoice = "forget"
            }
            Button {
              bordered: true
              selected: card.purging
              active: card.purging
              enabled: !!card.panel && card.panel.canPurge
              text: card.catalog ? card.catalog.t("delete.purge") : ""
              fontSize: Style.font.caption
              onClicked: if (card.panel) card.panel.deleteChoice = "purge"
            }
          }
          Txt {
            width: dconfirm.width
            text: card.catalog ? card.catalog.t("delete.forgetText") : ""
            wrapMode: Text.Wrap
            dim: 1.3
            font.pixelSize: Style.font.caption
          }
          Txt {
            visible: !!card.purgePlan && card.purgePlan.ok === true
            width: dconfirm.width
            text: !card.catalog || !visible ? ""
                  : card.catalog.tn("delete.purgeText", card.purgePlan.lines || 0)
                      .arg(Commons.I18n.formatNumber(card.purgePlan.lines || 0))
                      .arg(Commons.I18n.formatNumber(card.purgePlan.blobs || 0))
                      .arg(Commons.I18n.formatNumber(card.purgePlan.commits || 0))
            wrapMode: Text.Wrap
            color: card.purging ? Commons.Color.urgent : Commons.Color.popups.text
            opacity: card.purging ? 1 : 0.6
            font.pixelSize: Style.font.caption
          }
          Txt {
            visible: card.purging && card.purgeOthers.length > 0
            width: dconfirm.width
            text: card.catalog && visible ? card.catalog.tn("delete.changes", card.purgeOthers.length).arg(Commons.I18n.formatNumber(card.purgeOthers.length)) : ""
            wrapMode: Text.Wrap
            color: Commons.Color.urgent
            font.pixelSize: Style.font.caption
          }
          Repeater {
            model: card.purging ? card.purgeOthers.slice(0, 6) : []
            Txt {
              required property var modelData
              width: dconfirm.width
              text: "–  " + modelData.title + "  ·  " + (modelData.paths || []).join(", ")
              elide: Text.ElideRight
              dim: 1.5
              font.pixelSize: Style.font.caption
            }
          }
          Txt {
            visible: !!card.purgePlan && card.purgePlan.ok !== true
            width: dconfirm.width
            text: card.catalog && visible
                  ? card.catalog.t("delete.cannotPurge").arg((card.purgePlan.error || "") + ((card.purgePlan.files || []).length > 0 ? " (" + card.purgePlan.files.slice(0, 4).join(", ") + ")" : ""))
                  : ""
            wrapMode: Text.Wrap
            dim: 1.7
            font.pixelSize: Style.font.caption
            font.italic: true
          }
          Txt {
            visible: card.leftovers.length > 0
            text: card.catalog ? card.catalog.t("delete.remains") : ""
            dim: 1.4
            font.pixelSize: Style.font.caption
            font.bold: true
          }
          Repeater {
            model: card.leftovers
            Txt {
              required property var modelData
              width: dconfirm.width
              text: "•  " + modelData
              wrapMode: Text.Wrap
              dim: 1.7
              font.pixelSize: Style.font.caption
            }
          }
          Txt {
            width: dconfirm.width
            text: card.catalog ? card.catalog.t("delete.keys") : ""
            dim: 1.9
            font.pixelSize: Style.font.caption
            font.italic: true
          }
          Row {
            spacing: Style.space(10)
            topPadding: Style.space(4)
            Button {
              bordered: true
              active: true
              text: card.catalog ? card.catalog.t(card.purging ? "delete.confirmPurge" : "delete.confirmForget") : ""
              iconText: "\u{F0A7A}"
              fontSize: Style.font.caption
              iconSize: Style.font.bodySmall
              enabled: card.panel && !card.panel.deleteBusy
              onClicked: card.panel.confirmDelete()
            }
            Button {
              bordered: true
              text: card.catalog ? card.catalog.t("delete.cancel") : ""
              fontSize: Style.font.caption
              onClicked: card.panel.cancelDelete()
            }
          }
        }
      }

      Txt {
        visible: !!card.dresult
        width: parent.width
        wrapMode: Text.Wrap
        text: !card.dresult || !card.catalog ? "" : "\u{F05D6}  " + (card.dresult.error || card.catalog.t("delete.failed"))
        color: Commons.Color.urgent
        font.pixelSize: Style.font.caption
      }

      Rectangle {
        visible: !!card.plan
        width: parent.width
        height: visible ? confirm.implicitHeight + Style.space(20) : 0
        radius: Style.space(8)
        color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.07)
        border.width: Style.spacing.hairline
        border.color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.45)

        Column {
          id: confirm
          x: Style.space(12)
          y: Style.space(10)
          width: parent.width - Style.space(24)
          spacing: Style.space(6)

          Txt {
            text: card.catalog && card.plan ? ((card.plan.restore || []).length > 0 ? card.catalog.t("undo.ask") : card.catalog.t("undo.nothing")) : ""
            font.bold: true
          }
          Repeater {
            model: card.plan ? card.plan.restore || [] : []
            Txt {
              required property var modelData
              width: confirm.width
              text: (modelData.root ? "\u{F0341} " : "") + (modelData.action === "delete" ? "\u{F0156}  " : "\u{F054C}  ") + modelData.path + "  ·  "
                    + (card.catalog ? card.catalog.t(modelData.action === "delete" ? "undo.delete" : "undo.restore") : "")
              color: modelData.action === "delete" ? Commons.Color.urgent : Commons.Color.accent
              elide: Text.ElideMiddle
              font.pixelSize: Style.font.caption
            }
          }
          Repeater {
            model: card.plan ? card.plan.skipped || [] : []
            Txt {
              required property var modelData
              width: confirm.width
              text: "–  " + modelData.path + "  ·  " + modelData.reason
              wrapMode: Text.Wrap
              dim: 1.7
              font.pixelSize: Style.font.caption
            }
          }
          Txt {
            visible: card.plan && (card.plan.restore || []).length > 0
            width: confirm.width
            text: !card.catalog ? "" : card.catalog.t("undo.safety") + (card.needsPassword ? " " + card.catalog.t("undo.password") : "")
            wrapMode: Text.Wrap
            dim: 1.9
            font.pixelSize: Style.font.caption
            font.italic: true
          }
          Row {
            spacing: Style.space(10)
            topPadding: Style.space(4)
            Button {
              visible: card.plan && (card.plan.restore || []).length > 0
              bordered: true
              active: true
              text: card.catalog ? card.catalog.t(card.needsPassword ? "undo.confirmPassword" : "undo.confirm") : ""
              iconText: "\u{F054C}"
              fontSize: Style.font.caption
              iconSize: Style.font.bodySmall
              enabled: card.panel && !card.panel.undoBusy
              onClicked: card.panel.confirmUndo()
            }
            Button {
              bordered: true
              text: card.catalog ? card.catalog.t("undo.cancel") : ""
              fontSize: Style.font.caption
              onClicked: card.panel.cancelUndo()
            }
          }
        }
      }

      Txt {
        visible: !!card.result
        width: parent.width
        wrapMode: Text.Wrap
        text: !card.result || !card.catalog ? ""
              : card.result.ok ? "\u{F012C}  " + card.catalog.tn("undo.ok", (card.result.restore || []).length).arg((card.result.restore || []).length) + (card.result.note ? " " + card.result.note : "")
              : "\u{F05D6}  " + (card.result.error || card.catalog.t("undo.failed"))
        color: card.result && card.result.ok ? Commons.Color.accent : Commons.Color.urgent
        font.pixelSize: Style.font.caption
      }
    }
  }
}
