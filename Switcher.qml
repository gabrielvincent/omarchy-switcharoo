import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "WindowModel.js" as WindowModel

Item {
  id: root

  property var shell: null
  property var manifest: null

  property bool opened: false
  property bool loading: false
  property bool chooseInitialSelection: false
  property bool earlyCommitArmed: false
  property bool modifierReleasedWhileLoading: false
  property bool sawKeyEvent: false
  property bool openedViaShortcut: false
  property bool refreshPending: false
  // The cards of the last snapshot are kept while the switcher is closed and
  // refreshed in the background, so that reordering happens out of sight and
  // the next open can show them at once. modelViewKey identifies what they
  // show ("" when they cannot be reused). modelStale is set from the moment
  // their order may have changed until a snapshot requested after that moment
  // has been applied.
  property string modelViewKey: ""
  property bool modelStale: true
  property int staleSerial: 0
  property int snapshotSerial: -1
  property bool showingCachedModel: false
  property bool discardInFlightSnapshot: false
  property string lastActiveAddress: ""
  // These maps retain the original destination while a window/workspace is
  // parked in Switcharoo's special workspace.
  property var minimizedClients: ({})
  property var minimizedWorkspaces: ({})
  property bool minimizedStateLoaded: false
  property bool minimizedStateDirectoryReady: false
  property bool showingMinimized: false
  // Close requests that have not resolved yet, keyed by the selectionKey of
  // the entry they removed. Apps may refuse to close (for example to ask
  // about unsaved changes), so each request is watched until its windows exit
  // or the refusal is handed back to the user.
  property var pendingKills: ({})
  readonly property int killRefusalTimeout: 1500
  // Refused windows that were focused before any dialog showed up. Some apps
  // take longer than killRefusalTimeout to ask, and their dialog then opens on
  // whatever workspace is active, so keep watching for it a little longer.
  property var lateDialogWatches: []
  readonly property int lateDialogTimeout: 5000
  property string pendingRevealScript: ""
  readonly property string minimizedStateDir: (Quickshell.env("XDG_STATE_HOME")
    || Quickshell.env("HOME") + "/.local/state")
  readonly property string minimizedStatePath: root.minimizedStateDir + "/switcharoo-minimized.json"
  // Same location the shell itself reads; see shellEntry().
  readonly property string shellConfigPath: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
  property var fileShellConfig: null
  property int queuedMoveDelta: 0
  property int selectedIndex: 0
  property var runtimeConfig: WindowModel.normalizedConfig({}, {})
  property int lastKnownCardWidth: 0
  property string errorMessage: ""
  // Live previews. previewPool holds one ScreencopyView per window, keyed by
  // WindowModel.previewKey(), and lends it to whichever card or tile shows
  // that window (see PreviewSlot). Keeping the views out of the delegates
  // means a captured frame survives delegates being recreated: model clears,
  // tile layouts changing, cards scrolling out of view.
  property var previewAddresses: ({})
  // A capture holds two buffers of its window's full size, so only some of
  // the windows in previewAddresses have one: see updatePreviewGrants().
  // previewCosts estimates each window's buffers in bytes.
  property var previewCosts: ({})
  property var previewGrants: ({})
  // Windows Hyprland keeps out of screen sharing, keyed like the above. They
  // are not captured and show a placeholder; see requestProtection().
  property var protectedWindows: ({})
  property var protectionAsked: []
  property bool protectionPending: false
  // Quickshell only fills this list in once something reads it.
  readonly property var hyprlandMonitors: Hyprland.monitors.values
  property var previewViews: ({})
  property int previewRevision: 0
  property var shownSpecialWorkspaces: ({})
  property bool previewWarmup: false
  // Frames the switcher's panel has presented; see PreviewSlot.
  property int panelFrames: 0

  readonly property int windowCount: windowModel.count
  readonly property int minimumCellWidth: Style.space(190)
  readonly property int baseCellWidth: Style.space(210)
  readonly property int baseCellHeight: Style.space(142)
  // Cards are enlarged while they hold previews, as far as the configured
  // columns and rows still fit. The panel has no size before it is first
  // shown; the limits are then unknown and the configured factor is used.
  readonly property bool previewsInUse: runtimeConfig.livePreviews && Object.keys(root.previewAddresses).length > 0
  readonly property real cellScale: root.previewsInUse
    ? WindowModel.fitCardScale(runtimeConfig.previewCardScale, [
        (panel.width - Style.gapsOut * 4 - root.contentPadding * 2 - root.surfaceBorderWidth * 2)
          / (runtimeConfig.itemsPerRow * root.baseCellWidth),
        (panel.height - Style.gapsOut * 4 - root.headerHeight - root.footerHeight - root.contentPadding * 2 - root.surfaceBorderWidth * 2)
          / (runtimeConfig.maxVisibleRows * root.baseCellHeight),
      ])
    : 1
  readonly property int cellWidth: Math.floor(root.baseCellWidth * root.cellScale)
  readonly property int cellHeight: Math.floor(root.baseCellHeight * root.cellScale)
  readonly property int contentPadding: Style.spacing.panelPadding
  readonly property int surfaceBorderWidth: Math.max(1, Style.normalBorderWidth)
  readonly property int headerHeight: Math.max(Style.space(34), Style.font.caption + Style.spacing.controlPaddingY * 2)
  readonly property int footerHeight: Math.max(Style.space(34), Style.font.caption + Style.spacing.controlPaddingY * 2)
  // Keep the navigation and action captions on one line without overlapping
  // when the grid contains only one or two items.
  readonly property int footerMinimumWidth: Style.space(560)
  readonly property int availableGridWidth: Math.max(root.minimumCellWidth, panel.width - Style.gapsOut * 4 - root.contentPadding * 2 - root.surfaceBorderWidth * 2)
  readonly property int widthLimitedColumns: Math.max(1, Math.floor(root.availableGridWidth / root.cellWidth))
  readonly property int columns: Math.max(1, Math.min(runtimeConfig.itemsPerRow, widthLimitedColumns, Math.max(1, windowCount)))
  readonly property int visualColumns: Math.max(1, Math.min(columns, Math.floor(Math.max(0, grid.width) / cellWidth)))
  onVisualColumnsChanged: if (root.opened) previewGrantsTimer.restart()
  readonly property int rows: Math.max(1, Math.ceil(windowCount / visualColumns))
  readonly property int visibleRows: Math.min(rows, runtimeConfig.maxVisibleRows)
  readonly property int gridWidth: columns * cellWidth
  readonly property int gridHeight: visibleRows * cellHeight
  readonly property int calculatedCardWidth: Math.min(panel.width - Style.gapsOut * 4, Math.max(root.footerMinimumWidth, gridWidth + contentPadding * 2 + surfaceBorderWidth * 2))
  // Keep the previous card width during the asynchronous initial snapshot so
  // clearing the model does not make the card briefly collapse and grow again.
  readonly property int cardWidth: root.loading && root.windowCount === 0 && root.lastKnownCardWidth > 0
    ? root.lastKnownCardWidth : root.calculatedCardWidth
  readonly property int cardHeight: Math.min(panel.height - Style.gapsOut * 4, headerHeight + gridHeight + footerHeight + contentPadding * 2 + surfaceBorderWidth * 2)

  // Borrows a window's view from previewPool while this slot exists. A view
  // is lent to one slot at a time: the latest one to ask gets it, which lets
  // a recreated delegate take it over from the one it replaces. `showing` is
  // false until the view has a frame; callers show their icon meanwhile.
  component PreviewSlot: Item {
    id: slot

    property ScreencopyView view: null
    property Item pool: null
    property string badgeSource: ""
    property real badgeSize: 16
    // The window is kept out of screen sharing: a placeholder of the given
    // proportions stands in for its preview.
    property bool masked: false
    property real maskedAspect: 0
    property ScreencopyView lent: null
    readonly property bool lentHere: slot.view !== null && slot.view.parent === slot
    readonly property bool live: slot.lentHere && slot.view.hasContent
    // Quickshell drops a view's frame when a capture fails, which Hyprland
    // does whenever the window is resized mid-capture: on every tick of a
    // resize animation. While the switcher is open and until the view has a
    // frame again, show a copy of the last one drawn here (heldFrame) instead
    // of switching to the icon. The copy does not survive the panel being
    // hidden, so nothing is held across a close.
    property bool holding: false
    // panelFrames when the view started drawing here, or -1.
    property int drawnSince: -1
    // heldFrame has a frame: one rendered after the view started drawing
    // here has been presented, counting one more for a frame that was
    // already being rendered at that moment. It stays valid until the panel
    // is hidden, also across frames dropped and recovered in between.
    property bool heldReady: false
    property real heldAspect: 0
    readonly property bool showing: slot.masked || slot.live
      || (slot.holding && root.opened && slot.lentHere && slot.view.capturable)
    readonly property real aspect: slot.masked ? slot.maskedAspect
      : slot.live && slot.view.sourceSize.height > 0
        ? slot.view.sourceSize.width / slot.view.sourceSize.height : slot.heldAspect
    readonly property var fitted: WindowModel.fitAspect(slot.width, slot.height, slot.aspect)
    readonly property rect contentRect: Qt.rect(
      Math.round((slot.width - slot.fitted.width) / 2), Math.round((slot.height - slot.fitted.height) / 2),
      slot.fitted.width, slot.fitted.height)
    readonly property bool drawing: slot.live && root.opened

    function claim() {
      if (slot.lent && slot.lent !== slot.view) slot.release()
      if (!slot.view) return
      slot.view.parent = slot
      slot.lent = slot.view
    }

    function release() {
      if (slot.lent && slot.lent.parent === slot) slot.lent.parent = slot.pool
      slot.lent = null
    }

    function stopHolding() {
      slot.holding = false
      holdTimer.stop()
    }

    function forgetHeldFrame() {
      slot.drawnSince = -1
      slot.heldReady = false
      slot.stopHolding()
    }

    onViewChanged: slot.claim()
    Component.onCompleted: slot.claim()
    Component.onDestruction: slot.release()

    onLentHereChanged: if (!slot.lentHere) slot.forgetHeldFrame()

    onDrawingChanged: if (slot.drawing) slot.drawnSince = root.panelFrames

    onLiveChanged: {
      if (slot.live) {
        slot.stopHolding()
        slot.heldAspect = slot.aspect
        return
      }
      if (slot.drawnSince >= 0 && root.panelFrames >= slot.drawnSince + 2) slot.heldReady = true
      if (root.opened && slot.lentHere && slot.view.capturable && slot.heldReady) {
        slot.holding = true
        holdTimer.restart()
      }
    }

    Connections {
      target: root
      function onOpenedChanged() { if (!root.opened) slot.forgetHeldFrame() }
    }

    Connections {
      target: slot.lentHere ? slot.view : null
      function onSourceSizeChanged() { if (slot.live) slot.heldAspect = slot.aspect }
      // A window that cannot be previewed any more shows its icon at once.
      function onCapturableChanged() { if (!slot.view.capturable) slot.stopHolding() }
    }

    // Past this, the window is most likely not coming back soon; show the
    // icon rather than a frame that keeps getting older.
    Timer {
      id: holdTimer
      interval: 3000
      onTriggered: slot.holding = false
    }

    // A zero-sized clip still lets the source update: the copy follows the
    // view while it is live, freezes when the view loses its frame, and is
    // only uncovered then.
    Item {
      clip: true
      x: slot.contentRect.x
      y: slot.contentRect.y
      width: slot.holding && !slot.masked ? slot.contentRect.width : 0
      height: slot.holding && !slot.masked ? slot.contentRect.height : 0

      ShaderEffectSource {
        id: heldFrame
        width: slot.contentRect.width
        height: slot.contentRect.height
        sourceItem: slot.lentHere ? slot.view : null
        live: slot.live
        hideSource: false
      }
    }

    // Stands in for a protected window: greyed out, with a closed eye. It is
    // opaque and above the view, should that still hold a frame.
    Rectangle {
      id: mask
      visible: slot.masked
      z: 1
      x: slot.contentRect.x
      y: slot.contentRect.y
      width: slot.contentRect.width
      height: slot.contentRect.height
      radius: 2
      color: Util.mix(Color.menu.background, Color.menu.text, 0.22)

      readonly property var eye: WindowModel.maskIconRect(mask.width, mask.height,
        slot.badgeSource !== "" ? slot.badgeSize + 8 : 0)

      Shape {
        visible: mask.eye.size > 0
        x: mask.eye.x
        y: mask.eye.y
        // Drawn on a 24 by 24 grid.
        width: 24
        height: 24
        scale: mask.eye.size / 24
        transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
          strokeColor: Util.mix(Color.menu.background, Color.menu.text, 0.7)
          strokeWidth: 2
          fillColor: "transparent"
          capStyle: ShapePath.RoundCap
          joinStyle: ShapePath.RoundJoin
          // The lid, and five lashes below it.
          PathSvg {
            path: "M 2.5 7.25 Q 12 18.25 21.5 7.25"
              + " M 12 12.75 L 12 16.75"
              + " M 7.6 11.45 L 5.9 14.85"
              + " M 16.4 11.45 L 18.1 14.85"
              + " M 4.2 9.05 L 1.8 11.45"
              + " M 19.8 9.05 L 22.2 11.45"
          }
        }
      }
    }

    // The app icon, as a badge in the preview's bottom-right corner.
    Rectangle {
      visible: slot.showing && slot.badgeSource !== ""
      z: 2
      width: slot.badgeSize + 4
      height: width
      radius: Math.max(3, Math.round(width * 0.15))
      x: slot.contentRect.x + slot.contentRect.width - width - 2
      y: slot.contentRect.y + slot.contentRect.height - height - 2
      color: Util.alpha(Color.menu.background, 0.8)

      Image {
        anchors.centerIn: parent
        width: slot.badgeSize
        height: width
        source: slot.badgeSource
        sourceSize.width: width
        sourceSize.height: height
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        smooth: true
      }
    }
  }

  function pluginId() {
    return String((root.manifest && root.manifest.id) || "io.github.gabrielvincent.switcharoo")
  }

  function shellEntry() {
    // Omarchy 4.0.6 hands third-party plugins a scoped shell API without
    // shellConfig, so read our inline settings from shell.json directly.
    // Older shells still expose the full config and are used when present.
    var config = root.shell && root.shell.shellConfig
      ? root.shell.shellConfig : root.fileShellConfig
    return WindowModel.pluginEntry(config, root.pluginId())
  }

  function parsePayload(payloadJson) {
    if (!payloadJson) return {}
    try {
      var parsed = JSON.parse(payloadJson)
      return parsed && typeof parsed === "object" ? parsed : {}
    } catch (error) {
      console.warn("Switcharoo: invalid summon payload:", error)
      return {}
    }
  }

  function open(payloadJson) {
    var openedViaShortcut = root.openedViaShortcut
    root.openedViaShortcut = false

    var nextConfig = WindowModel.normalizedConfig(root.shellEntry(), root.parsePayload(payloadJson))

    // Hyprland consumes every Alt+Tab as a global binding, including presses
    // made while this exclusive-focus overlay is already open. Treat repeated
    // summons as navigation instead of rebuilding the model and resetting the
    // cursor to its initial position.
    if (root.opened) {
      root.runtimeConfig = nextConfig
      var delta = nextConfig.direction === "previous" ? -1 : 1
      if (root.loading) root.queuedMoveDelta += delta
      else root.move(delta < 0 ? "left" : "right")
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
      return
    }

    var commitWasArmed = root.earlyCommitArmed
    root.earlyCommitArmed = false
    earlyCommitExpiry.stop()

    root.runtimeConfig = nextConfig
    root.opened = true
    root.loading = true
    backgroundRefreshTimer.stop()
    previewStillsTimer.stop()
    previewSettleTimer.stop()
    // Views whose capture has been failing while closed may have backed off
    // to long delays; try them again soon.
    var previewKeys = Object.keys(root.previewViews)
    for (var p = 0; p < previewKeys.length; p++) root.previewViews[previewKeys[p]].retrySoon()
    // A background snapshot still in flight may predate the latest focus
    // change, so it must not decide the initial selection.
    root.discardInFlightSnapshot = snapshotProcess.running
    // The cards kept from the previous invocation are reused when they show
    // the same view. They are only shown right away when the background
    // refresh has caught up with every change since; otherwise they stay
    // hidden until the new snapshot has reordered them, so workspace previews
    // never appear in their old order and then jump.
    var reusable = windowModel.count > 0 && root.modelViewKey === WindowModel.viewKey(nextConfig)
    root.showingCachedModel = reusable && !root.modelStale
    if (!reusable) {
      windowModel.clear()
      root.modelViewKey = ""
    }
    root.errorMessage = ""
    root.showingMinimized = false
    root.queuedMoveDelta = 0
    root.chooseInitialSelection = true
    if (root.showingCachedModel) {
      // Provisional: applySnapshot() chooses again once the order is confirmed.
      root.selectedIndex = WindowModel.initialIndex(windowModel.count, nextConfig.direction)
      root.positionSelection()
    }
    root.modifierReleasedWhileLoading = commitWasArmed
    root.sawKeyEvent = false
    if (root.runtimeConfig.commitOnModifierRelease && openedViaShortcut)
      modifierWatchTimer.restart()
    else
      modifierWatchTimer.stop()
    root.requestSnapshot()
    previewGrantsTimer.restart()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() {
    root.opened = false
    previewGrantsTimer.stop()
    // Back to the captures the next open starts with.
    root.updatePreviewGrants()
    root.loading = false
    root.queuedMoveDelta = 0
    root.showingMinimized = false
    root.modifierReleasedWhileLoading = false
    root.sawKeyEvent = false
    modifierWatchTimer.stop()
    root.showingCachedModel = false
    // Closing usually follows a switch, which changes the MRU order.
    root.markModelStale()
  }

  // The order of the kept cards may have changed. While closed, refresh them
  // in the background so the reordering is done before the next open.
  function markModelStale() {
    root.modelStale = true
    root.staleSerial++
    if (!root.opened) backgroundRefreshTimer.restart()
  }

  // Prepare the cards before the first open and after a settings change.
  function primeModel() {
    if (root.opened) return
    root.runtimeConfig = WindowModel.normalizedConfig(root.shellEntry(), {})
    root.markModelStale()
  }

  function dismiss() {
    root.close()
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide(root.pluginId())
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  function requestSnapshot() {
    if (snapshotProcess.running) {
      root.refreshPending = true
      return
    }
    if (root.runtimeConfig.switchMode === "workspaces") {
      snapshotProcess.command = [
        "bash",
        "-c",
        "jq -n --argjson clients \"$(hyprctl -j clients)\" --argjson workspaces \"$(hyprctl -j workspaces)\" --argjson monitors \"$(hyprctl -j monitors)\" '{clients:$clients, workspaces:$workspaces, monitors:$monitors}'"
      ]
    } else {
      snapshotProcess.command = ["hyprctl", "-j", "clients"]
    }
    root.snapshotSerial = root.staleSerial
    snapshotProcess.running = true
  }

  function terminalCommandForPid(pid) {
    var number = Number(pid)
    if (!isFinite(number) || number <= 0) return ""

    cmdlineView.path = "/proc/" + number + "/cmdline"
    var cmdline = ""
    try {
      cmdline = cmdlineView.text()
    } catch (error) {
      return ""
    }

    return WindowModel.terminalCommandFromCmdline(cmdline)
  }

  function iconFor(windowClass, pid, title) {
    var requested = String(windowClass || "")
    var clsLower = requested.toLowerCase()

    // Icon cascade from hyprland-alttab: desktop-entry id variants first, then
    // StartupWMClass, then app-name/title matching (Chrome PWAs), then themed
    // icon names, then a generic executable icon.
    var idVariants = [requested, clsLower, requested.replace(/-/g, ""), requested.split(".")[0]]
    for (var i = 0; i < idVariants.length; i++) {
      var variant = idVariants[i]
      if (!variant) continue
      var entry = DesktopEntries.byId(variant)
      if (entry && entry.icon)
        return Quickshell.iconPath(String(entry.icon), "application-x-executable")
    }

    var entries = DesktopEntries.applications.values || []

    for (var j = 0; j < entries.length; j++) {
      var startupClass = String(entries[j].startupClass || "").toLowerCase()
      if (startupClass && startupClass === clsLower && entries[j].icon)
        return Quickshell.iconPath(String(entries[j].icon), "application-x-executable")
    }

    // Omarchy starts TUI apps in a terminal with a shared app-id (TUI.tile / TUI.float).
    // The client PID belongs to the terminal, so read its cmdline and resolve the
    // command following `-e` back to a desktop entry's icon.
    if (clsLower.indexOf("tui.") === 0) {
      var terminalCommand = root.terminalCommandForPid(pid)
      if (terminalCommand) {
        for (var k = 0; k < entries.length; k++) {
          if (WindowModel.terminalCommandFromExec(String(entries[k].execString || "")) === terminalCommand
              && entries[k].icon)
            return Quickshell.iconPath(String(entries[k].icon), "application-x-executable")
        }
        var tuiIcon = Quickshell.iconPath(terminalCommand, true)
        if (tuiIcon) return tuiIcon
      }
    }

    var titleLower = String(title || "").toLowerCase()
    if (titleLower) {
      for (var m = 0; m < entries.length; m++) {
        var appName = String(entries[m].name || "").toLowerCase()
        if (appName && titleLower.indexOf(appName) !== -1 && entries[m].icon)
          return Quickshell.iconPath(String(entries[m].icon), "application-x-executable")
      }
    }

    var themeVariants = [requested, clsLower, requested.split("-")[0], requested.split(".").pop()]
    for (var n = 0; n < themeVariants.length; n++) {
      var themeVariant = themeVariants[n]
      if (!themeVariant) continue
      var themed = Quickshell.iconPath(themeVariant, true)
      if (themed) return themed
    }

    return Quickshell.iconPath("application-x-executable", true)
  }

  function registerPreview(key, view) {
    root.previewViews[key] = view
    root.previewRevision++
  }

  function unregisterPreview(key, view) {
    if (root.previewViews[key] !== view) return
    delete root.previewViews[key]
    root.previewRevision++
  }

  // `revision` is only there so that bindings follow views coming and going.
  function previewFor(address, revision) {
    return root.previewViews[WindowModel.previewKey(address)] || null
  }

  // Decides which windows hold a capture. Only those on the cards in view
  // do: while closed, the cards the next open shows first, so that it starts
  // with their stills. Among these, cards are served in order for as long as
  // the estimated buffers fit in previewMemoryLimit. Every other capture is
  // released, which frees its buffers, and its window shows its icon until
  // its card comes into view. While open, captures already running are kept
  // as far as the limit allows, so that scrolling back does not restart them.
  function updatePreviewGrants() {
    var firstRow = 0
    var lastRow = root.runtimeConfig.maxVisibleRows - 1
    var perRow = root.runtimeConfig.itemsPerRow
    if (root.opened && grid.cellHeight > 0 && grid.height > 0) {
      perRow = root.visualColumns
      // A row of which only a sliver shows does not count as in view.
      var sliver = Math.floor(grid.cellHeight / 8)
      firstRow = Math.floor(Math.max(0, grid.contentY + sliver) / grid.cellHeight)
      lastRow = Math.floor(Math.max(0, grid.contentY + grid.height - 1 - sliver) / grid.cellHeight)
    }
    var range = WindowModel.cardRange(windowModel.count, perRow, firstRow, lastRow)
    var wanted = []
    for (var i = range.first; i < range.end; i++) {
      var row = windowModel.get(i)
      if (row.address) wanted.push(WindowModel.previewKey(row.address))
      var tiles = []
      try {
        tiles = JSON.parse(row.layoutJson || "[]")
      } catch (error) {
        tiles = []
      }
      for (var t = 0; t < tiles.length; t++) wanted.push(WindowModel.previewKey(tiles[t].address))
    }
    if (root.opened) wanted = wanted.concat(Object.keys(root.previewGrants))
    wanted = wanted.filter(function(key) { return root.protectedWindows[key] !== true })
    var grants = WindowModel.previewGrants(wanted, root.previewCosts, root.runtimeConfig.previewMemoryLimit * 1048576)
    if (!WindowModel.sameKeys(grants, root.previewGrants)) root.previewGrants = grants
  }

  // Asks Hyprland which of the previewable windows are kept out of screen
  // sharing. The answer comes a moment after the snapshot that asked; until
  // then a window counts as what it was before, and a new one as unprotected:
  // Hyprland blanks the capture of a protected window itself, so nothing of
  // it shows meanwhile either.
  function requestProtection() {
    if (protectionProcess.running) {
      root.protectionPending = true
      return
    }
    root.protectionPending = false
    var query = WindowModel.protectionQuery(root.previewAddresses)
    if (query.keys.length === 0) {
      root.applyProtection({})
      return
    }
    root.protectionAsked = query.keys
    protectionProcess.command = ["hyprctl", "-j", "--batch", query.request]
    protectionProcess.running = true
  }

  function applyProtection(found) {
    if (WindowModel.sameKeys(found, root.protectedWindows)) return
    root.protectedWindows = found
    root.updatePreviewGrants()
  }

  function isMasked(address) {
    var key = WindowModel.previewKey(address)
    return root.previewAddresses[key] === true && root.protectedWindows[key] === true
  }

  // Frames are only captured while the switcher is open. While it is closed,
  // take a new still of every window a moment after the cards are refreshed
  // (previewStillsTimer folds bursts of refreshes into one and lets window
  // animations finish first), so the next open starts from the current state.
  // A capture completes the next time Hyprland renders the window's monitor.
  // A window on a hidden workspace only draws again once a capture hands it a
  // frame callback, so its first capture can return an older frame; a second
  // one a moment later (previewSettleTimer) catches up with it.
  function refreshPreviewStills(hiddenOnly) {
    var keys = Object.keys(root.previewViews)
    for (var i = 0; i < keys.length; i++) {
      var view = root.previewViews[keys[i]]
      // Views without a frame are retrying and get a fresh one anyway.
      if (!view || !view.capturable || !view.hasContent) continue
      if (hiddenOnly && view.onScreen) continue
      view.captureFrame()
    }
  }

  function selectedAddress() {
    if (root.selectedIndex < 0 || root.selectedIndex >= windowModel.count) return ""
    return String(windowModel.get(root.selectedIndex).address || "")
  }

  function selectedIdentity() {
    if (root.selectedIndex < 0 || root.selectedIndex >= windowModel.count) return ""
    return String(windowModel.get(root.selectedIndex).selectionKey || "")
  }

  function applySnapshot(rawText, exitCode) {
    pointerGate.reset()
    var previousIdentity = root.selectedIdentity()
    var entries = []
    var workspaceMode = root.runtimeConfig.switchMode === "workspaces"
    var allClients = null
    var allMonitors = null
    var subject = workspaceMode ? "workspaces" : "clients"

    if (exitCode !== 0) {
      root.errorMessage = "Unable to query Hyprland " + subject
    } else {
      try {
        if (workspaceMode) {
          var combined = JSON.parse(String(rawText || "{}"))
          var clientsSnapshot = combined.clients || []
          var monitorsSnapshot = combined.monitors || []
          root.reconcileMinimizedState(clientsSnapshot)
          allClients = clientsSnapshot
          allMonitors = monitorsSnapshot
          var shownSpecials = WindowModel.shownSpecialWorkspaces(monitorsSnapshot)
          if (JSON.stringify(shownSpecials) !== JSON.stringify(root.shownSpecialWorkspaces))
            root.shownSpecialWorkspaces = shownSpecials
          var activeWorkspaceId = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : NaN
          var workspaceList = WindowModel.filteredWorkspaces(combined.workspaces || [], root.runtimeConfig, activeWorkspaceId, clientsSnapshot).filter(function(workspace) {
            return String(workspace.name || "").indexOf("special:switcharoo_minimized_workspace_") !== 0
          })
          entries = []
          if (root.showingMinimized) {
            var remainingWorkspaces = ({})
            var workspaceKeys = Object.keys(root.minimizedWorkspaces)
            for (var mw = 0; mw < workspaceKeys.length; mw++) {
              var minimizedWorkspace = root.minimizedWorkspaces[workspaceKeys[mw]]
              var addresses = minimizedWorkspace.addresses || []
              var members = clientsSnapshot.filter(function(client) {
                return client && client.mapped !== false
                  && String((client.workspace || {}).name || "") === String(minimizedWorkspace.specialTarget || "")
                  && addresses.indexOf(String(client.address || "")) !== -1
              })
              if (members.length === 0) continue
              remainingWorkspaces[workspaceKeys[mw]] = minimizedWorkspace
              var parkedWorkspace = members[0].workspace || {}
              var minimizedLayout = root.layoutTiles(WindowModel.workspaceLayout(clientsSnapshot, monitorsSnapshot, parkedWorkspace.id, members[0].monitor))
              entries.push({
                id: minimizedWorkspace.id,
                name: minimizedWorkspace.name,
                windows: members.length,
                lastwindowtitle: String(members[0].title || ""),
                monitorID: Number(members[0].monitor || 0),
                monitorAspect: WindowModel.monitorAspect(monitorsSnapshot, members[0].monitor),
                layout: minimizedLayout,
                minimized: true,
                clientAddresses: addresses
              })
            }
            root.minimizedWorkspaces = remainingWorkspaces
            root.scheduleMinimizedStateSave()
          }
          for (var w = 0; !root.showingMinimized && w < workspaceList.length; w++) {
            var ws = workspaceList[w]
            var layout = root.layoutTiles(WindowModel.workspaceLayout(clientsSnapshot, monitorsSnapshot, ws.id, ws.monitorID))
            entries.push({
              id: Number(ws.id),
              name: String(ws.name || ""),
              windows: Math.max(0, Number(ws.windows || 0)),
              lastwindowtitle: String(ws.lastwindowtitle || ""),
              monitorID: Number(ws.monitorID || 0),
              monitorAspect: WindowModel.monitorAspect(monitorsSnapshot, ws.monitorID),
              layout: layout,
              minimized: false,
              clientAddresses: clientsSnapshot.filter(function(client) {
                return client && client.mapped !== false
                  && client.workspace && Number(client.workspace.id) === Number(ws.id)
              }).map(function(client) { return String(client.address || "") })
            })
          }
        } else {
          var clientSnapshot = JSON.parse(String(rawText || "[]"))
          root.reconcileMinimizedState(clientSnapshot)
          allClients = clientSnapshot
          if (root.showingMinimized) {
            var remainingClients = ({})
            entries = WindowModel.filteredClients(clientSnapshot, { filterBy: [], excludeWorkspaces: [] }).filter(function(client) {
              var address = String(client.address || "")
              var minimizedClient = root.minimizedClients[address]
              if (!minimizedClient
                  || String((client.workspace || {}).name || "") !== String(minimizedClient.specialTarget || ""))
                return false
              remainingClients[address] = minimizedClient
              return true
            })
            root.minimizedClients = remainingClients
            root.scheduleMinimizedStateSave()
          } else {
            entries = WindowModel.filteredClients(clientSnapshot, root.runtimeConfig).filter(function(client) {
              return String((client.workspace || {}).name || "") !== "special:switcharoo_minimized"
            })
          }
        }
        root.errorMessage = ""
      } catch (error) {
        root.errorMessage = "Unable to parse Hyprland " + subject + " data"
        console.warn("Switcharoo:", root.errorMessage, error)
      }
    }

    var rows = []
    for (var i = 0; i < entries.length; i++) {
      var entry = entries[i]
      var selectionKey = workspaceMode
        ? (entry.minimized ? "minimized-workspace:" : "workspace:") + Number(entry.id)
        : "client:" + String(entry.address || "")
      // Windows can take a moment to exit after a close request. Keep their
      // entry hidden meanwhile instead of letting refreshes bring it back.
      // Workspace cards stay until Hyprland actually destroys the workspace,
      // since any of their clients may refuse to close.
      if (!workspaceMode && root.pendingKills[selectionKey]) continue
      if (workspaceMode) {
        var windows = Math.max(0, Number(entry.windows || 0))
        var workspaceId = Number(entry.id)
        rows.push({
          selectionKey: selectionKey,
          address: "",
          workspaceId: workspaceId,
          workspaceTarget: workspaceId > 0 ? String(workspaceId) : "name:" + String(entry.name || ""),
          title: String(entry.name || workspaceId),
          specialWorkspace: WindowModel.isSpecialWorkspace(entry),
          windowClass: windows + (windows === 1 ? " window" : " windows"),
          workspaceName: String(entry.lastwindowtitle || ""),
          monitor: Number(entry.monitorID || 0),
          iconSource: Quickshell.iconPath("preferences-desktop-workspaces", true)
            || Quickshell.iconPath("application-x-executable", true),
          layoutJson: JSON.stringify(entry.layout || []),
          monitorAspect: Number(entry.monitorAspect || 0),
          windowAspect: 0,
          minimized: entry.minimized === true,
          clientAddressesJson: JSON.stringify(entry.clientAddresses || [])
        })
      } else {
        var workspace = entry.workspace || {}
        var address = String(entry.address || "")
        rows.push({
          selectionKey: selectionKey,
          address: address,
          workspaceId: Number(workspace.id || 0),
          workspaceTarget: Number(workspace.id) > 0 ? String(workspace.id) : "name:" + String(workspace.name || ""),
          title: String(entry.title || entry.class || "Untitled window"),
          specialWorkspace: false,
          windowClass: String(entry.class || entry.initialClass || "Application"),
          workspaceName: String(workspace.name || workspace.id || ""),
          monitor: Number(entry.monitor || 0),
          iconSource: root.iconFor(entry.class || entry.initialClass || "", entry.pid, entry.title),
          layoutJson: "[]",
          monitorAspect: 0,
          windowAspect: WindowModel.windowAspect(entry.size),
          minimized: root.showingMinimized,
          clientAddressesJson: "[]"
        })
      }
    }
    // Update in place rather than clearing: cards that are still present keep
    // their delegates, so their icons do not have to be loaded again.
    WindowModel.syncListModel(windowModel, rows, "selectionKey")
    root.modelViewKey = root.errorMessage === "" && !root.showingMinimized
      ? WindowModel.viewKey(root.runtimeConfig) : ""
    if (root.snapshotSerial === root.staleSerial) root.modelStale = false
    // Which windows can be previewed does not depend on what this view
    // lists; which of them are captured does, see updatePreviewGrants().
    if (allClients !== null && root.errorMessage === "") {
      var selection = WindowModel.previewSelection(allClients, root.runtimeConfig, root.shownSpecialWorkspaces)
      if (!WindowModel.sameKeys(selection, root.previewAddresses)) root.previewAddresses = selection
      root.previewCosts = WindowModel.previewCosts(allClients, selection, allMonitors || root.hyprlandMonitors)
      root.requestProtection()
    }
    root.updatePreviewGrants()
    if (!root.opened) previewStillsTimer.restart()

    if (root.chooseInitialSelection) {
      root.selectedIndex = WindowModel.initialIndex(windowModel.count, root.runtimeConfig.direction)
      root.chooseInitialSelection = false
    } else if (previousIdentity) {
      var restored = -1
      for (var j = 0; j < windowModel.count; j++) {
        if (windowModel.get(j).selectionKey === previousIdentity) {
          restored = j
          break
        }
      }
      root.selectedIndex = restored >= 0 ? restored : Math.min(root.selectedIndex, Math.max(0, windowModel.count - 1))
    } else {
      root.selectedIndex = Math.min(root.selectedIndex, Math.max(0, windowModel.count - 1))
    }

    root.loading = false
    root.showingCachedModel = false
    if (root.opened) root.lastKnownCardWidth = root.calculatedCardWidth
    var queuedMoves = root.queuedMoveDelta
    root.queuedMoveDelta = 0
    while (queuedMoves > 0) {
      root.move("right")
      queuedMoves--
    }
    while (queuedMoves < 0) {
      root.move("left")
      queuedMoves++
    }
    root.positionSelection()
    if (root.opened) Qt.callLater(function() { keyCatcher.forceActiveFocus() })

    if (root.modifierReleasedWhileLoading) {
      root.modifierReleasedWhileLoading = false
      Qt.callLater(root.activateSelected)
    }
  }

  // Only what a tile draws goes into layoutJson. Titles in particular change
  // all the time, and any change to layoutJson recreates the card's tiles.
  function layoutTiles(rawLayout) {
    var tiles = []
    for (var i = 0; i < rawLayout.length; i++) {
      var tile = rawLayout[i]
      tiles.push({
        x: tile.x,
        y: tile.y,
        w: tile.w,
        h: tile.h,
        address: tile.address,
        icon: root.iconFor(tile.appClass, tile.pid, tile.title)
      })
    }
    return tiles
  }

  function positionSelection() {
    if (windowModel.count > 0)
      grid.positionViewAtIndex(root.selectedIndex, GridView.Contain)
  }

  function move(direction) {
    if (windowModel.count === 0) return
    pointerGate.reset()
    root.selectedIndex = WindowModel.nextGridIndex(
      root.selectedIndex,
      direction,
      windowModel.count,
      root.visualColumns,
      root.runtimeConfig.wrapNavigation)
    root.positionSelection()
  }

  function select(index) {
    if (index < 0 || index >= windowModel.count) return
    root.selectedIndex = index
    root.positionSelection()
  }

  function selectFromPointer(index, item, mouse) {
    if (!pointerGate.moved(item, mouse)) return
    root.select(index)
  }

  function validAddress(address) {
    return /^0x[0-9a-f]+$/i.test(String(address || ""))
  }

  function luaQuote(value) {
    return "'" + String(value || "")
      .replace(/\\/g, "\\\\")
      .replace(/'/g, "\\'")
      .replace(/[\r\n]/g, " ") + "'"
  }

  function moveClientToWorkspace(address, workspaceTarget) {
    if (!root.validAddress(address) || !workspaceTarget) return
    // In Hyprland's Lua dispatcher, follow = false is the equivalent of the
    // legacy movetoworkspacesilent dispatcher.
    Quickshell.execDetached([
      "hyprctl", "eval",
      "return hl.dispatch(hl.dsp.window.move({ workspace = " + root.luaQuote(workspaceTarget)
        + ", window = 'address:" + address + "', follow = false }))"
    ])
  }

  function minimizeSelected() {
    if (root.selectedIndex < 0 || root.selectedIndex >= windowModel.count) return
    var selected = windowModel.get(root.selectedIndex)
    if (selected.minimized) {
      if (root.restoreSelected(selected, false)) refreshTimer.restart()
      return
    }

    if (root.runtimeConfig.switchMode === "workspaces") {
      var addresses = []
      try { addresses = JSON.parse(String(selected.clientAddressesJson || "[]")) } catch (error) { return }
      addresses = addresses.filter(root.validAddress)
      if (addresses.length === 0 || selected.specialWorkspace) return

      var key = "workspace:" + String(selected.workspaceId)
      var specialTarget = "special:switcharoo_minimized_workspace_" + String(selected.workspaceId).replace(/-/g, "n")
      root.minimizedWorkspaces[key] = {
        id: Number(selected.workspaceId),
        name: String(selected.title),
        target: String(selected.workspaceTarget),
        addresses: addresses,
        specialTarget: specialTarget
      }
      // Reassign so QML observes the map update.
      root.minimizedWorkspaces = root.minimizedWorkspaces
      root.scheduleMinimizedStateSave()
      for (var i = 0; i < addresses.length; i++)
        root.moveClientToWorkspace(addresses[i], specialTarget)
    } else {
      var address = String(selected.address || "")
      if (!root.validAddress(address) || !selected.workspaceTarget) return
      root.minimizedClients[address] = {
        target: String(selected.workspaceTarget),
        specialTarget: "special:switcharoo_minimized"
      }
      root.minimizedClients = root.minimizedClients
      root.scheduleMinimizedStateSave()
      root.moveClientToWorkspace(address, "special:switcharoo_minimized")
    }
    refreshTimer.restart()
  }

  function restoreSelected(selected, focus) {
    // Pending kills carry the mode they were made in, since the switcher may
    // have been reopened in another mode by the time they resolve.
    if ((selected.mode || root.runtimeConfig.switchMode) === "workspaces") {
      var workspaceKey = "workspace:" + String(selected.workspaceId)
      var minimizedWorkspace = root.minimizedWorkspaces[workspaceKey]
      if (!minimizedWorkspace) return false
      delete root.minimizedWorkspaces[workspaceKey]
      root.minimizedWorkspaces = root.minimizedWorkspaces
      root.scheduleMinimizedStateSave()
      var addresses = minimizedWorkspace.addresses || []
      for (var i = 0; i < addresses.length; i++)
        root.moveClientToWorkspace(addresses[i], minimizedWorkspace.target)
      if (focus !== false) {
        Quickshell.execDetached([
          "hyprctl", "eval",
          "return hl.dispatch(hl.dsp.focus({ workspace = " + root.luaQuote(minimizedWorkspace.target) + " }))"
        ])
      }
      return true
    }

    var address = String(selected.address || "")
    var minimizedClient = root.minimizedClients[address]
    if (!minimizedClient) return false
    delete root.minimizedClients[address]
    root.minimizedClients = root.minimizedClients
    root.scheduleMinimizedStateSave()
    root.moveClientToWorkspace(address, minimizedClient.target)
    if (focus !== false) {
      Quickshell.execDetached([
        "hyprctl", "eval",
        "return hl.dispatch(hl.dsp.focus({ window = 'address:" + address + "' }))"
      ])
    }
    return true
  }

  function toggleMinimized() {
    root.showingMinimized = !root.showingMinimized
    root.chooseInitialSelection = true
    root.loading = true
    root.requestSnapshot()
  }

  function activateSelected() {
    if (root.selectedIndex < 0 || root.selectedIndex >= windowModel.count) {
      if (!root.loading) root.dismiss()
      return
    }

    var selected = windowModel.get(root.selectedIndex)
    // A workspace that is being closed may vanish at any moment. Don't switch
    // to it; if a client refuses, revealRefusedWindow() focuses that client.
    if (root.pendingKills[String(selected.selectionKey)]) {
      root.dismiss()
      return
    }
    if (selected.minimized) {
      if (root.restoreSelected(selected)) root.dismiss()
      return
    }
    if (root.runtimeConfig.switchMode === "workspaces") {
      var workspaceTarget = String(selected.workspaceTarget || "")
      if (!workspaceTarget) {
        root.dismiss()
        return
      }

      root.dismiss()
      Quickshell.execDetached([
        "hyprctl",
        "eval",
        "return hl.dispatch(hl.dsp.focus({ workspace = " + root.luaQuote(workspaceTarget) + " }))"
      ])
      return
    }

    var address = String(selected.address || "")
    if (!root.validAddress(address)) {
      if (!root.loading) root.dismiss()
      return
    }

    root.dismiss()
    Quickshell.execDetached([
      "hyprctl",
      "eval",
      "return hl.dispatch(hl.dsp.focus({ window = 'address:" + address + "' }))"
    ])
  }

  // Public IPC method for callers that want to commit the current selection
  // explicitly (for example a custom compositor binding). The "allowEarly"
  // path arms an imminent open when a release arrives before the summon IPC
  // does.
  function commitSelection(mode) {
    if (!root.opened) {
      if (String(mode || "") !== "allowEarly") return "closed"
      root.earlyCommitArmed = true
      earlyCommitExpiry.restart()
      return "armed"
    }
    if (root.loading) {
      root.modifierReleasedWhileLoading = true
      return "pending"
    }
    root.activateSelected()
    return "ok"
  }

  function closeSelected() {
    if (root.selectedIndex < 0 || root.selectedIndex >= windowModel.count) return
    var selected = windowModel.get(root.selectedIndex)
    // Asking again could stack a second confirmation dialog.
    if (root.pendingKills[String(selected.selectionKey)]) return
    var addresses = []
    if (root.runtimeConfig.switchMode === "workspaces") {
      try { addresses = JSON.parse(String(selected.clientAddressesJson || "[]")) } catch (error) { return }
    } else {
      addresses = [String(selected.address || "")]
    }
    addresses = addresses.filter(root.validAddress)
    if (addresses.length === 0) return

    root.pendingKills[String(selected.selectionKey)] = {
      mode: root.runtimeConfig.switchMode,
      minimized: selected.minimized === true,
      workspaceId: Number(selected.workspaceId),
      address: String(selected.address || ""),
      addresses: addresses,
      popups: [],
      deadline: Date.now() + root.killRefusalTimeout
    }
    root.pendingKills = root.pendingKills
    killCheckTimer.start()

    for (var i = 0; i < addresses.length; i++) {
      Quickshell.execDetached([
        "hyprctl",
        "eval",
        "return hl.dispatch(hl.dsp.window.close({ window = 'address:" + addresses[i] + "' }))"
      ])
    }
    if (root.runtimeConfig.switchMode === "workspaces") return
    windowModel.remove(root.selectedIndex)
    root.selectedIndex = Math.min(root.selectedIndex, Math.max(0, windowModel.count - 1))
    root.positionSelection()
  }

  function notePopupCandidate(address) {
    if (!root.validAddress(address)) return
    var keys = Object.keys(root.pendingKills)
    for (var k = 0; k < keys.length; k++)
      root.pendingKills[keys[k]].popups.push(address)
    for (var w = 0; w < root.lateDialogWatches.length; w++)
      root.lateDialogWatches[w].popups.push(address)
  }

  function resolvePendingKills(rawText) {
    var clients = []
    try { clients = JSON.parse(String(rawText || "[]")) } catch (error) { return }

    var now = Date.now()
    // A watch is a close request for the one refused window: it resolves with
    // the dialog if one opens, or ends when the window exits or time runs out.
    var watches = []
    for (var w = 0; w < root.lateDialogWatches.length; w++) {
      var watch = root.lateDialogWatches[w]
      var late = WindowModel.resolveKill(watch, clients, now)
      if (late.popup) root.focusRefusal(root.workspaceTargetFor(late.window.workspace), late.window, late.popup)
      else if (late.state === "pending") watches.push(watch)
    }

    var remaining = ({})
    var keys = Object.keys(root.pendingKills)
    for (var k = 0; k < keys.length; k++) {
      var kill = root.pendingKills[keys[k]]
      var result = WindowModel.resolveKill(kill, clients, now)
      if (result.state === "pending") remaining[keys[k]] = kill
      else if (result.state === "refused") {
        root.revealRefusedWindow(kill, result.window, result.popup)
        if (!result.popup)
          watches.push({
            addresses: [String(result.window.address)],
            popups: [],
            deadline: now + root.lateDialogTimeout
          })
      }
    }
    root.pendingKills = remaining
    root.lateDialogWatches = watches
  }

  function workspaceTargetFor(workspace) {
    var id = Number(workspace && workspace.id)
    var name = String(workspace && workspace.name || "")
    if (id > 0) return String(id)
    return name.indexOf("special:") === 0 ? name : "name:" + name
  }

  function restoreTargetFor(kill) {
    var record = kill.mode === "workspaces"
      ? root.minimizedWorkspaces["workspace:" + String(kill.workspaceId)]
      : root.minimizedClients[kill.address]
    return record ? String(record.target || "") : ""
  }

  // A window that refused to close is usually waiting on the user (e.g. a
  // "Save changes?" dialog). Leave it alive, close the switcher, and bring the
  // window and its dialog into view so the user can answer.
  function revealRefusedWindow(kill, window, popup) {
    var target = kill.minimized ? root.restoreTargetFor(kill) : root.workspaceTargetFor(window.workspace)
    if (kill.minimized) root.restoreSelected(kill, false)
    root.focusRefusal(target, window, popup)
  }

  function focusRefusal(target, window, popup) {
    var lines = []
    if (popup) {
      // The dialog may have opened on the active workspace instead of next to
      // the window that owns it.
      if (target && root.workspaceTargetFor(popup.workspace) !== target)
        lines.push("hl.dispatch(hl.dsp.window.move({ workspace = " + root.luaQuote(target)
          + ", window = 'address:" + popup.address + "', follow = false }))")
      lines.push("hl.dispatch(hl.dsp.focus({ window = 'address:" + window.address + "' }))")
    }
    lines.push("return hl.dispatch(hl.dsp.focus({ window = 'address:" + (popup || window).address + "' }))")

    if (root.opened) root.dismiss()
    root.pendingRevealScript = lines.join("\n")
    revealTimer.restart()
  }

  function isReleaseModifier(key) {
    return key === Qt.Key_Alt
  }

  function modifierKeyExpr() {
    return 'hl.is_key_down("Alt_L") or hl.is_key_down("Alt_R")'
  }

  function loadMinimizedState(raw) {
    if (root.minimizedStateLoaded) return
    try {
      var state = JSON.parse(String(raw || "{}"))
      root.minimizedClients = state && typeof state.clients === "object" ? state.clients : ({})
      root.minimizedWorkspaces = state && typeof state.workspaces === "object" ? state.workspaces : ({})
    } catch (error) {
      console.warn("Switcharoo: invalid minimized state:", error)
      root.minimizedClients = ({})
      root.minimizedWorkspaces = ({})
    }
    root.minimizedStateLoaded = true
  }

  function reconcileMinimizedState(clients) {
    var present = ({})
    var source = Array.isArray(clients) ? clients : []
    for (var i = 0; i < source.length; i++) {
      var address = String(source[i] && source[i].address || "")
      if (root.validAddress(address) && source[i].mapped !== false)
        present[address] = true
    }

    var changed = false
    var clientsNext = ({})
    var clientKeys = Object.keys(root.minimizedClients)
    for (var c = 0; c < clientKeys.length; c++) {
      var clientAddress = clientKeys[c]
      if (present[clientAddress]) clientsNext[clientAddress] = root.minimizedClients[clientAddress]
      else changed = true
    }

    var workspacesNext = ({})
    var workspaceKeys = Object.keys(root.minimizedWorkspaces)
    for (var w = 0; w < workspaceKeys.length; w++) {
      var key = workspaceKeys[w]
      var minimizedWorkspace = root.minimizedWorkspaces[key]
      var addresses = Array.isArray(minimizedWorkspace.addresses) ? minimizedWorkspace.addresses : []
      var existingAddresses = addresses.filter(function(address) { return present[String(address)] })
      if (existingAddresses.length === 0) {
        changed = true
        continue
      }
      if (existingAddresses.length !== addresses.length) changed = true
      var copy = JSON.parse(JSON.stringify(minimizedWorkspace))
      copy.addresses = existingAddresses
      workspacesNext[key] = copy
    }

    if (!changed) return
    root.minimizedClients = clientsNext
    root.minimizedWorkspaces = workspacesNext
    root.scheduleMinimizedStateSave()
  }

  function scheduleMinimizedStateSave() {
    if (root.minimizedStateDirectoryReady) minimizedStateSaveTimer.restart()
  }

  function saveMinimizedState() {
    minimizedStateFile.setText(JSON.stringify({
      version: 1,
      clients: root.minimizedClients,
      workspaces: root.minimizedWorkspaces
    }) + "\n")
  }

  onLoadingChanged: {
    if (!root.loading)
      root.lastKnownCardWidth = root.calculatedCardWidth
  }

  Component.onCompleted: {
    ensureMinimizedStateDir.running = true
    specialWorkspaceQuery.running = true
    // After the preview pool's views have registered with the buffer manager.
    Qt.callLater(function() {
      root.previewWarmup = true
      previewWarmupTimer.start()
    })
  }

  Process {
    id: specialWorkspaceQuery
    command: ["hyprctl", "-j", "monitors"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          root.shownSpecialWorkspaces = WindowModel.shownSpecialWorkspaces(JSON.parse(text))
        } catch (error) {
          console.warn("Switcharoo: unable to parse Hyprland monitors:", error)
        }
      }
    }
  }

  Timer {
    id: previewWarmupTimer
    interval: 1000
    onTriggered: root.previewWarmup = false
  }

  // ScreencopyView can only allocate buffers once a window of this process
  // has initialised its scene graph, and otherwise waits for the next window
  // to do so. The switcher's panel stays hidden until the first open, so map
  // an empty, transparent 1×1 surface briefly at startup. Without it, every
  // card would show its icon on the first open while capture only starts.
  PanelWindow {
    id: previewWarmupWindow
    visible: root.previewWarmup
    anchors { left: true; bottom: true }
    implicitWidth: 1
    implicitHeight: 1
    color: "transparent"
    mask: Region {}
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-switcharoo-warmup"
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  }

  Process {
    id: ensureMinimizedStateDir
    command: ["mkdir", "-p", root.minimizedStateDir]
    onExited: {
      root.minimizedStateDirectoryReady = true
      // Keep the initial read behind mkdir. Otherwise a missing file can be
      // reported before the directory exists, and a quick minimize can try
      // to write into that missing directory.
      minimizedStateFile.reload()
      // A missing file may have completed its implicit load before mkdir.
      // Schedule after the explicit reload so first-run state is persisted.
      root.scheduleMinimizedStateSave()
    }
  }

  ListModel { id: windowModel }

  FileView {
    id: minimizedStateFile
    path: root.minimizedStatePath
    watchChanges: false
    atomicWrites: true
    printErrors: false
    onLoaded: root.loadMinimizedState(text())
    onLoadFailed: {
      root.loadMinimizedState("")
      // Persist an empty state on first run as well. This both initializes the
      // file and makes the persistence location observable before the first
      // minimize action.
      root.scheduleMinimizedStateSave()
    }
    onSaveFailed: console.warn("Switcharoo: failed to save minimized state", error)
  }

  Timer {
    id: minimizedStateSaveTimer
    interval: 100
    repeat: false
    onTriggered: root.saveMinimizedState()
  }

  FileView {
    id: shellConfigFile
    path: root.shellConfigPath
    watchChanges: true
    printErrors: false
    onLoaded: {
      root.fileShellConfig = WindowModel.parseShellConfig(text())
      root.primeModel()
    }
    onLoadFailed: {
      root.fileShellConfig = null
      root.primeModel()
    }
    onFileChanged: reload()
  }

  FileView {
    id: cmdlineView
    preload: false
    blockAllReads: true
    printErrors: false
  }

  PointerMoveGate {
    id: pointerGate
    referenceItem: card
  }

  Process {
    id: snapshotProcess
    command: ["hyprctl", "-j", "clients"]
    stdout: StdioCollector {
      id: snapshotOutput
      waitForEnd: true
    }
    onExited: function(exitCode) {
      if (root.discardInFlightSnapshot) {
        root.discardInFlightSnapshot = false
        root.refreshPending = false
        Qt.callLater(root.requestSnapshot)
        return
      }
      root.applySnapshot(snapshotOutput.text, exitCode)
      if (root.refreshPending) {
        root.refreshPending = false
        if (root.opened) refreshTimer.restart()
        else backgroundRefreshTimer.restart()
      }
    }
  }

  Process {
    id: protectionProcess
    command: []
    stdout: StdioCollector {
      id: protectionOutput
      waitForEnd: true
    }
    onExited: function(exitCode) {
      var found = exitCode === 0
        ? WindowModel.protectedWindows(root.protectionAsked, protectionOutput.text) : null
      // Keep what was known when the answer is unusable.
      if (found !== null) root.applyProtection(found)
      if (root.protectionPending) root.requestProtection()
    }
  }

  Timer {
    id: refreshTimer
    interval: 100
    onTriggered: if (root.opened) root.requestSnapshot()
  }

  Timer {
    id: backgroundRefreshTimer
    // Short, so a quick second Alt+Tab already finds the new order, but long
    // enough to fold the burst of events of a single switch into one refresh.
    interval: 80
    onTriggered: if (!root.opened) root.requestSnapshot()
  }

  // Folds the many scroll positions of one move into a single update.
  Timer {
    id: previewGrantsTimer
    interval: 0
    onTriggered: root.updatePreviewGrants()
  }

  Timer {
    id: previewStillsTimer
    interval: 400
    onTriggered: {
      if (root.opened) return
      root.refreshPreviewStills(false)
      previewSettleTimer.restart()
    }
  }

  Timer {
    id: previewSettleTimer
    interval: 250
    onTriggered: if (!root.opened) root.refreshPreviewStills(true)
  }

  Timer {
    id: killCheckTimer
    interval: 200
    repeat: true
    onTriggered: {
      if (Object.keys(root.pendingKills).length === 0 && root.lateDialogWatches.length === 0) {
        stop()
        return
      }
      if (!killCheck.running) killCheck.running = true
    }
  }

  Process {
    id: killCheck
    command: ["hyprctl", "-j", "clients"]
    stdout: StdioCollector {
      onStreamFinished: root.resolvePendingKills(text)
    }
  }

  Timer {
    id: revealTimer
    // Lets the switcher's exclusive focus go away, and any restore moves of a
    // minimized window land, before focusing the refused window.
    interval: 150
    onTriggered: Quickshell.execDetached(["hyprctl", "eval", root.pendingRevealScript])
  }

  Timer {
    id: earlyCommitExpiry
    interval: 500
    onTriggered: root.earlyCommitArmed = false
  }

  Timer {
    id: modifierWatchTimer
    interval: 60
    repeat: true
    onTriggered: {
      if (!root.opened || !root.runtimeConfig.commitOnModifierRelease || root.sawKeyEvent) {
        stop()
        return
      }
      if (!modifierCheck.running) {
        modifierCheck.command = [
          "hyprctl",
          "eval",
          "error(tostring(" + root.modifierKeyExpr() + "))"
        ]
        modifierCheck.running = true
      }
    }
  }

  Process {
    id: modifierCheck
    command: []
    stdout: StdioCollector {
      onStreamFinished: {
        if (!root.opened || !root.runtimeConfig.commitOnModifierRelease || root.sawKeyEvent) return
        if (!text.trim().endsWith("true"))
          root.commitSelection()
      }
    }
  }

  Timer {
    id: bindingsCheckTimer
    interval: 3000
    running: true
    onTriggered: if (!bindingsCheck.running) bindingsCheck.running = true
  }

  Process {
    id: bindingsCheck
    command: ["hyprctl", "-j", "binds"]
    stdout: StdioCollector {
      onStreamFinished: {
        var binds = []
        try { binds = JSON.parse(text) } catch (error) { return }
        if (!binds.some(function(bind) { return bind && bind.description === "Switcharoo switcher" }))
          missingBindingsNotify.running = true
      }
    }
  }

  Process {
    id: missingBindingsNotify
    command: [
      "sh",
      "-c",
      'action=$(notify-send -u critical -A default="Open README" "Switcharoo" ' +
      '"No keybinding found. Add switcharoo-bindings.lua to your Hyprland config."); ' +
      '[ "$action" = "default" ] && xdg-open ' +
      '"https://github.com/gabrielvincent/switcharoo/blob/main/README.md"'
    ]
  }

  GlobalShortcut {
    appid: "omarchy-switcharoo"
    name: "next"
    onPressed: {
      root.openedViaShortcut = true
      root.open('{"direction":"next"}')
    }
  }

  GlobalShortcut {
    appid: "omarchy-switcharoo"
    name: "previous"
    onPressed: {
      root.openedViaShortcut = true
      root.open('{"direction":"previous"}')
    }
  }

  // Icons resolved before the desktop entries have loaded fall back to theme
  // icon names. Resolve them again while closed: on open, a changed icon would
  // recreate the tiles of its card and load every icon in it again.
  Connections {
    target: DesktopEntries
    function onApplicationsChanged() { root.markModelStale() }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = String(event && event.name || "")
      // openwindow>>ADDRESS,WORKSPACE,CLASS,TITLE. Watched even while closed:
      // a close confirmation dialog can show up after the switcher commits.
      if (name === "openwindow")
        root.notePopupCandidate("0x" + String(event.data || "").split(",")[0])
      var structural = [
        "openwindow", "closewindow", "movewindow", "movewindowv2",
        "workspace", "createworkspace", "destroyworkspace", "moveworkspace", "focusedmon",
        "fullscreen", "activespecial"
      ].indexOf(name) !== -1
      if (name === "activespecial")
        root.shownSpecialWorkspaces = WindowModel.withActiveSpecial(root.shownSpecialWorkspaces, event.data)
      if (root.opened) {
        if (structural || name === "windowtitle") refreshTimer.restart()
        return
      }
      // While closed, follow whatever changes the order of the kept cards.
      // Titles are left for the snapshot taken on open: they change far too
      // often and updating one does not move any card.
      if (name === "activewindowv2") {
        // Hyprland repeats this event when the focused window is retitled.
        var active = String(event.data || "")
        if (active === root.lastActiveAddress) return
        root.lastActiveAddress = active
        root.markModelStale()
      } else if (structural) {
        root.markModelStale()
      }
    }
  }

  PanelWindow {
    id: panel
    visible: root.opened
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "omarchy-switcharoo"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore

    // Counts presented frames, for PreviewSlot's held copy.
    Item {
      id: framesProbe
      Connections {
        target: framesProbe.Window.window
        function onFrameSwapped() { root.panelFrames++ }
      }
    }

    // Views wait here while no card shows their window. Being invisible, they
    // keep their last frame without capturing; the views lent out capture
    // continuously while the switcher is open. A view only has a capture, and
    // with it a frame, while its window is in previewGrants.
    Item {
      id: previewPool
      visible: false

      // Registers with the buffer manager at startup even when there are no
      // windows yet; see previewWarmupWindow.
      ScreencopyView {}
    }

    // An Instantiator rather than a Repeater: a Repeater restacks each new
    // view next to the previous one, which fails while that one is lent out.
    Instantiator {
      model: Hyprland.toplevels

      delegate: ScreencopyView {
        id: preview
        required property var modelData
        readonly property string key: WindowModel.previewKey(modelData.address)
        readonly property string workspaceName: modelData.workspace ? String(modelData.workspace.name || "") : ""
        readonly property bool capturable: root.previewGrants[preview.key] === true
          && WindowModel.isPreviewableWorkspace(preview.workspaceName, root.shownSpecialWorkspaces)
        // On a workspace shown on a monitor, where its content can change.
        readonly property bool onScreen: preview.modelData.workspace !== null
          && (preview.workspaceName.indexOf("special:") === 0
            ? WindowModel.isPreviewableWorkspace(preview.workspaceName, root.shownSpecialWorkspaces)
            : preview.modelData.workspace.active === true)
        property bool recapturing: false
        // When the current capture session started, or 0 without one.
        property real sessionStart: 0
        property int failedAttempts: 0
        readonly property bool awaitingFrame: WindowModel.captureNeedsRetry(
          preview.capturable, preview.modelData.wayland !== null, preview.hasContent)

        // The Wayland handle shows up shortly after the toplevel itself.
        captureSource: preview.capturable && !preview.recapturing ? preview.modelData.wayland : null
        live: root.opened
        paintCursor: false
        // Fit the slot this view is lent to, keeping the window's aspect.
        constraintSize: parent ? Qt.size(parent.width, parent.height) : Qt.size(0, 0)
        width: implicitWidth
        height: implicitHeight
        x: parent ? Math.round((parent.width - width) / 2) : 0
        y: parent ? Math.round((parent.height - height) / 2) : 0

        // A capture that fails (Hyprland refuses one when the window was
        // resized while it was being set up) ends the capture session and
        // drops the frame, and nothing signals it. For as long as the view
        // has no frame, start a new session once the current one has had
        // time to deliver its first frame, backing off between attempts.
        // The wait counts from the session's start, so a session that is
        // still on its way to a frame is never cut short.
        function scheduleRetry() {
          if (!preview.awaitingFrame) {
            retryTimer.stop()
            return
          }
          retryTimer.interval = WindowModel.captureRetryWait(
            preview.sessionStart, preview.failedAttempts, root.opened, Date.now())
          retryTimer.restart()
        }

        function retrySoon() {
          preview.failedAttempts = 0
          preview.scheduleRetry()
        }

        onCaptureSourceChanged: {
          preview.sessionStart = preview.captureSource ? Date.now() : 0
          preview.scheduleRetry()
        }
        onAwaitingFrameChanged: preview.scheduleRetry()
        onHasContentChanged: if (preview.hasContent) preview.failedAttempts = 0
        onCapturableChanged: if (!preview.capturable) preview.failedAttempts = 0

        Timer {
          id: retryTimer
          onTriggered: {
            if (!preview.awaitingFrame) return
            preview.failedAttempts++
            // Clearing the source ends the session; restoring it starts one.
            preview.recapturing = true
            preview.recapturing = false
          }
        }

        Component.onCompleted: {
          preview.parent = previewPool
          root.registerPreview(preview.key, preview)
          preview.scheduleRetry()
        }
        Component.onDestruction: root.unregisterPreview(preview.key, preview)
      }
    }

    Rectangle {
      anchors.fill: parent
      color: Color.menu.scrim
      visible: root.runtimeConfig.dimBackdrop
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    BorderSurface {
      id: card
      anchors.centerIn: parent
      width: root.cardWidth
      height: root.cardHeight
      radius: Style.cornerRadius
      color: Color.menu.background
      borderSpec: Border.surfaceSpec("menu", "border", Color.menu.border, root.surfaceBorderWidth)
      padding: root.contentPadding

      MouseArea { anchors.fill: parent; onClicked: function(mouse) { mouse.accepted = true } }

      Item {
        id: keyCatcher
        anchors.fill: parent
        focus: true
        z: 10

        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          root.sawKeyEvent = true
          modifierWatchTimer.stop()
          var text = String(event.text || "").toLowerCase()
          var backwardsTab = event.key === Qt.Key_Backtab
            || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))

          if (event.key === Qt.Key_Escape) {
            if (root.showingMinimized) root.toggleMinimized()
            else root.dismiss()
          } else if ((event.modifiers & Qt.ShiftModifier) && text === "m") {
            root.toggleMinimized()
          } else if (text === "m") {
            root.minimizeSelected()
          } else if (event.key === Qt.Key_Delete || text === root.runtimeConfig.killKey) {
            root.closeSelected()
          } else if (event.key === Qt.Key_Left || text === "h" || backwardsTab) {
            root.move("left")
          } else if (event.key === Qt.Key_Right || text === "l" || event.key === Qt.Key_Tab) {
            root.move("right")
          } else if (event.key === Qt.Key_Down || text === "j") {
            root.move("down")
          } else if (event.key === Qt.Key_Up || text === "k") {
            root.move("up")
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.activateSelected()
          } else {
            return
          }
          event.accepted = true
        }

        Keys.onReleased: function(event) {
          root.sawKeyEvent = true
          modifierWatchTimer.stop()
          if (!root.runtimeConfig.commitOnModifierRelease || !root.isReleaseModifier(event.key)) return
          root.commitSelection()
          event.accepted = true
        }
      }

      Column {
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: 0

        Item {
          width: parent.width
          height: root.headerHeight

          Text {
            visible: root.showingMinimized
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: "←"
            color: Color.menu.text
            opacity: 0.72
            font.family: Style.font.menuFamily
            font.pixelSize: Style.font.body

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.toggleMinimized()
            }
          }

          Text {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: root.loading ? "Loading…" : root.windowCount
              + (root.runtimeConfig.switchMode === "workspaces"
                ? (root.windowCount === 1 ? " workspace" : " workspaces")
                : (root.windowCount === 1 ? " window" : " windows"))
            color: Color.menu.text
            opacity: 0.58
            font.family: Style.font.menuFamily
            font.pixelSize: Style.font.caption
          }
        }

        Item {
          width: parent.width
          height: Math.max(0, parent.height - root.headerHeight - root.footerHeight)

          GridView {
            id: grid
            // The initial snapshot is asynchronous.  Cards kept from the
            // previous invocation are only visible meanwhile when they are
            // known to be current (see open()); showing stale ones makes the
            // cards appear to reorder on open.  Refreshes after loading do not
            // set loading, so normal live updates remain visible without
            // causing a flash.
            visible: !root.loading || root.showingCachedModel
            anchors.centerIn: parent
            width: Math.min(parent.width, root.gridWidth)
            height: parent.height
            model: windowModel
            clip: true
            cellWidth: root.cellWidth
            cellHeight: root.cellHeight
            boundsBehavior: Flickable.StopAtBounds
            // The cards in view decide which windows are captured.
            onContentYChanged: if (root.opened) previewGrantsTimer.restart()
            onHeightChanged: if (root.opened) previewGrantsTimer.restart()

            ScrollBar.vertical: ScrollBar {
              policy: grid.contentHeight > grid.height ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
              width: Style.space(4)

              background: Rectangle {
                color: "transparent"
              }

              contentItem: Rectangle {
                implicitWidth: Style.space(4)
                radius: width / 2
                color: Util.alpha(Color.menu.text, 0.55)
              }
            }

            delegate: Rectangle {
              id: windowCard
              required property int index
              required property string address
              required property string title
              required property string windowClass
              required property string workspaceName
              required property bool specialWorkspace
              required property string iconSource
              required property string layoutJson
              required property real monitorAspect
              required property real windowAspect

              readonly property bool selected: index === root.selectedIndex
              readonly property bool workspaceMode: root.runtimeConfig.switchMode === "workspaces"
              readonly property var tiles: JSON.parse(windowCard.layoutJson)

              width: root.cellWidth - Style.space(8)
              height: root.cellHeight - Style.space(8)
              radius: Style.cornerRadius
              color: selected ? Color.menu.selectedBackground : Style.normalFillFor(Color.menu.text, Color.accent)
              border.width: selected ? Math.max(2, Style.focusBorderWidth) : Style.normalBorderWidth
              border.color: selected ? Color.accent : Style.normalBorderFor(Color.menu.text, Color.accent)

              // Workspace mode: miniature tiled layout preview.
              Item {
                visible: windowCard.workspaceMode
                anchors.fill: parent

                Item {
                  id: canvasArea
                  anchors {
                    fill: parent
                    margins: Style.spacing.md
                    bottomMargin: root.runtimeConfig.showWorkspace ? Style.space(46) : Style.spacing.md
                  }

                  // Shaped like the workspace's monitor, so that each tile has
                  // its window's proportions and a preview fills it.
                  Item {
                    id: workspaceCanvas
                    readonly property var fitted: WindowModel.fitAspect(canvasArea.width, canvasArea.height, windowCard.monitorAspect)
                    anchors.centerIn: parent
                    width: Math.floor(workspaceCanvas.fitted.width)
                    height: Math.floor(workspaceCanvas.fitted.height)
                    clip: true

                    Repeater {
                      model: windowCard.tiles
                      delegate: Rectangle {
                        id: tile
                        x: workspaceCanvas.width * modelData.x
                        y: workspaceCanvas.height * modelData.y
                        width: workspaceCanvas.width * modelData.w
                        height: workspaceCanvas.height * modelData.h
                        radius: 2
                        clip: true
                        color: windowCard.selected
                          ? Util.alpha(Color.menu.selectedText, 0.16)
                          : Util.alpha(Color.menu.text, 0.12)
                        border.width: 1
                        border.color: windowCard.selected
                          ? Util.alpha(Color.menu.selectedText, 0.45)
                          : Util.alpha(Color.menu.text, 0.28)

                        PreviewSlot {
                          id: tilePreview
                          anchors.fill: parent
                          anchors.margins: tile.border.width
                          view: root.previewFor(modelData.address, root.previewRevision)
                          pool: previewPool
                          masked: root.isMasked(modelData.address)
                          badgeSource: modelData.icon || ""
                          badgeSize: Math.round(Math.min(Math.min(tile.width, tile.height) - 8,
                            Math.max(30, Math.min(54, Math.min(tile.width, tile.height) * 0.9))))
                        }

                        Image {
                          visible: !tilePreview.showing
                          anchors.centerIn: parent
                          width: Math.max(14, Math.min(parent.width, parent.height) * 0.6)
                          height: width
                          source: modelData.icon || ""
                          sourceSize.width: width
                          sourceSize.height: height
                          fillMode: Image.PreserveAspectFit
                          asynchronous: true
                          smooth: true
                        }
                      }
                    }
                  }
                }

                Text {
                  visible: root.runtimeConfig.showWorkspace
                  anchors {
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                    margins: Style.spacing.md
                  }
                  text: windowCard.title
                  textFormat: Text.PlainText
                  color: windowCard.selected ? Color.menu.selectedText : Color.menu.text
                  font.family: Style.font.menuFamily
                  font.pixelSize: Style.font.body
                  font.bold: windowCard.selected
                  horizontalAlignment: Text.AlignHCenter
                  elide: Text.ElideRight
                  maximumLineCount: 1
                }
              }

              Rectangle {
                id: specialBadge
                visible: windowCard.workspaceMode
                  && windowCard.specialWorkspace
                  && root.runtimeConfig.showSpecialWorkspaceBadge
                anchors {
                  top: parent.top
                  right: parent.right
                  topMargin: Style.spacing.sm
                  rightMargin: Style.spacing.sm
                }
                width: specialBadgeLabel.implicitWidth + Style.spacing.sm * 2
                height: specialBadgeLabel.implicitHeight + Style.space(4)
                radius: height / 2
                color: Color.accent
                z: 2

                Text {
                  id: specialBadgeLabel
                  anchors.centerIn: parent
                  text: "special"
                  color: Color.menu.background
                  font.family: Style.font.menuFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }

              // Client mode: the window's preview above its title, or a centred
              // icon and title while there is no preview.
              PreviewSlot {
                id: clientPreview
                visible: !windowCard.workspaceMode
                anchors {
                  top: parent.top
                  left: parent.left
                  right: parent.right
                  bottom: clientPreviewTitle.top
                  margins: Style.spacing.md
                  bottomMargin: Style.spacing.sm
                }
                view: windowCard.workspaceMode ? null : root.previewFor(windowCard.address, root.previewRevision)
                pool: previewPool
                masked: !windowCard.workspaceMode && root.isMasked(windowCard.address)
                maskedAspect: windowCard.windowAspect
                badgeSource: windowCard.iconSource
                badgeSize: Style.space(66)
              }

              Text {
                id: clientPreviewTitle
                visible: !windowCard.workspaceMode && clientPreview.showing
                anchors {
                  left: parent.left
                  right: parent.right
                  bottom: parent.bottom
                  margins: Style.spacing.md
                }
                text: windowCard.title
                textFormat: Text.PlainText
                color: windowCard.selected ? Color.menu.selectedText : Color.menu.text
                font.family: Style.font.menuFamily
                font.pixelSize: Style.font.body
                font.bold: windowCard.selected
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                maximumLineCount: 1
              }

              Column {
                visible: !windowCard.workspaceMode && !clientPreview.showing
                anchors {
                  left: parent.left
                  right: parent.right
                  verticalCenter: parent.verticalCenter
                  leftMargin: Style.spacing.md
                  rightMargin: Style.spacing.md
                }
                height: implicitHeight
                spacing: Style.spacing.sm

                Image {
                  anchors.horizontalCenter: parent.horizontalCenter
                  width: Math.round(Style.space(58) * root.cellScale)
                  height: width
                  source: windowCard.iconSource
                  sourceSize.width: width
                  sourceSize.height: height
                  fillMode: Image.PreserveAspectFit
                  asynchronous: true
                  smooth: true
                }

                Text {
                  width: parent.width
                  text: windowCard.title
                  textFormat: Text.PlainText
                  color: windowCard.selected ? Color.menu.selectedText : Color.menu.text
                  font.family: Style.font.menuFamily
                  font.pixelSize: Style.font.body
                  font.bold: windowCard.selected
                  horizontalAlignment: Text.AlignHCenter
                  elide: Text.ElideRight
                  maximumLineCount: 1
                }

              }

              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                onEntered: root.selectFromPointer(windowCard.index, windowCard, {
                  x: mouseX,
                  y: mouseY
                })
                onPositionChanged: function(mouse) {
                  root.selectFromPointer(windowCard.index, windowCard, mouse)
                }
                onClicked: function(mouse) {
                  root.select(windowCard.index)
                  if (mouse.button === Qt.MiddleButton)
                    root.closeSelected()
                  else
                    root.activateSelected()
                }
              }
            }
          }

          Column {
            anchors.centerIn: parent
            spacing: Style.spacing.sm
            visible: !root.loading && root.windowCount === 0

            Text {
              width: parent.width
              text: root.errorMessage ? "󰅚" : "󰖯"
              color: root.errorMessage ? Color.urgent : Color.menu.selectedText
              font.family: Style.font.family
              font.pixelSize: Style.font.displayLarge
              horizontalAlignment: Text.AlignHCenter
            }

            Text {
              text: root.errorMessage || (root.runtimeConfig.switchMode === "workspaces"
                ? "No matching workspaces"
                : "No matching windows")
              color: Color.menu.text
              opacity: 0.72
              font.family: Style.font.menuFamily
              font.pixelSize: Style.font.body
            }
          }
        }

        Item {
          width: parent.width
          height: root.footerHeight

          // Equal-width cells and bullet separators keep each hint distinct
          // while distributing them across the footer.
          RowLayout {
            anchors.fill: parent
            spacing: Style.spacing.sm

            Text {
              text: "h/j/k/l or 🞀/🞃/🞁/🞂  Navigate"
              color: Color.menu.text
              opacity: 0.52
              font.family: Style.font.menuFamily
              font.pixelSize: Style.font.caption
              horizontalAlignment: Text.AlignLeft
              Layout.fillWidth: true
              Layout.preferredWidth: 0
              Layout.minimumWidth: 0
              Layout.alignment: Qt.AlignVCenter
            }
            Text {
              visible: root.showingMinimized
              text: "Esc  Go back"
              color: Color.menu.text
              opacity: 0.52
              font.family: Style.font.menuFamily
              font.pixelSize: Style.font.caption
              horizontalAlignment: Text.AlignRight
              Layout.fillWidth: true
              Layout.preferredWidth: 0
              Layout.minimumWidth: 0
              Layout.alignment: Qt.AlignVCenter
            }
            Text {
              visible: !root.showingMinimized
              text: root.runtimeConfig.killKey.toUpperCase() + " / Del  Close"
              color: Color.menu.text
              opacity: 0.52
              font.family: Style.font.menuFamily
              font.pixelSize: Style.font.caption
              horizontalAlignment: Text.AlignRight
              Layout.fillWidth: true
              Layout.preferredWidth: 0
              Layout.minimumWidth: 0
              Layout.alignment: Qt.AlignVCenter
            }
          }
        }
      }
    }
  }
}
