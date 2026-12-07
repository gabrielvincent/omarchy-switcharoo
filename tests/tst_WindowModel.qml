import QtQuick
import QtTest
import "../WindowModel.js" as WindowModel

TestCase {
  name: "WindowModel"

  ListModel { id: syncModel }

  function modelKeys() {
    var keys = []
    for (var i = 0; i < syncModel.count; i++)
      keys.push(syncModel.get(i).key + "=" + syncModel.get(i).title)
    return keys.join(",")
  }

  function test_syncListModel() {
    syncModel.clear()
    WindowModel.syncListModel(syncModel, [
      { key: "a", title: "A" }, { key: "b", title: "B" }, { key: "c", title: "C" }
    ], "key")
    compare(modelKeys(), "a=A,b=B,c=C")

    // Reordering moves the existing rows instead of replacing them.
    var inserted = 0
    var removed = 0
    function countInserted() { inserted++ }
    function countRemoved() { removed++ }
    syncModel.rowsInserted.connect(countInserted)
    syncModel.rowsRemoved.connect(countRemoved)
    WindowModel.syncListModel(syncModel, [
      { key: "c", title: "C" }, { key: "a", title: "A2" }, { key: "b", title: "B" }
    ], "key")
    compare(modelKeys(), "c=C,a=A2,b=B")
    compare(inserted, 0)
    compare(removed, 0)

    // Entries that appear or vanish are inserted and removed around the rest.
    WindowModel.syncListModel(syncModel, [
      { key: "d", title: "D" }, { key: "b", title: "B" }, { key: "c", title: "C" }, { key: "e", title: "E" }
    ], "key")
    compare(modelKeys(), "d=D,b=B,c=C,e=E")
    compare(inserted, 2)
    compare(removed, 1)
    syncModel.rowsInserted.disconnect(countInserted)
    syncModel.rowsRemoved.disconnect(countRemoved)

    WindowModel.syncListModel(syncModel, [], "key")
    compare(syncModel.count, 0)
  }

  function test_fitCardScale() {
    compare(WindowModel.fitCardScale(1.5, [3, 4.7]), 1.5)
    compare(WindowModel.fitCardScale(2, [1.4, 3]), 1.4)
    compare(WindowModel.fitCardScale(2, [3, 1.2]), 1.2)
    // Too small a screen never shrinks cards below the icon-card size.
    compare(WindowModel.fitCardScale(2, [0.6, 3]), 1)
    // Unknown limits (the panel has no size yet) are ignored.
    compare(WindowModel.fitCardScale(1.5, [-0.2, 0, NaN]), 1.5)
    compare(WindowModel.fitCardScale("x", []), 1)
  }

  function test_viewKey() {
    var base = WindowModel.normalizedConfig({ switchMode: "workspaces", excludeWorkspaces: ["special:.*"] }, {})
    var reversed = WindowModel.normalizedConfig({ switchMode: "workspaces", excludeWorkspaces: ["special:.*"] }, { direction: "previous" })
    var clients = WindowModel.normalizedConfig({ excludeWorkspaces: ["special:.*"] }, {})
    compare(WindowModel.viewKey(base), WindowModel.viewKey(reversed))
    verify(WindowModel.viewKey(base) !== WindowModel.viewKey(clients))
  }

  function test_gridNavigation() {
    compare(WindowModel.nextGridIndex(0, "down", 5, 2, true), 2)
    compare(WindowModel.nextGridIndex(2, "down", 5, 2, true), 4)
    compare(WindowModel.nextGridIndex(4, "down", 5, 2, true), 4)
    compare(WindowModel.nextGridIndex(3, "down", 5, 2, true), 4)
    compare(WindowModel.nextGridIndex(0, "up", 5, 2, true), 4)
    compare(WindowModel.nextGridIndex(1, "up", 5, 2, true), 3)
    compare(WindowModel.nextGridIndex(4, "right", 5, 2, true), 0)
    compare(WindowModel.nextGridIndex(0, "left", 5, 2, true), 4)
  }

  function test_noWrapNavigation() {
    compare(WindowModel.nextGridIndex(4, "right", 5, 2, false), 4)
    compare(WindowModel.nextGridIndex(0, "left", 5, 2, false), 0)
    compare(WindowModel.nextGridIndex(0, "up", 5, 2, false), 0)
    compare(WindowModel.nextGridIndex(3, "down", 5, 2, false), 4)
  }

  function test_shellConfigEntry() {
    var config = WindowModel.parseShellConfig(JSON.stringify({
      version: 1,
      plugins: [
        { id: "other.plugin", switchMode: "clients" },
        { id: "io.github.gabrielvincent.switcharoo", switchMode: "workspaces" }
      ]
    }))

    compare(WindowModel.pluginEntry(config, "io.github.gabrielvincent.switcharoo").switchMode, "workspaces")
    compare(Object.keys(WindowModel.pluginEntry(config, "missing.plugin")).length, 0)
    compare(Object.keys(WindowModel.pluginEntry(null, "missing.plugin")).length, 0)
    compare(WindowModel.parseShellConfig(JSON.stringify({ plugins: [] })), null)
    compare(WindowModel.parseShellConfig("{ not json"), null)
    compare(WindowModel.parseShellConfig(""), null)
  }

  function test_configNormalization() {
    var config = WindowModel.normalizedConfig({
      maxItemsPerRow: 7,
      filterBy: ["currentMonitor", "same-class"],
      killKey: "x"
    }, {
      direction: "backward",
      commitOnModifierRelease: true
    })

    compare(config.itemsPerRow, 7)
    compare(config.filterBy[0], "current_monitor")
    compare(config.filterBy[1], "same_class")
    compare(config.killKey, "x")
    compare(config.direction, "previous")
    verify(config.commitOnModifierRelease)
    compare(config.excludeWorkspaces.length, 0)

    var defaults = WindowModel.normalizedConfig({}, {})
    verify(defaults.commitOnModifierRelease)
    compare(defaults.switchMode, "clients")
    compare(defaults.showWorkspace, false)
    verify(defaults.showSpecialWorkspaceBadge)
    compare(defaults.dimBackdrop, false)
    compare(defaults.itemsPerRow, 4)
    compare(defaults.maxVisibleRows, 3)
    compare(defaults.filterBy.length, 0)

    compare(WindowModel.normalizedConfig({ switchMode: "workspace" }, {}).switchMode, "workspaces")
    compare(WindowModel.normalizedConfig({}, {}).switchMode, "clients")
    compare(WindowModel.normalizedConfig({ excludeWorkspaces: ["scratchpad"] }, {}).excludeWorkspaces[0], "scratchpad")

    compare(WindowModel.normalizedConfig({}, {}).dimBackdrop, false)
    compare(WindowModel.normalizedConfig({ dimBackdrop: true }, {}).dimBackdrop, true)
    compare(WindowModel.normalizedConfig({}, {}).showWorkspace, false)
    compare(WindowModel.normalizedConfig({ showWorkspace: false }, {}).showWorkspace, false)
    compare(WindowModel.normalizedConfig({ showWorkspaceNumbers: false }, {}).showWorkspace, false)
    verify(WindowModel.normalizedConfig({ showSpecialWorkspaceBadge: true }, {}).showSpecialWorkspaceBadge)
    verify(!WindowModel.normalizedConfig({ showSpecialWorkspaceBadge: false }, {}).showSpecialWorkspaceBadge)

    verify(defaults.livePreviews)
    compare(defaults.maxLivePreviews, 24)
    verify(!WindowModel.normalizedConfig({ livePreviews: false }, {}).livePreviews)
    verify(!WindowModel.normalizedConfig({}, { live_previews: false }).livePreviews)
    compare(WindowModel.normalizedConfig({ maxLivePreviews: 8 }, {}).maxLivePreviews, 8)
    compare(WindowModel.normalizedConfig({ max_live_previews: "12" }, {}).maxLivePreviews, 12)
    compare(WindowModel.normalizedConfig({ maxLivePreviews: -3 }, {}).maxLivePreviews, 0)
    compare(WindowModel.normalizedConfig({ maxLivePreviews: "lots" }, {}).maxLivePreviews, 24)
    compare(defaults.previewCardScale, 1.5)
    compare(WindowModel.normalizedConfig({ previewCardScale: 2 }, {}).previewCardScale, 2)
    compare(WindowModel.normalizedConfig({}, { preview_card_scale: "1.25" }).previewCardScale, 1.25)
    compare(WindowModel.normalizedConfig({ previewCardScale: 0.5 }, {}).previewCardScale, 1)
    compare(WindowModel.normalizedConfig({ previewCardScale: 9 }, {}).previewCardScale, 4)
    compare(WindowModel.normalizedConfig({ previewCardScale: "big" }, {}).previewCardScale, 1.5)
    compare(defaults.previewMemoryLimit, 512)
    compare(WindowModel.normalizedConfig({ previewMemoryLimit: 256 }, {}).previewMemoryLimit, 256)
    compare(WindowModel.normalizedConfig({}, { preview_memory_limit: "1024" }).previewMemoryLimit, 1024)
    compare(WindowModel.normalizedConfig({ previewMemoryLimit: 0 }, {}).previewMemoryLimit, 16)
    compare(WindowModel.normalizedConfig({ previewMemoryLimit: 99999 }, {}).previewMemoryLimit, 16384)
    compare(WindowModel.normalizedConfig({ previewMemoryLimit: "lots" }, {}).previewMemoryLimit, 512)
  }

  function test_terminalCommandParsing() {
    compare(WindowModel.terminalCommandFromExec("xdg-terminal-exec --app-id=TUI.tile -e lazydocker"), "lazydocker")
    compare(WindowModel.terminalCommandFromExec("omarchy-launch-webapp https://example.com"), "")
    compare(WindowModel.terminalCommandFromExec("xdg-terminal-exec -e /usr/bin/lazysql"), "lazysql")
    compare(WindowModel.terminalCommandFromCmdline("foot\x00--app-id=TUI.tile\x00-e\x00k9s\x00"), "k9s")
    compare(WindowModel.terminalCommandFromCmdline("foot\x00--app-id=TUI.tile\x00"), "")
  }

  function test_specialWorkspaceDetection() {
    verify(WindowModel.isSpecialWorkspace({ id: -98, name: "special:scratchpad" }))
    verify(WindowModel.isSpecialWorkspace({ id: 3, name: "special:magic" }))
    verify(WindowModel.isSpecialWorkspace({ id: -1, name: "scratchpad" }))
    verify(!WindowModel.isSpecialWorkspace({ id: 3, name: "3" }))
  }

  function test_workspaceLayout() {
    var clients = [
      { address: "0x1", mapped: true, workspace: { id: 1 }, at: [100, 100], size: [900, 500], class: "firefox", title: "Mozilla Firefox", pid: 10 },
      { address: "0x2", mapped: true, workspace: { id: 1 }, at: [1000, 100], size: [900, 500], class: "foot", pid: 20 },
      { address: "0x3", mapped: true, workspace: { id: 2 }, at: [0, 0], size: [100, 100], class: "x", pid: 30 },
      { address: "0x4", mapped: false, workspace: { id: 1 }, at: [0, 0], size: [100, 100], class: "y", pid: 40 }
    ]
    var monitors = [{ id: 7, x: 100, y: 100, width: 1800, height: 1000 }]

    var layout = WindowModel.workspaceLayout(clients, monitors, 1, 7)
    compare(layout.length, 2)
    compare(layout[0].x, 0)
    compare(layout[0].y, 0)
    compare(layout[0].w, 0.5)
    compare(layout[0].h, 0.5)
    compare(layout[0].appClass, "firefox")
    compare(layout[0].title, "Mozilla Firefox")
    compare(layout[0].pid, 10)
    compare(layout[1].x, 0.5)
    compare(layout[1].y, 0)
    compare(layout[1].appClass, "foot")
    compare(layout[1].pid, 20)
    compare(layout[0].address, "0x1")
    compare(layout[1].address, "0x2")

    compare(WindowModel.workspaceLayout(clients, [], 1, 7).length, 0)

    // Client geometry is in layout coordinates: a scaled monitor covers fewer
    // of them than its mode has pixels, and a rotated one swaps its sides.
    var scaled = WindowModel.workspaceLayout(clients, [{ id: 7, x: 100, y: 100, width: 3600, height: 2000, scale: 2 }], 1, 7)
    compare(scaled[0].w, 0.5)
    compare(scaled[1].x, 0.5)
    var rotated = WindowModel.workspaceLayout([
      { address: "0x5", mapped: true, workspace: { id: 1 }, at: [0, 500], size: [1000, 1000] }
    ], [{ id: 7, x: 0, y: 0, width: 2000, height: 1000, scale: 1, transform: 1 }], 1, 7)
    compare(rotated[0].y, 0.25)
    compare(rotated[0].w, 1)
    compare(rotated[0].h, 0.5)
  }

  function test_monitorAspect() {
    var monitors = [
      { id: 1, width: 3840, height: 2160, scale: 1.5, transform: 0 },
      { id: 2, width: 1920, height: 1200, scale: 1, transform: 3 },
      { id: 3, width: 0, height: 0 }
    ]
    compare(WindowModel.monitorAspect(monitors, 1), 3840 / 2160)
    compare(WindowModel.monitorAspect(monitors, 2), 1200 / 1920)
    compare(WindowModel.monitorAspect(monitors, 3), 0)
    compare(WindowModel.monitorAspect(monitors, 9), 0)
  }

  function test_fitAspect() {
    var wide = WindowModel.fitAspect(200, 100, 16 / 9)
    compare(wide.width, 100 * 16 / 9)
    compare(wide.height, 100)
    var tall = WindowModel.fitAspect(160, 120, 16 / 9)
    compare(tall.width, 160)
    compare(tall.height, 90)
    var unknown = WindowModel.fitAspect(160, 120, 0)
    compare(unknown.width, 160)
    compare(unknown.height, 120)
  }

  function test_previewKey() {
    compare(WindowModel.previewKey("0x55A325a9b720"), "55a325a9b720")
    compare(WindowModel.previewKey("55a325a9b720"), "55a325a9b720")
    compare(WindowModel.previewKey(""), "")
    compare(WindowModel.previewKey(undefined), "")
  }

  function test_previewCosts() {
    var clients = [
      { address: "0xA", size: [1920, 1080], monitor: 0 },
      { address: "0xb", size: [1280, 720], monitor: 1 },
      { address: "0xc", size: [100.5, 50], monitor: 7 },
      { address: "0xd", size: [800, 600], monitor: 0 },
      { address: "0xe", monitor: 0 },
      null
    ]
    var selection = { a: true, b: true, c: true, e: true }
    var monitors = [{ id: 0, scale: 1 }, { id: 1, scale: 1.5 }, { id: 2, scale: "x" }]
    var costs = WindowModel.previewCosts(clients, selection, monitors)
    compare(Object.keys(costs).sort().join(","), "a,b,c,e")
    compare(costs.a, 1920 * 1080 * 8)
    compare(costs.b, 1920 * 1080 * 8)
    // Unknown monitor: the largest scale in use.
    compare(costs.c, 151 * 75 * 8)
    compare(costs.e, 8)
    compare(WindowModel.previewCosts(clients, { a: true }, null).a, 1920 * 1080 * 8)
    // Lists that are not arrays are read by their length.
    compare(WindowModel.previewCosts(clients, { a: true }, { length: 1, 0: { id: 0, scale: 2 } }).a, 3840 * 2160 * 8)
    compare(WindowModel.previewCosts(clients, { a: true }, { length: "x" }).a, 1920 * 1080 * 8)
    compare(Object.keys(WindowModel.previewCosts(null, selection, monitors)).length, 0)
  }

  function test_previewGrants() {
    var costs = { a: 40, b: 40, c: 40, d: 10, e: 0 }
    compare(Object.keys(WindowModel.previewGrants(["a", "b", "c", "d"], costs, 200)).join(","), "a,b,c,d")
    // In order of priority; a window that does not fit is passed over.
    compare(Object.keys(WindowModel.previewGrants(["a", "b", "c", "d"], costs, 90)).join(","), "a,b,d")
    compare(Object.keys(WindowModel.previewGrants(["c", "a", "c", "b"], costs, 80)).join(","), "c,a")
    compare(Object.keys(WindowModel.previewGrants(["a"], costs, 39)).length, 0)
    // Windows without a known cost are left out.
    compare(Object.keys(WindowModel.previewGrants(["x", "e", "", "d"], costs, 200)).join(","), "d")
    compare(Object.keys(WindowModel.previewGrants(["a"], costs, 0)).length, 0)
    compare(Object.keys(WindowModel.previewGrants(null, costs, 100)).length, 0)
    compare(Object.keys(WindowModel.previewGrants(["a"], null, 100)).length, 0)
  }

  function test_cardRange() {
    var first = WindowModel.cardRange(30, 4, 0, 2)
    compare(first.first, 0)
    compare(first.end, 12)
    var scrolled = WindowModel.cardRange(30, 4, 6, 8)
    compare(scrolled.first, 24)
    compare(scrolled.end, 30)
    var few = WindowModel.cardRange(3, 4, 0, 2)
    compare(few.first, 0)
    compare(few.end, 3)
    var past = WindowModel.cardRange(3, 4, 5, 2)
    compare(past.first, 3)
    compare(past.end, 3)
    var odd = WindowModel.cardRange(10, 0, -2, "x")
    compare(odd.first, 0)
    compare(odd.end, 1)
  }

  function test_protectionQuery() {
    var query = WindowModel.protectionQuery({ "b2": true, "a1": true, "c3": false, "not hex": true })
    compare(query.keys.join(","), "a1,b2")
    compare(query.request,
      "getprop address:0xa1 no_screen_share ; getprop address:0xb2 no_screen_share")
    compare(WindowModel.protectionQuery({}).keys.length, 0)
    compare(WindowModel.protectionQuery(undefined).request, "")
  }

  function test_protectedWindows() {
    // What `hyprctl -j --batch` prints: an answer per window, blank lines
    // in between, plain text for a window that is gone.
    var output = '{"no_screen_share": false}\n\n\n{"no_screen_share": true}\n\n\nwindow not found\n'
    var found = WindowModel.protectedWindows(["a1", "b2", "c3"], output)
    compare(Object.keys(found).join(","), "b2")

    var single = WindowModel.protectedWindows(["a1"], '{"no_screen_share": true}\n')
    compare(single.a1, true)

    // A Hyprland without the property protects nothing.
    compare(Object.keys(WindowModel.protectedWindows(["a1"], "prop not found\n")).length, 0)
    compare(Object.keys(WindowModel.protectedWindows([], "")).length, 0)

    // Answers that do not match the windows asked about are not used.
    compare(WindowModel.protectedWindows(["a1", "b2"], '{"no_screen_share": true}\n'), null)
    compare(WindowModel.protectedWindows(["a1"], ""), null)
  }

  function test_windowAspect() {
    compare(WindowModel.windowAspect([1920, 1080]), 1920 / 1080)
    compare(WindowModel.windowAspect([0, 1080]), 0)
    compare(WindowModel.windowAspect(undefined), 0)
    compare(WindowModel.windowAspect(["a", 4]), 0)
  }

  function test_maskIconRect() {
    // Centred where the badge leaves the middle free.
    var roomy = WindowModel.maskIconRect(400, 200, 60)
    compare(roomy.size, 100)
    compare(roomy.x, 150)
    compare(roomy.y, 50)

    var bare = WindowModel.maskIconRect(100, 100, 0)
    compare(bare.size, 50)
    compare(bare.x, 25)
    compare(bare.y, 25)

    // Beside the badge on a wide tile, above it on a tall one.
    var wide = WindowModel.maskIconRect(120, 60, 50)
    verify(wide.size > 0)
    verify(wide.x + wide.size <= 120 - 50)
    var tall = WindowModel.maskIconRect(60, 120, 50)
    verify(tall.size > 0)
    verify(tall.y + tall.size <= 120 - 50)

    // No room left next to the badge.
    compare(WindowModel.maskIconRect(40, 40, 38).size, 0)
    compare(WindowModel.maskIconRect(0, 0, 0).size, 0)
  }

  function test_previewSelection() {
    var config = WindowModel.normalizedConfig({ maxLivePreviews: 4 }, {})
    var shown = { "DP-1": "special:scratchpad" }
    var clients = [
      { address: "0x1", mapped: true, workspace: { id: 1, name: "1" } },
      { address: "0xA", mapped: true, workspace: { id: 2, name: "2" } },
      { address: "0x1", mapped: true, workspace: { id: 1, name: "1" } },
      { address: "", mapped: true, workspace: { id: 1, name: "1" } },
      { address: "0x3", mapped: false, workspace: { id: 1, name: "1" } },
      // Parked on a hidden special workspace: no preview, and not counted.
      { address: "0x4", mapped: true, workspace: { id: -99, name: "special:switcharoo_minimized" } },
      { address: "0x5", mapped: true, workspace: { id: -98, name: "special:scratchpad" } },
      // Behind a fullscreen window.
      { address: "0x6", mapped: true, workspace: { id: 7, name: "7" }, fullscreen: 2 },
      { address: "0x7", mapped: true, workspace: { id: 7, name: "7" }, fullscreen: 0 }
    ]
    var selection = WindowModel.previewSelection(clients, config, shown)
    compare(Object.keys(selection).sort().join(","), "1,5,6,a")
    // Hidden special workspaces do not count towards the cap.
    compare(Object.keys(WindowModel.previewSelection(clients, config, {})).sort().join(","), "1,6,a")
    // One window over the cap: no window gets a preview rather than a few.
    var tight = WindowModel.normalizedConfig({ maxLivePreviews: 3 }, {})
    compare(Object.keys(WindowModel.previewSelection(clients, tight, {})).length, 3)
    compare(Object.keys(WindowModel.previewSelection(clients, tight, shown)).length, 0)

    var off = WindowModel.normalizedConfig({ livePreviews: false }, {})
    compare(Object.keys(WindowModel.previewSelection(clients, off, shown)).length, 0)
    var none = WindowModel.normalizedConfig({ maxLivePreviews: 0 }, {})
    compare(Object.keys(WindowModel.previewSelection(clients, none, shown)).length, 0)

    verify(WindowModel.sameKeys({ a: true, b: true }, { b: true, a: true }))
    verify(!WindowModel.sameKeys({ a: true }, { a: true, b: true }))
    verify(WindowModel.sameKeys({}, {}))
  }

  function test_captureRetry() {
    // A view keeps retrying while it should have a frame and has none.
    verify(WindowModel.captureNeedsRetry(true, true, false))
    verify(!WindowModel.captureNeedsRetry(true, true, true))
    verify(!WindowModel.captureNeedsRetry(false, true, false))
    verify(!WindowModel.captureNeedsRetry(true, false, false))

    compare(WindowModel.captureRetryDelay(0, false), 300)
    compare(WindowModel.captureRetryDelay(1, false), 600)
    compare(WindowModel.captureRetryDelay(3, false), 2400)
    compare(WindowModel.captureRetryDelay(4, false), 4800)
    compare(WindowModel.captureRetryDelay(5, false), 5000)
    compare(WindowModel.captureRetryDelay(1000, false), 5000)
    compare(WindowModel.captureRetryDelay(0, true), 300)
    compare(WindowModel.captureRetryDelay(9, true), 600)
    compare(WindowModel.captureRetryDelay(undefined, false), 300)

    // The wait counts from the session's start: a young session gets the
    // rest of its time, an old one whose frame was dropped is retried now.
    compare(WindowModel.captureRetryWait(10000, 0, false, 10100), 200)
    compare(WindowModel.captureRetryWait(10000, 0, false, 10300), 0)
    compare(WindowModel.captureRetryWait(10000, 0, false, 50000), 0)
    compare(WindowModel.captureRetryWait(10000, 2, false, 10000), 1200)
    // Opening resets the attempts: a backed-off session that is young keeps
    // its first-frame time, it is not cut short.
    compare(WindowModel.captureRetryWait(10000, 0, true, 10050), 250)
    compare(WindowModel.captureRetryWait(0, 0, false, 10000), 0)
  }

  function test_hiddenByFullscreen() {
    var hidden = WindowModel.hiddenByFullscreen([
      { address: "0x1", mapped: true, workspace: { id: 1 }, fullscreen: 2 },
      { address: "0x2", mapped: true, workspace: { id: 1 }, fullscreen: 0 },
      { address: "0x3", mapped: true, workspace: { id: 1 }, fullscreen: 0, pinned: true },
      { address: "0x4", mapped: true, workspace: { id: 2 }, fullscreen: 0 },
      { address: "0x5", mapped: true, workspace: { id: 3 }, fullscreen: 1 },
      { address: "0x6", mapped: true, workspace: { id: 3 }, fullscreen: 0 },
      { address: "0x7", mapped: true, workspace: { id: 3 }, fullscreen: 0, allowedOverFullscreen: true }
    ])
    compare(Object.keys(hidden).sort().join(","), "2,6")
  }

  function test_specialWorkspacePreviews() {
    // As `hyprctl -j monitors` reports them on Hyprland 0.57.
    var shown = WindowModel.shownSpecialWorkspaces([
      { id: 0, name: "DP-1", specialWorkspace: { address: "special:scratchpad", type: "special", name: "special:scratchpad" } },
      { id: 1, name: "HDMI-A-1", specialWorkspace: { address: "", type: "", name: "" } }
    ])
    compare(JSON.stringify(shown), JSON.stringify({ "DP-1": "special:scratchpad" }))

    verify(WindowModel.isPreviewableWorkspace("3", shown))
    verify(WindowModel.isPreviewableWorkspace("special:scratchpad", shown))
    verify(!WindowModel.isPreviewableWorkspace("special:switcharoo_minimized", shown))
    verify(!WindowModel.isPreviewableWorkspace("", shown))

    // activespecial>>WORKSPACE,MONITOR, with an empty workspace on close.
    var opened = WindowModel.withActiveSpecial(shown, "special:notes, todo,HDMI-A-1")
    compare(opened["HDMI-A-1"], "special:notes, todo")
    compare(opened["DP-1"], "special:scratchpad")
    compare(shown["HDMI-A-1"], undefined)
    var closed = WindowModel.withActiveSpecial(opened, ",DP-1")
    compare(closed["DP-1"], undefined)
    verify(!WindowModel.isPreviewableWorkspace("special:scratchpad", closed))
    verify(WindowModel.isPreviewableWorkspace("special:notes, todo", closed))
  }

  function test_workspaceFilterAndOrdering() {
    var workspaces = [
      { id: 4, name: "4", monitorID: 1, windows: 2 },
      { id: 2, name: "2", monitorID: 1, windows: 1 },
      { id: 3, name: "3", monitorID: 2, windows: 1 },
      { id: -98, name: "special:scratchpad", monitorID: 1, windows: 1 },
      { id: 5, name: "5", monitorID: 1, windows: 0 },
      { id: 1, name: "1", monitorID: 1, windows: 1 }
    ]
    var clients = [
      { address: "0x1", mapped: true, workspace: { id: 2 }, focusHistoryID: 0 },
      { address: "0x2", mapped: true, workspace: { id: 4 }, focusHistoryID: 1 },
      { address: "0x3", mapped: true, workspace: { id: 1 }, focusHistoryID: 2 },
      { address: "0x4", mapped: true, workspace: { id: 3 }, focusHistoryID: 3 }
    ]

    var currentMonitor = WindowModel.normalizedConfig({
      switchMode: "workspaces",
      filterBy: ["current_monitor"]
    }, {})
    var filtered = WindowModel.filteredWorkspaces(workspaces, currentMonitor, 2, clients)
    compare(filtered.length, 3)
    compare(filtered[0].id, 2)
    compare(filtered[1].id, 4)
    compare(filtered[2].id, 1)

    // After focusing a client on workspace 4, workspace 4 becomes most recent.
    var refocused = clients.map(function(client) {
      var copy = {}
      for (var key in client) copy[key] = client[key]
      if (copy.workspace.id === 4) copy.focusHistoryID = 0
      else if (copy.workspace.id === 2) copy.focusHistoryID = 1
      else copy.focusHistoryID = copy.focusHistoryID + 1
      return copy
    })
    var reordered = WindowModel.filteredWorkspaces(workspaces, currentMonitor, 4, refocused)
    compare(reordered[0].id, 4)
    compare(reordered[1].id, 2)
    compare(reordered[2].id, 1)

    var all = WindowModel.filteredWorkspaces(
      workspaces,
      WindowModel.normalizedConfig({ switchMode: "workspaces", filterBy: [] }, {}),
      2,
      clients)
    compare(all.length, 4)
    compare(all[0].id, 2)
    compare(all[1].id, 4)
    compare(all[2].id, 1)
    compare(all[3].id, 3)
  }

  function test_excludedWorkspaces() {
    var config = WindowModel.normalizedConfig({
      excludeWorkspaces: ["special:.*", "scratchpad"]
    }, {})
    var clients = [
      { address: "0x1", mapped: true, workspace: { id: 1, name: "1" }, focusHistoryID: 0 },
      { address: "0x2", mapped: true, workspace: { id: -98, name: "special:scratchpad" }, focusHistoryID: 1 },
      { address: "0x3", mapped: true, workspace: { id: 9, name: "scratchpad" }, focusHistoryID: 2 }
    ]

    var filteredClients = WindowModel.filteredClients(clients, config)
    compare(filteredClients.length, 1)
    compare(filteredClients[0].address, "0x1")

    var workspaces = [
      { id: 1, name: "1", monitorID: 1, windows: 1 },
      { id: -98, name: "special:scratchpad", monitorID: 1, windows: 1 },
      { id: 9, name: "scratchpad", monitorID: 1, windows: 1 }
    ]
    var filteredWorkspaces = WindowModel.filteredWorkspaces(workspaces, config, 1, clients)
    compare(filteredWorkspaces.length, 1)
    compare(filteredWorkspaces[0].id, 1)
  }

  function test_emptyWorkspacesExcluded() {
    var workspaces = [
      { id: 1, name: "1", monitorID: 1, windows: 1 },
      { id: 2, name: "2", monitorID: 1, windows: 0 },
      { id: 3, name: "3", monitorID: 1, windows: 0 }
    ]
    var config = WindowModel.normalizedConfig({ switchMode: "workspaces", filterBy: [] }, {})

    var occupied = [
      { address: "0x1", mapped: true, workspace: { id: 1 }, focusHistoryID: 0 }
    ]
    var filtered = WindowModel.filteredWorkspaces(workspaces, config, 1, occupied)
    compare(filtered.length, 1)
    compare(filtered[0].id, 1)

    // A workspace whose only client is unmapped counts as empty.
    var onlyUnmapped = [
      { address: "0x2", mapped: false, workspace: { id: 1 }, focusHistoryID: 0 }
    ]
    compare(WindowModel.filteredWorkspaces(workspaces, config, 1, onlyUnmapped).length, 0)

    // No clients at all: nothing to show.
    compare(WindowModel.filteredWorkspaces(workspaces, config, 1, []).length, 0)
  }

  function test_filterAndMruSort() {
    var clients = [
      { address: "0x3", mapped: true, monitor: 1, class: "B", workspace: { id: 2 }, focusHistoryID: 2 },
      { address: "0x1", mapped: true, monitor: 1, class: "A", workspace: { id: 1 }, focusHistoryID: 0 },
      { address: "0x2", mapped: true, monitor: 1, class: "B", workspace: { id: 1 }, focusHistoryID: 1 },
      { address: "0x4", mapped: true, monitor: 2, class: "A", workspace: { id: 1 }, focusHistoryID: 3 }
    ]

    var monitorConfig = WindowModel.normalizedConfig({ filterBy: ["current_monitor"] }, {})
    var monitorResult = WindowModel.filteredClients(clients, monitorConfig)
    compare(monitorResult.length, 3)
    compare(monitorResult[0].address, "0x1")
    compare(monitorResult[1].address, "0x2")
    compare(monitorResult[2].address, "0x3")

    var workspaceConfig = WindowModel.normalizedConfig({ filterBy: ["current_workspace"] }, {})
    var workspaceResult = WindowModel.filteredClients(clients, workspaceConfig)
    compare(workspaceResult.length, 3)
    compare(workspaceResult[2].address, "0x4")

    var classConfig = WindowModel.normalizedConfig({ filterBy: ["same_class"] }, {})
    var classResult = WindowModel.filteredClients(clients, classConfig)
    compare(classResult.length, 2)
    compare(classResult[1].address, "0x4")
  }

  function test_resolveKill() {
    var kill = { addresses: ["0x1", "0x2"], popups: [], deadline: 1000 }

    // Every window exited: the close succeeded.
    compare(WindowModel.resolveKill(kill, [
      { address: "0x9", mapped: true, pid: 9 }
    ], 0).state, "closed")

    // A window is still alive but may still be shutting down.
    var survivor = [{ address: "0x2", mapped: true, pid: 20, focusHistoryID: 3 }]
    compare(WindowModel.resolveKill(kill, survivor, 500).state, "pending")

    // Past the deadline the surviving window is treated as refusing.
    var timedOut = WindowModel.resolveKill(kill, survivor, 1000)
    compare(timedOut.state, "refused")
    compare(timedOut.window.address, "0x2")
    compare(timedOut.popup, null)

    // A dialog from the surviving window's process means an immediate refusal.
    var withDialog = { addresses: ["0x1", "0x2"], popups: ["0x7", "0x8"], deadline: 1000 }
    var dialogResult = WindowModel.resolveKill(withDialog, [
      { address: "0x1", mapped: true, pid: 10, focusHistoryID: 1 },
      { address: "0x2", mapped: true, pid: 20, focusHistoryID: 2 },
      { address: "0x7", mapped: true, pid: 99 },
      { address: "0x8", mapped: true, pid: 20 }
    ], 0)
    compare(dialogResult.state, "refused")
    compare(dialogResult.window.address, "0x2")
    compare(dialogResult.popup.address, "0x8")

    // Windows opened by unrelated processes are not dialogs.
    compare(WindowModel.resolveKill(withDialog, [
      { address: "0x1", mapped: true, pid: 10 },
      { address: "0x7", mapped: true, pid: 99 }
    ], 0).state, "pending")

    // Watching a refused window for a dialog that shows up after the deadline.
    var watch = { addresses: ["0x2"], popups: ["0x5"], deadline: 6000 }
    compare(WindowModel.resolveKill(watch, survivor, 2000).state, "pending")
    var late = WindowModel.resolveKill(watch, survivor.concat([
      { address: "0x5", mapped: true, pid: 20, workspace: { id: 2, name: "2" } }
    ]), 2000)
    compare(late.popup.address, "0x5")
    compare(late.window.address, "0x2")
    compare(WindowModel.resolveKill(watch, survivor, 6000).popup, null)
    compare(WindowModel.resolveKill(watch, [], 2000).state, "closed")
  }
}
