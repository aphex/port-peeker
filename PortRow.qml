import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// One line of the panel: a section header, a listener (or a pinned one
// that's down), or something that opened or closed lately.
CursorSurface {
  id: root

  required property var item
  required property var panel

  readonly property bool header: item.type === "header"
  readonly property bool event: item.type === "event"
  readonly property var row: item.type === "row" ? item.row : null
  readonly property bool remote: row !== null && row.remote === true
  readonly property var tunnel: remote ? row.tunnel : null
  readonly property bool down: row !== null && row.down === true
  readonly property var service: panel.service
  readonly property var strings: panel.strings
  readonly property var targets: header ? item.targets : (row ? row.targets : [])
  readonly property bool armed: panel.armedKey === item.key
  readonly property string stopState: service && targets.length ? service.stopState(targets) : ""
  readonly property color levelColor: (header ? item.level : (row ? row.level : 0)) > 1 ? Commons.Color.urgent : Commons.Color.warning

  hasCursor: panel.cursorKey === item.key
  foreground: panel.foreground
  implicitHeight: body.implicitHeight + (header ? Style.space(12) : Style.space(8))

  MouseArea {
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: root.header ? Qt.PointingHandCursor : Qt.ArrowCursor
    onPositionChanged: root.panel.setCursor(root.item.key)
    onClicked: if (root.header) root.panel.activate(root.item)
    onDoubleClicked: if (!root.header) root.panel.activate(root.item)
  }

  Column {
    id: body
    anchors.verticalCenter: parent.verticalCenter
    anchors.verticalCenterOffset: root.header ? Style.space(2) : 0
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.leftMargin: Style.space(8)
    anchors.rightMargin: Style.space(8)
    spacing: Style.space(2)

    Item {
      width: parent.width
      height: Math.max(Style.space(22), name.implicitHeight)

      // The first column: a header's chevron, a listener's port.
      Label {
        id: lead
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: root.header ? Style.space(16) : Style.space(60)
        text: {
          if (root.header) return root.item.folded ? (Commons.I18n.rightToLeft ? "󰅁" : "󰅂") : "󰅀"
          var port = root.event ? root.item.event.port : root.row.port
          return port ? ":" + port : "–"
        }
        color: root.header || root.event ? root.panel.dim : (root.down ? root.panel.faint : Commons.Color.accent)
        font.bold: root.row !== null && !root.down
      }

      Label {
        id: name
        anchors.left: lead.right
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, trailing.x - x - Style.space(8))
        text: root.header ? root.panel.label(root.item) : (root.event ? root.item.event.label : root.row.label)
        color: root.down || root.event ? root.panel.dim : root.foreground
        font.bold: root.header
      }

      Label {
        id: detail
        anchors.left: name.right
        anchors.leftMargin: Style.space(8)
        anchors.right: trailing.left
        anchors.rightMargin: Style.space(8)
        anchors.baseline: name.baseline
        visible: width > Style.space(20)
        font.pixelSize: Style.font.bodySmall
        color: root.armed ? Commons.Color.urgent : root.panel.faint
        text: {
          if (root.armed) return root.header
            ? root.strings.tn("row.confirmGroup", root.targets.length).arg(Commons.I18n.formatNumber(root.targets.length))
            : root.strings.t("row.confirm")
          if (root.stopState) return root.strings.t("row." + root.stopState)
          if (root.header) return root.item.status ? root.strings.t("machine." + root.item.status) : root.item.peek
          if (root.event) return root.strings.t(root.item.event.opened ? "event.opened" : "event.closed") + (root.item.event.group ? "  ·  " + root.item.event.group : "")
          if (root.down) return root.row.takenBy ? root.strings.t("row.takenBy").arg(root.row.takenBy) : root.strings.t("row.down")
          var row = root.row, parts = []
          if (root.remote && row.gone) return root.strings.t("machine.gone")
          if (root.remote && row.group && row.group !== row.label) parts.push(row.group)
          if (row.kind === "app") return row.ports.slice(0, 12).map(function(p) { return ":" + p }).join(" ")
          if (row.tool && row.tool !== row.label) parts.push(row.tool)
          if (row.worktree) parts.push(row.worktree)
          else if (row.rel && row.rel !== row.label) parts.push(row.rel)
          else if (row.kind === "loose" && row.cwd) parts.push(Model.shortPath(row.cwd, root.service.scan.home))
          if (row.proto === "udp") parts.push("udp")
          if (row.ports.length > 1) parts.push(row.ports.slice(1, 5).map(function(p) { return "+" + p }).join(" "))
          return parts.join("  ·  ")
        }
      }

      Row {
        id: trailing
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(6)

        Label {
          visible: root.row !== null && root.row.pinned === true && !actions.visible
          anchors.verticalCenter: parent.verticalCenter
          text: "󰐃"
          color: root.panel.faint
        }
        Chip {
          visible: root.header ? root.item.isNew > 0 : (root.row !== null && root.row.isNew === true)
          text: root.header ? root.strings.t("header.new").arg(Commons.I18n.formatNumber(root.item.isNew)) : root.strings.t("chip.new")
          tint: Commons.Color.accent
        }
        Chip {
          visible: root.header && root.item.down > 0
          text: root.header ? root.strings.t("header.down").arg(Commons.I18n.formatNumber(root.item.down)) : ""
          tint: root.panel.dim
        }
        // Where a tunnel comes out on this machine.
        Chip {
          visible: root.tunnel !== null
          text: !root.tunnel ? "" : (root.tunnel.up ? root.strings.t("chip.here").arg(root.tunnel.local) : root.strings.t("chip.connecting"))
          tint: root.tunnel && root.tunnel.up ? Commons.Color.accent : Commons.Color.warning
        }
        Chip {
          readonly property string scope: root.row && !root.down && !root.remote && root.row.proto === "tcp" ? root.row.scope : ""
          visible: !actions.visible && (scope === "any" || scope === "lan" || scope === "tailnet")
          text: visible ? root.strings.t("chip." + scope) : ""
          tint: root.row && root.row.level > 0 ? root.levelColor : root.panel.dim
        }
        Label {
          visible: root.header && root.item.level > 0
          anchors.verticalCenter: parent.verticalCenter
          text: "󰀪"
          color: root.levelColor
        }
        Label {
          visible: text !== "" && !actions.visible
          anchors.verticalCenter: parent.verticalCenter
          font.pixelSize: Style.font.bodySmall
          color: root.panel.faint
          text: root.header ? Commons.I18n.formatNumber(root.item.count)
            : root.panel.ageText(root.event ? root.item.event.at : (root.down ? 0 : root.row.since))
        }

        Row {
          id: actions
          visible: root.hasCursor && !root.event && (!root.header || root.item.group !== "")
          anchors.verticalCenter: parent.verticalCenter

          Action {
            shown: root.row !== null && !root.down && root.row.kind !== "system" && root.row.proto === "tcp"
            iconText: "󰏌"; tooltipText: root.strings.t("action.open")
            onClicked: root.panel.openRow(root.row)
          }
          Action {
            shown: root.row !== null && !root.down && (!root.remote || root.tunnel !== null)
            iconText: "󰆏"; tooltipText: root.strings.t("action.copy")
            onClicked: root.panel.copyRow(root.row)
          }
          Action {
            shown: root.remote
            iconText: root.tunnel ? "󰌙" : "󰌘"
            tooltipText: root.strings.t(root.tunnel ? "action.disconnect" : "action.connect")
            onClicked: root.panel.toggleTunnel(root.row)
          }
          Action {
            shown: !root.remote && root.row !== null && !root.down && root.row.cwd !== "" && root.row.kind !== "app"
            iconText: "󰆍"; tooltipText: root.strings.t("action.terminal")
            onClicked: root.panel.terminalAt(root.row)
          }
          Action {
            shown: !root.remote && root.row !== null && root.row.kind !== "app"
            iconText: "󱉆"; tooltipText: root.strings.t("action.group")
            onClicked: root.panel.beginEdit("group", root.row)
          }
          Action {
            shown: !root.remote
            iconText: "󰲶"; tooltipText: root.strings.t("action.rename")
            onClicked: root.header ? root.panel.beginEdit("renameGroup", root.item) : root.panel.beginEdit("rename", root.row)
          }
          Action {
            shown: !root.remote && root.row !== null && root.row.kind !== "app"
            iconText: root.row && root.row.pinned ? "󰐄" : "󰤱"
            tooltipText: root.strings.t(root.row && root.row.pinned ? "action.unpin" : "action.pin")
            onClicked: root.service.setConfig(Model.togglePin(root.panel.config, root.row))
          }
          Action {
            readonly property bool trusted: root.row !== null && !root.down && !root.row.level && Model.hasTrust(root.panel.config, root.row)
            shown: !root.remote && root.row !== null && (root.row.level > 0 || trusted)
            iconText: trusted ? "󰀪" : "󰳈"; tooltipText: root.strings.t(trusted ? "action.untrust" : "action.trust")
            onClicked: root.panel.trust(root.row)
          }
          Action {
            shown: !root.down && !root.remote
            iconText: root.row && root.row.muted ? "󰛐" : "󰛑"
            tooltipText: root.strings.t(root.row && root.row.muted ? "action.unmute" : "action.mute")
            onClicked: root.panel.mute(root.item)
          }
          Action {
            shown: root.targets.length > 0
            iconText: "󰓛"; tooltipText: root.strings.t(root.header ? "action.stopGroup" : "action.stop")
            hoverColor: Commons.Color.urgent
            foreground: root.armed ? Commons.Color.urgent : root.foreground
            onClicked: root.panel.stop(root.item)
          }
        }
      }
    }

    Repeater {
      model: root.row ? root.row.concerns : []
      delegate: Label {
        required property var modelData
        x: lead.width
        width: body.width - lead.width
        text: root.panel.concernText(root.row, modelData)
        font.pixelSize: Style.font.caption
        color: modelData.level > 1 ? Commons.Color.urgent : Commons.Color.warning
        wrapMode: Text.Wrap
        maximumLineCount: 2
      }
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.panel.fontFamily
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  component Action: PanelActionButton {
    property bool shown: true
    visible: shown
    foreground: root.foreground
    fontFamily: root.panel.fontFamily
    fontSize: Style.font.body
  }

  component Chip: Rectangle {
    property alias text: chipText.text
    property color tint: root.panel.dim
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    implicitWidth: chipText.implicitWidth + Style.space(8)
    implicitHeight: chipText.implicitHeight + Style.space(2)
    radius: Math.min(Style.cornerRadius, height / 2)
    color: Util.alpha(tint, 0.14)
    Label {
      id: chipText
      anchors.centerIn: parent
      font.pixelSize: Style.font.caption
      color: parent.tint
    }
  }
}
