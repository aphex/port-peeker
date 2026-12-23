import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "aphex.port-peeker"
  ipcTarget: "aphex.port-peeker"

  readonly property var strings: catalog
  readonly property var service: bar?.shell?.serviceFor("aphex.port-peeker") ?? null
  readonly property var config: service ? service.config : Model.defaultConfig()
  readonly property var summary: service ? service.summary : ({ open: 0, isNew: 0, level: 0, exposed: 0 })

  readonly property color foreground: Commons.Color.popups.text
  readonly property color dim: Util.alpha(foreground, 0.6)
  readonly property color faint: Util.alpha(foreground, 0.4)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  property string query: ""
  // What the text field is for: "", "search", "group", "rename" or "renameGroup".
  property string editing: ""
  property var editTarget: null
  property string cursorKey: ""
  property string armedKey: ""
  property string copied: ""
  readonly property Item ui: panel.loadedContent

  // Which tab is up. It opens on this machine every time.
  property bool elsewhere: false
  readonly property bool hasMachines: service !== null && service.hasMachines
  onHasMachinesChanged: if (!hasMachines) elsewhere = false
  readonly property bool watchingMachines: opened && elsewhere
  onWatchingMachinesChanged: countMachines(watchingMachines)

  readonly property var items: !service || !opened ? []
    : (elsewhere ? Model.buildMachineItems(service.machines, config, service.stored, query)
      : Model.buildItems(service.rows, config, service.stored, query))
  // The rows only redraw when something on them changed, so a rescan
  // doesn't blink the panel or drop a tooltip.
  property var shownItems: []
  property string shownSignature: ""
  onItemsChanged: {
    if (!opened) return
    var signature = JSON.stringify(items)
    if (signature === shownSignature) return
    shownSignature = signature
    shownItems = items
    if (cursorKey && !items.some(function(item) { return item.key === cursorKey })) cursorKey = ""
  }
  readonly property var current: {
    for (var i = 0; i < shownItems.length; i++) if (shownItems[i].key === cursorKey) return shownItems[i]
    return null
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool counted: false
  function count(open) {
    if (!service || counted === open) return
    counted = open
    if (open) service.panelOpened()
    else service.panelClosed()
  }

  property bool machinesCounted: false
  function countMachines(shown) {
    if (!service || machinesCounted === shown) return
    machinesCounted = shown
    if (shown) service.machinesShown()
    else service.machinesHidden()
  }

  function showTab(machines) {
    if (elsewhere === machines || (machines && !hasMachines)) return
    if (editing) endEdit()
    query = ""
    cursorKey = ""
    armedKey = ""
    elsewhere = machines
    if (ui) ui.flick.contentY = 0
  }

  onOpenedChanged: {
    elsewhere = false
    count(opened)
    if (opened) {
      cursorKey = ""
      query = ""
      endEdit()
      if (ui) ui.flick.contentY = 0
    }
    armedKey = ""
  }
  onServiceChanged: { counted = false; machinesCounted = false; count(opened); countMachines(watchingMachines) }
  Component.onDestruction: { count(false); countMachines(false) }

  function label(section) { return section.title || strings.t("section." + section.section) }

  function ageText(since) {
    if (!since || !service) return ""
    var parts = Model.age(since, service.now)
    return strings.t("age." + parts[1]).arg(Commons.I18n.formatNumber(parts[0]))
  }

  function concernText(row, concern) {
    var port = String(row.scopePort)
    if (concern.code === "temp") return strings.t("concern.temp").arg(row.exe)
    if (concern.code === "sensitive") return strings.t("concern.sensitive").arg(port).arg(concern.detail)
    if (concern.code === "exposed" && row.scope === "any" && service.scan.firewall) return strings.t("concern.exposed.firewall").arg(port)
    return strings.t("concern." + concern.code).arg(port)
  }

  // ------------------------------------------------------------- the cursor

  function move(dy) {
    if (!shownItems.length) return
    var index = shownItems.findIndex(function(item) { return item.key === root.cursorKey })
    index = index === -1 ? (dy > 0 ? 0 : shownItems.length - 1) : Math.max(0, Math.min(shownItems.length - 1, index + dy))
    setCursor(shownItems[index].key)
    if (ui) ui.reveal(index)
  }

  function setCursor(key) {
    if (cursorKey === key) return
    cursorKey = key
    if (armedKey !== key) armedKey = ""
  }

  // --------------------------------------------------------------- actions

  function activate(item) {
    if (!item) return
    if (item.type === "header") service.setFolded(item.section, !item.folded)
    else if (item.type === "row" && !item.row.down && item.row.kind !== "system") openRow(item.row)
  }

  Connections {
    target: root.service
    function onTunnelOpened() { root.close() }
  }

  function toggleTunnel(row) {
    if (row.tunnel) service.disconnectTunnel(row)
    else service.connectTunnel(row, false)
  }

  function openRow(row) {
    if (row.remote && !(row.tunnel && row.tunnel.up)) { service.connectTunnel(row, true); return }
    var url = Model.urlOf(row)
    if (!url) return
    Quickshell.execDetached(["xdg-open", url])
    close()
  }

  function copyRow(row) {
    if (row.remote && !row.tunnel) return
    var url = Model.urlOf(row) || String(row.port)
    Quickshell.execDetached(["wl-copy", "--", url])
    copied = url
    service.say("copied")
  }

  function terminalAt(row) {
    if (!row.cwd) return
    Quickshell.execDetached({ command: ["xdg-terminal-exec"], workingDirectory: row.cwd })
    close()
  }

  function stop(item) {
    if (item.row && item.row.remote) { service.disconnectTunnel(item.row); return }
    var targets = item.type === "header" ? item.targets : (item.row ? item.row.targets : [])
    if (!targets.length) return
    if (armedKey !== item.key) {
      armedKey = item.key
      disarm.restart()
      return
    }
    armedKey = ""
    service.stop(targets, service.stopState(targets) === "stuck")
  }

  function mute(item) {
    if (item.type === "header") { if (item.group) service.setConfig(Model.muteGroup(config, item.group)) }
    else if (item.row && !item.row.down) service.setConfig(Model.toggleMute(config, item.row))
  }

  function trust(row) {
    if (row.concerns.length) service.setConfig(Model.trust(config, row))
    else if (Model.hasTrust(config, row)) service.setConfig(Model.untrust(config, row))
  }

  function beginEdit(mode, target) {
    if (!ui) return
    editTarget = target || null
    editing = mode
    var field = ui.field
    field.text = mode === "search" ? query : (mode === "group" || mode === "renameGroup" ? target.group || "" : target.label)
    field.forceActiveFocus()
    if (mode !== "search") field.selectAll()
  }

  function endEdit() {
    editing = ""
    editTarget = null
    if (ui) ui.forceActiveFocus()
  }

  function commitEdit(text) {
    var value = text.trim().slice(0, 60)
    if (editing === "group") service.setConfig(Model.assignGroup(config, editTarget, value))
    else if (editing === "rename") service.setConfig(Model.rename(config, editTarget, value))
    else if (editing === "renameGroup") service.setConfig(Model.renameGroup(config, editTarget, value))
    endEdit()
  }

  function cancelEdit() {
    if (editing === "search") query = ""
    endEdit()
  }

  function key(text) {
    var item = current
    var row = item && item.type === "row" ? item.row : null
    if (text === "o") { showTab(!elsewhere); return }
    if (row && row.remote && text !== "/" && text !== "r") {
      if (text === "c") toggleTunnel(row)
      else if (text === "y") copyRow(row)
      return
    }
    if (text === "/") beginEdit("search")
    else if (text === "r") { service.refresh(); service.refreshRemotes() }
    else if (!item) return
    else if (text === "n") {
      if (row) beginEdit("rename", row)
      else if (item.type === "header" && item.group) beginEdit("renameGroup", item)
    }
    else if (text === "m") mute(item)
    else if (!row) return
    else if (text === "g") beginEdit("group", row)
    else if (text === "p") service.setConfig(Model.togglePin(config, row))
    else if (text === "f") trust(row)
    else if (row.down) return
    else if (text === "y") copyRow(row)
    else if (text === "t") terminalAt(row)
  }

  Commons.Translations { id: catalog; directory: Qt.resolvedUrl("i18n") }
  Timer { id: disarm; interval: 3000; onTriggered: root.armedKey = "" }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰐷"
    labelText: root.config.showCount && root.summary.open > 0 && !vertical ? Commons.I18n.formatNumber(root.summary.open) : ""
    tooltipText: {
      var parts = [root.summary.open ? strings.tn("bar.open", root.summary.open).arg(Commons.I18n.formatNumber(root.summary.open)) : strings.t("bar.none")]
      if (root.summary.isNew) parts.push(strings.tn("bar.new", root.summary.isNew).arg(Commons.I18n.formatNumber(root.summary.isNew)))
      if (root.summary.exposed) parts.push(strings.tn("bar.concern", root.summary.exposed).arg(Commons.I18n.formatNumber(root.summary.exposed)))
      return parts.join("  ·  ")
    }
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) { if (root.service) root.service.refresh() }
      else root.toggle()
    }

    // Red for serious, amber for exposed, accent for merely new.
    Rectangle {
      visible: root.summary.level > 0 || root.summary.isNew > 0
      anchors.right: parent.right
      anchors.rightMargin: Style.space(4)
      y: (parent.height - Style.bar.iconSize) / 2 - height / 3
      width: Style.space(5)
      height: width
      radius: width / 2
      color: root.summary.level > 1 ? Commons.Color.urgent : (root.summary.level ? Commons.Color.warning : Commons.Color.accent)
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(460))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(680))

    content: PanelKeyCatcher {
      id: catcher
      property alias flick: flick
      property alias field: field
      anchors.fill: parent
      blocked: field.activeFocus
      implicitHeight: top.height + flick.contentHeight + footer.height + Style.space(20)

      function reveal(index) {
        var item = repeater.itemAt(index)
        if (!item) return
        if (item.y < flick.contentY) flick.contentY = index === 0 ? 0 : item.y
        else if (item.y + item.height > flick.contentY + flick.height) flick.contentY = item.y + item.height - flick.height
      }

      onMoveRequested: function(dx, dy) {
        if (dy) root.move(dy)
        else if (root.current && root.current.type === "header" && root.current.folded === (dx > 0)) root.activate(root.current)
      }
      onActivateRequested: root.activate(root.current)
      onDeleteRequested: if (root.current) root.stop(root.current)
      onCloseRequested: {
        if (root.armedKey) root.armedKey = ""
        else if (root.query) root.query = ""
        else root.close()
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(text, modifiers) { if (!(modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) root.key(text) }

      Column {
        id: top
        width: parent.width
        spacing: Style.space(10)

        Item {
          width: parent.width
          height: Math.max(title.implicitHeight, searchButton.height)

          Label {
            id: title
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            text: strings.t("title")
            font.pixelSize: Style.font.title
            font.bold: true
          }
          Label {
            anchors.baseline: title.baseline
            anchors.left: title.right
            anchors.leftMargin: Style.space(10)
            anchors.right: searchButton.left
            text: root.service && root.service.scanned && !root.elsewhere ? button.tooltipText : ""
            color: root.dim
            font.pixelSize: Style.font.bodySmall
          }
          PanelActionButton {
            id: searchButton
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰍉"
            tooltipText: strings.t("action.search")
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: root.editing === "search" ? root.cancelEdit() : root.beginEdit("search")
          }
        }

        Row {
          visible: root.hasMachines
          spacing: Style.space(6)

          Button {
            text: strings.t("tab.here")
            selected: !root.elsewhere
            foreground: root.foreground
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            verticalPadding: Style.space(4)
            onClicked: root.showTab(false)
          }
          Button {
            text: root.service && root.service.connected
              ? strings.tn("tab.machinesConnected", root.service.connected).arg(Commons.I18n.formatNumber(root.service.connected))
              : strings.t("tab.machines")
            selected: root.elsewhere
            foreground: root.foreground
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            verticalPadding: Style.space(4)
            tooltipText: strings.t("tab.hint")
            onClicked: root.showTab(true)
          }
        }

        TextField {
          id: field
          visible: root.editing !== "" || root.query !== ""
          width: parent.width
          maximumLength: 60
          foreground: root.foreground
          font.family: root.fontFamily
          placeholderText: {
            if (root.editing === "group") return strings.t("edit.group").arg(root.editTarget.label)
            if (root.editing === "rename") return strings.t("edit.rename").arg(root.editTarget.autoLabel || root.editTarget.label)
            if (root.editing === "renameGroup") return strings.t("edit.renameGroup").arg(root.editTarget.group)
            return strings.t("edit.search")
          }
          onTextEdited: if (root.editing === "search") root.query = text
          onActiveFocusChanged: if (activeFocus && !root.editing) root.editing = "search"
          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) root.cancelEdit()
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.commitEdit(text)
            else if (root.editing === "search" && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) {
              root.endEdit()
              root.move(event.key === Qt.Key_Down ? 1 : -1)
            }
            else return
            event.accepted = true
          }
        }
      }

      Flickable {
        id: flick
        anchors.top: top.bottom
        anchors.topMargin: Style.space(10)
        anchors.bottom: footer.top
        anchors.bottomMargin: Style.space(10)
        width: parent.width
        contentWidth: width
        contentHeight: list.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: list
          width: flick.width

          Label {
            visible: text !== ""
            width: parent.width
            topPadding: Style.space(8)
            bottomPadding: Style.space(8)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            color: root.dim
            text: {
              if (!root.service) return strings.t("noService")
              if (root.service.scanFailed && !root.elsewhere) return strings.t("scanFailed")
              if (!root.service.scanned) return strings.t("loading")
              if (root.query) return root.shownItems.length ? "" : strings.t("noMatches")
              if (root.elsewhere) return root.shownItems.length ? "" : strings.t(root.service.lookingAround ? "machine.pending" : "noMachines")
              return root.summary.open || root.shownItems.some(function(i) { return i.group || i.section === "other" }) ? "" : strings.t("empty")
            }
          }

          Repeater {
            id: repeater
            model: root.shownItems
            delegate: PortRow {
              required property var modelData
              width: list.width
              item: modelData
              panel: root
            }
          }
        }
      }

      Label {
        id: footer
        anchors.bottom: parent.bottom
        width: parent.width
        font.pixelSize: Style.font.caption
        horizontalAlignment: Text.AlignHCenter
        color: root.service && root.service.notice && root.service.notice !== "copied" ? Commons.Color.urgent : root.faint
        text: {
          var notice = root.service ? root.service.notice : ""
          if (notice === "copied") return strings.t("notice.copied").arg(root.copied)
          if (notice) return strings.t("notice." + notice)
          if (root.editing) return strings.t(root.editing === "search" ? "hint.search" : "hint.edit")
          if (root.elsewhere) return strings.t("hint.remote")
          return strings.t(root.current && root.current.type === "header" ? "hint.header" : "hint.row")
        }
      }
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }
}
