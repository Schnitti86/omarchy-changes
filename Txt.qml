import QtQuick
import qs.Commons
import qs.Commons as Commons

// Plain text in the popup's font and color. `dim` fades it for secondary text.
Text {
  property real dim: 1

  textFormat: Text.PlainText
  color: Commons.Color.popups.text
  opacity: dim > 1 ? 1 / dim : 1
  font.family: Style.font.family
  font.pixelSize: Style.font.body
}
