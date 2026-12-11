import QtQuick
import qs.Commons
import qs.Ui

// Bar button for the change log. The panel itself lives in Panel.qml; this
// widget forwards the bar's open/close routing to it, like omarchy.weather.
BarWidget {
  id: root
  moduleName: "schnitti.changes"

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  function open() { if (panelLoader.item) panelLoader.item.openFromHotkey() }
  function close() { if (panelLoader.item) panelLoader.item.close() }
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false
  function closeForPopoutSwitch() { if (panelLoader.item) panelLoader.item.closeForPopoutSwitch() }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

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

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // The history icon, plus how many changes arrived since the last look.
    readonly property int unseen: panelLoader.item ? panelLoader.item.unseen : 0
    text: unseen > 0 ? "\u{F02DA} " + unseen : "\u{F02DA}"
    tooltipText: root.opened ? "" : (unseen > 0 ? strings.tn("tooltip.unseen", unseen).arg(unseen) : strings.t("tooltip"))
    onPressed: function(b) {
      if (panelLoader.item) panelLoader.item.toggle()
    }
  }
}
