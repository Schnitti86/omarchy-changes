import QtQuick
import qs.Commons
import qs.Commons as Commons

// One changed thing (a file, the package list, the commands that ran): a
// clickable header line with +added/−removed counts, an optional one-line
// note, and the real lines – diff, file content or commands – when expanded.
// Secret values arrive masked (`s`, marked `m`); a click on such a line
// fetches the original through the panel (`reveal`) and shows or hides it.
Column {
  id: block

  property var model: ({})
  property string uid: ""
  property string entryId: ""          // "" in the comparison view
  property bool expanded: false
  property bool showNote: true
  property var panel: null
  property var catalog: null

  readonly property bool hasLines: (model.lines || []).length > 0
  readonly property int added: model.add || 0
  readonly property int removed: model.del || 0

  signal toggled()

  spacing: Style.space(3)

  function icon(kind) {
    switch (kind) {
    case "plugin": return "\u{F0A66}"
    case "package": return "\u{F03D6}"
    case "command": return "\u{F018D}"
    case "script": return "\u{F018D}"
    case "system": return "\u{F08BB}"
    default: return "\u{F09EE}"
    }
  }

  function lineColor(t) {
    if (t === "+") return Commons.Color.accent
    if (t === "-") return Commons.Color.urgent
    if (t === "$") return Commons.Color.warning
    return Commons.Color.popups.text
  }

  // ---- Header: icon, label, counts, status, chevron.
  Item {
    width: parent.width
    height: Math.max(label.implicitHeight, Style.space(20))

    Rectangle {
      anchors.fill: parent
      anchors.leftMargin: -Style.space(4)
      anchors.rightMargin: -Style.space(4)
      radius: Style.space(4)
      color: Commons.Color.popups.text
      opacity: hover.containsMouse && block.hasLines ? 0.07 : 0
    }
    MouseArea {
      id: hover
      anchors.fill: parent
      enabled: block.hasLines
      cursorShape: Qt.PointingHandCursor
      hoverEnabled: true
      onClicked: block.toggled()
    }

    Txt {
      id: glyph
      anchors.verticalCenter: parent.verticalCenter
      text: block.icon(block.model.kind)
      dim: 1.4
      width: Style.space(20)
    }
    Txt {
      id: label
      anchors.left: glyph.right
      anchors.right: meta.left
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      text: block.model.label || ""
      elide: Text.ElideMiddle
      font.pixelSize: Style.font.bodySmall
    }
    Row {
      id: meta
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(6)

      Txt {
        visible: block.added > 0
        text: "+" + Commons.I18n.formatNumber(block.added)
        color: Commons.Color.accent
        font.pixelSize: Style.font.caption
      }
      Txt {
        visible: block.removed > 0
        text: "−" + Commons.I18n.formatNumber(block.removed)
        color: Commons.Color.urgent
        font.pixelSize: Style.font.caption
      }
      Txt {
        text: block.model.status || ""
        dim: 1.9
        font.pixelSize: Style.font.caption
      }
      Txt {
        width: Style.space(12)
        text: block.hasLines ? (block.expanded ? "\u{F0140}" : "\u{F0142}") : ""
        dim: 1.6
        font.pixelSize: Style.font.caption
      }
    }
  }

  Txt {
    visible: block.showNote && (block.model.note || "") !== ""
    x: Style.space(20)
    width: parent.width - x
    text: block.model.note || ""
    wrapMode: Text.Wrap
    dim: 1.5
    font.pixelSize: Style.font.caption
    font.italic: true
  }

  // ---- The real lines.
  Loader {
    active: block.expanded && block.hasLines
    visible: active
    x: Style.space(20)
    width: parent.width - x
    sourceComponent: Rectangle {
      width: parent ? parent.width : 0
      implicitHeight: lines.implicitHeight + Style.space(14)
      height: implicitHeight
      radius: Style.space(6)
      color: Qt.rgba(0, 0, 0, 0.22)
      border.width: Style.spacing.hairline
      border.color: Qt.rgba(1, 1, 1, 0.05)

      Column {
        id: lines
        x: Style.space(10)
        y: Style.space(7)
        width: parent.width - Style.space(20)

        Repeater {
          model: block.model.lines || []

          Item {
            id: row
            required property var modelData
            required property int index
            readonly property bool secret: modelData.m === 1 || modelData.r !== undefined
            readonly property bool hunk: modelData.t === "@"
            readonly property string rkey: block.uid + "#" + index
            readonly property bool shown: secret && block.panel && block.panel.revealed[rkey] === true
            width: lines.width
            height: lineText.implicitHeight + (hunk && index > 0 ? Style.space(6) : 0)

            // Tint added and removed lines like a diff view.
            Rectangle {
              anchors.fill: lineText
              anchors.leftMargin: -Style.space(4)
              anchors.rightMargin: -Style.space(4)
              visible: row.modelData.t === "+" || row.modelData.t === "-"
              color: row.modelData.t === "+" ? Commons.Color.accent : Commons.Color.urgent
              opacity: 0.07
            }
            Txt {
              id: lineText
              anchors.bottom: parent.bottom
              width: parent.width
              wrapMode: Text.WrapAnywhere
              font.pixelSize: Style.font.caption
              font.italic: row.hunk
              color: block.lineColor(row.modelData.t)
              opacity: row.hunk ? 0.5 : (row.modelData.t === " " ? 0.72 : 1)
              text: (row.hunk ? "" : row.modelData.t + " ")
                    + (!row.shown ? row.modelData.s : row.modelData.r !== undefined ? row.modelData.r
                       : block.panel.rawLine(block.entryId, block.model.key, row.index) || row.modelData.s)
                    + (row.secret ? (row.shown ? "   \u{F06D1}" : "   \u{F06D0}") : "")
            }
            MouseArea {
              anchors.fill: parent
              enabled: row.secret
              cursorShape: Qt.PointingHandCursor
              onClicked: if (block.panel) block.panel.revealLine(block.entryId, row.rkey)
            }
          }
        }

        Txt {
          visible: (block.model.more || 0) > 0
          topPadding: Style.space(4)
          text: block.catalog ? block.catalog.tn("more", block.model.more || 0).arg(Commons.I18n.formatNumber(block.model.more || 0)) : ""
          dim: 1.8
          font.pixelSize: Style.font.caption
          font.italic: true
        }
      }
    }
  }
}
