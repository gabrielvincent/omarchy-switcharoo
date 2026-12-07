function clampInteger(value, fallback, minimum, maximum) {
    var parsed = Math.floor(Number(value));
    if (!isFinite(parsed)) parsed = fallback;
    return Math.max(minimum, Math.min(maximum, parsed));
}

function clampNumber(value, fallback, minimum, maximum) {
    var parsed = Number(value);
    if (value === null || value === "" || !isFinite(parsed)) parsed = fallback;
    return Math.max(minimum, Math.min(maximum, parsed));
}

function normalizeFilterName(value) {
    return String(value || "")
        .replace(/-/g, "_")
        .replace(/([a-z])([A-Z])/g, "$1_$2")
        .toLowerCase();
}

function normalizeWorkspacePatterns(value) {
    if (!Array.isArray(value))
        value = value === undefined || value === null ? [] : [value];

    var patterns = [];
    for (var i = 0; i < value.length; i++) {
        var pattern = String(value[i] || "");
        if (pattern.length > 0) patterns.push(pattern);
    }
    return patterns;
}

// Mirrors the shell's own acceptance rule: anything other than a version 1
// object is ignored, just as the shell falls back to its defaults.
function parseShellConfig(text) {
    if (!text || !String(text).trim()) return null;
    try {
        var parsed = JSON.parse(text);
        return parsed && typeof parsed === "object" && !Array.isArray(parsed)
            && parsed.version === 1 ? parsed : null;
    } catch (error) {
        return null;
    }
}

function pluginEntry(config, id) {
    var plugins = config && Array.isArray(config.plugins) ? config.plugins : [];
    for (var i = 0; i < plugins.length; i++) {
        if (plugins[i] && String(plugins[i].id || "") === id) return plugins[i];
    }
    return {};
}

function normalizedConfig(entry, payload) {
    var stored = entry && typeof entry === "object" ? entry : {};
    var request = payload && typeof payload === "object" ? payload : {};

    function pick(key, alias, fallback) {
        if (request[key] !== undefined) return request[key];
        if (alias && request[alias] !== undefined) return request[alias];
        if (stored[key] !== undefined) return stored[key];
        if (alias && stored[alias] !== undefined) return stored[alias];
        return fallback;
    }

    var filters = pick("filterBy", "filter_by", []);
    if (!Array.isArray(filters)) filters = [filters];
    filters = filters.map(normalizeFilterName);

    var killKey = String(pick("killKey", "kill_key", "q") || "q");

    var direction = String(
        pick("direction", "initialDirection", "next") || "next",
    ).toLowerCase();
    if (["previous", "prev", "backward", "left"].indexOf(direction) !== -1)
        direction = "previous";
    else direction = "next";

    var switchMode = String(
        pick("switchMode", "switch_mode", "clients") || "clients",
    ).toLowerCase();
    switchMode =
        switchMode === "workspace" || switchMode === "workspaces"
            ? "workspaces"
            : "clients";

    var excludeWorkspaces = normalizeWorkspacePatterns(
        pick("excludeWorkspaces", "exclude_workspaces", []),
    );

    return {
        switchMode: switchMode,
        excludeWorkspaces: excludeWorkspaces,
        itemsPerRow: clampInteger(
            pick("itemsPerRow", "maxItemsPerRow", 4),
            4,
            1,
            12,
        ),
        maxVisibleRows: clampInteger(
            pick("maxVisibleRows", "maxRows", 3),
            3,
            1,
            10,
        ),
        filterBy: filters,
        killKey: killKey.charAt(0).toLowerCase(),
        direction: direction,
        commitOnModifierRelease:
            pick(
                "commitOnModifierRelease",
                "activateOnModifierRelease",
                true,
            ) === true,
        showWorkspace:
            pick("showWorkspace", "showWorkspaceNumbers", false) !== false,
        showSpecialWorkspaceBadge:
            pick("showSpecialWorkspaceBadge", "show_special_workspace_badge", true) !== false,
        dimBackdrop: pick("dimBackdrop", "dim_backdrop", false) === true,
        wrapNavigation: pick("wrapNavigation", "wrap", true) !== false,
        livePreviews: pick("livePreviews", "live_previews", true) !== false,
        maxLivePreviews: clampInteger(
            pick("maxLivePreviews", "max_live_previews", 24),
            24,
            0,
            256,
        ),
        previewCardScale: clampNumber(
            pick("previewCardScale", "preview_card_scale", 1.5),
            1.5,
            1,
            4,
        ),
        previewMemoryLimit: clampInteger(
            pick("previewMemoryLimit", "preview_memory_limit", 512),
            512,
            16,
            16384,
        ),
    };
}

function hasFilter(config, name) {
    var filters =
        config && Array.isArray(config.filterBy) ? config.filterBy : [];
    return filters.indexOf(normalizeFilterName(name)) !== -1;
}

function focusRank(client) {
    var rank = Number(client && client.focusHistoryID);
    return isFinite(rank) && rank >= 0 ? rank : 2147483647;
}

function workspaceName(workspace) {
    if (!workspace || typeof workspace !== "object") return "";
    var name = String(workspace.name || "");
    return name || String(workspace.id || "");
}

function isSpecialWorkspace(workspace) {
    if (!workspace || typeof workspace !== "object") return false;

    var name = String(workspace.name || "").toLowerCase();
    return name.indexOf("special:") === 0 || Number(workspace.id) < 0;
}

function isExcludedWorkspace(workspace, config) {
    var patterns =
        config && Array.isArray(config.excludeWorkspaces)
            ? config.excludeWorkspaces
            : [];
    var name = workspaceName(workspace);
    var normalizedName = name.toLowerCase();
    // Switcharoo's parking workspaces are implementation details and should
    // never leak into the normal client/workspace list. Minimized view uses a
    // separate path and intentionally bypasses this filter.
    if (normalizedName === "special:switcharoo_minimized"
        || normalizedName.indexOf("special:switcharoo_minimized_workspace_") === 0)
        return true;

    for (var i = 0; i < patterns.length; i++) {
        try {
            if (new RegExp(patterns[i]).test(name)) return true;
        } catch (error) {
            // Ignore invalid user patterns rather than breaking the switcher.
        }
    }
    return false;
}

function filteredClients(snapshot, config) {
    var source = Array.isArray(snapshot) ? snapshot : [];
    var active = null;

    for (var i = 0; i < source.length; i++) {
        if (focusRank(source[i]) === 0) {
            active = source[i];
            break;
        }
    }

    var out = [];
    for (var j = 0; j < source.length; j++) {
        var client = source[j];
        if (!client || client.mapped === false) continue;

        var address = String(client.address || "");
        if (!/^0x[0-9a-f]+$/i.test(address)) continue;
        if (isExcludedWorkspace(client.workspace, config)) continue;

        if (
            active &&
            hasFilter(config, "current_monitor") &&
            Number(client.monitor) !== Number(active.monitor)
        )
            continue;
        if (active && hasFilter(config, "current_workspace")) {
            var workspaceId = client.workspace
                ? Number(client.workspace.id)
                : NaN;
            var activeWorkspaceId = active.workspace
                ? Number(active.workspace.id)
                : NaN;
            if (workspaceId !== activeWorkspaceId) continue;
        }
        if (
            active &&
            hasFilter(config, "same_class") &&
            String(client.class || "").toLowerCase() !==
                String(active.class || "").toLowerCase()
        )
            continue;

        out.push(client);
    }

    out.sort(function (left, right) {
        var rankDifference = focusRank(left) - focusRank(right);
        if (rankDifference !== 0) return rankDifference;
        return String(left.address || "").localeCompare(
            String(right.address || ""),
        );
    });
    return out;
}

function filteredWorkspaces(snapshot, config, activeWorkspaceId, clients) {
    var source = Array.isArray(snapshot) ? snapshot : [];
    var clientSource = Array.isArray(clients) ? clients : [];
    var activeId = Number(activeWorkspaceId);
    var activeMonitorId = NaN;

    for (var i = 0; i < source.length; i++) {
        if (Number(source[i] && source[i].id) === activeId) {
            activeMonitorId = Number(source[i].monitorID);
            break;
        }
    }

    // Most-recent-focus rank per workspace: the smallest focusHistoryID among
    // its clients. Lower is more recent, matching client MRU ordering.
    // Workspaces with no mapped clients get no rank and are excluded.
    var recencyById = {};
    for (var c = 0; c < clientSource.length; c++) {
        var client = clientSource[c];
        if (!client || client.mapped === false) continue;
        var clientWorkspace = client.workspace || {};
        var clientWorkspaceId = Number(clientWorkspace.id);
        if (!isFinite(clientWorkspaceId)) continue;

        var rank = focusRank(client);
        var existing = recencyById[clientWorkspaceId];
        if (existing === undefined || rank < existing)
            recencyById[clientWorkspaceId] = rank;
    }

    var out = [];
    for (var j = 0; j < source.length; j++) {
        var workspace = source[j];
        if (!workspace) continue;

        var id = Number(workspace.id);
        var name = String(workspace.name || "");
        if (!isFinite(id) || !name || isExcludedWorkspace(workspace, config))
            continue;
        if (
            hasFilter(config, "current_monitor") &&
            isFinite(activeMonitorId) &&
            Number(workspace.monitorID) !== activeMonitorId
        )
            continue;

        // Only show workspaces that currently have at least one client.
        if (recencyById[id] === undefined) continue;

        out.push(workspace);
    }

    out.sort(function (left, right) {
        var leftRank = recencyById[Number(left.id)];
        var rightRank = recencyById[Number(right.id)];

        if (leftRank !== rightRank) return leftRank - rightRank;

        var idDifference = Number(left.id) - Number(right.id);
        if (idDifference !== 0) return idDifference;
        return String(left.name || "").localeCompare(String(right.name || ""));
    });

    return out;
}

function findMonitor(monitors, monitorId) {
    var monitorList = Array.isArray(monitors) ? monitors : [];
    for (var m = 0; m < monitorList.length; m++) {
        if (monitorList[m] && Number(monitorList[m].id) === Number(monitorId))
            return monitorList[m];
    }
    return null;
}

// Size of a monitor in layout coordinates, which is what client positions and
// sizes are reported in: hyprctl gives the mode in pixels, before scaling and
// before any rotation.
function logicalMonitorSize(monitor) {
    if (!monitor || typeof monitor !== "object") return null;
    var scale = Number(monitor.scale);
    if (!isFinite(scale) || scale <= 0) scale = 1;
    var width = Number(monitor.width) / scale;
    var height = Number(monitor.height) / scale;
    if (!isFinite(width) || width <= 0 || !isFinite(height) || height <= 0)
        return null;
    if (Number(monitor.transform) % 2 === 1)
        return { width: height, height: width };
    return { width: width, height: height };
}

// Width over height of a monitor, or 0 when it is unknown.
function monitorAspect(monitors, monitorId) {
    var size = logicalMonitorSize(findMonitor(monitors, monitorId));
    return size ? size.width / size.height : 0;
}

// How much to enlarge cards that hold previews: the configured factor, reduced
// as far as needed for the configured columns and rows to still fit the screen.
// `limits` are the largest factors that fit in each direction; one that is not
// a positive number is unknown and ignored. Never below 1.
function fitCardScale(wanted, limits) {
    var scale = Number(wanted);
    if (!isFinite(scale) || scale < 1) scale = 1;
    var list = Array.isArray(limits) ? limits : [];
    for (var k = 0; k < list.length; k++) {
        var limit = Number(list[k]);
        if (isFinite(limit) && limit > 0 && limit < scale) scale = limit;
    }
    return Math.max(1, scale);
}

// The largest rectangle of the given aspect ratio that fits the available
// area. An unknown aspect fills the area.
function fitAspect(availableWidth, availableHeight, aspect) {
    var width = Math.max(0, Number(availableWidth) || 0);
    var height = Math.max(0, Number(availableHeight) || 0);
    var ratio = Number(aspect);
    if (!isFinite(ratio) || ratio <= 0 || width === 0 || height === 0)
        return { width: width, height: height };
    if (width / height > ratio) return { width: height * ratio, height: height };
    return { width: width, height: width / ratio };
}

function workspaceLayout(clients, monitors, workspaceId, monitorId) {
    var source = Array.isArray(clients) ? clients : [];
    var targetId = Number(workspaceId);
    var monitor = findMonitor(monitors, monitorId);
    var size = logicalMonitorSize(monitor);
    if (!size) return [];

    var width = size.width;
    var height = size.height;
    var monitorX = Number(monitor.x) || 0;
    var monitorY = Number(monitor.y) || 0;

    var out = [];
    for (var j = 0; j < source.length; j++) {
        var client = source[j];
        if (!client || client.mapped === false) continue;

        var workspace = client.workspace || {};
        if (Number(workspace.id) !== targetId) continue;

        var at = Array.isArray(client.at) ? client.at : [];
        var size = Array.isArray(client.size) ? client.size : [];
        if (at.length < 2 || size.length < 2) continue;

        var x = (Number(at[0]) - monitorX) / width;
        var y = (Number(at[1]) - monitorY) / height;
        var w = Number(size[0]) / width;
        var h = Number(size[1]) / height;

        out.push({
            x: Math.max(0, Math.min(1, x)),
            y: Math.max(0, Math.min(1, y)),
            w: Math.max(0, Math.min(1, w)),
            h: Math.max(0, Math.min(1, h)),
            appClass: String(client.class || client.initialClass || ""),
            title: String(client.title || ""),
            pid: Number(client.pid || 0),
            address: String(client.address || ""),
        });
    }

    return out;
}

// Decides the outcome of a close request from a fresh client snapshot.
// `kill.popups` holds windows opened after the request was sent; one owned by
// the same process as a surviving window is treated as a confirmation dialog
// (e.g. "Save changes?"), which means the close was refused. Without such a
// dialog, surviving windows only count as refused once `kill.deadline` passes.
function resolveKill(kill, clients, now) {
    var source = Array.isArray(clients) ? clients : [];
    var addresses = kill && Array.isArray(kill.addresses) ? kill.addresses : [];
    var popupAddresses =
        kill && Array.isArray(kill.popups) ? kill.popups : [];

    var remaining = [];
    var popups = [];
    for (var i = 0; i < source.length; i++) {
        var client = source[i];
        if (!client || client.mapped === false) continue;
        var address = String(client.address || "");
        if (addresses.indexOf(address) !== -1) remaining.push(client);
        else if (popupAddresses.indexOf(address) !== -1) popups.push(client);
    }

    if (remaining.length === 0)
        return { state: "closed", window: null, popup: null };

    remaining.sort(function (left, right) {
        return focusRank(left) - focusRank(right);
    });

    // Prefer the most recently opened dialog.
    for (var p = popupAddresses.length - 1; p >= 0; p--) {
        for (var q = 0; q < popups.length; q++) {
            if (String(popups[q].address) !== popupAddresses[p]) continue;
            var pid = Number(popups[q].pid);
            for (var r = 0; r < remaining.length; r++) {
                if (pid > 0 && Number(remaining[r].pid) === pid)
                    return {
                        state: "refused",
                        window: remaining[r],
                        popup: popups[q],
                    };
            }
        }
    }

    if (Number(now) < Number(kill.deadline))
        return { state: "pending", window: null, popup: null };
    return { state: "refused", window: remaining[0], popup: null };
}

function terminalCommandFromArgs(args) {
    var source = Array.isArray(args) ? args : [];
    for (var i = 0; i < source.length - 1; i++) {
        if (source[i] === "-e") {
            var command = String(source[i + 1] || "").replace(/"/g, "");
            var slash = command.lastIndexOf("/");
            if (slash !== -1) command = command.slice(slash + 1);
            return command.toLowerCase();
        }
    }
    return "";
}

function terminalCommandFromExec(execString) {
    return terminalCommandFromArgs(String(execString || "").split(/\s+/));
}

function terminalCommandFromCmdline(cmdline) {
    return terminalCommandFromArgs(String(cmdline || "").split("\x00"));
}

// Identifies what a snapshot shows, independent of how the switcher was
// summoned. Cards kept from a previous invocation are only reused when the
// next one would list the same kind of entries.
function viewKey(config) {
    var source = config && typeof config === "object" ? config : {};
    return JSON.stringify([
        String(source.switchMode || "clients"),
        source.filterBy || [],
        source.excludeWorkspaces || [],
    ]);
}

// Bring a ListModel in line with `rows` without recreating the rows that are
// still present: surviving entries are moved and updated in place, so their
// delegates (and the icons they have already loaded) are kept.
function syncListModel(model, rows, keyRole) {
    for (var i = 0; i < rows.length; i++) {
        var found = -1;
        for (var j = i; j < model.count; j++) {
            if (model.get(j)[keyRole] === rows[i][keyRole]) {
                found = j;
                break;
            }
        }
        if (found === -1) {
            model.insert(i, rows[i]);
            continue;
        }
        if (found !== i) model.move(found, i, 1);
        model.set(i, rows[i]);
    }
    if (model.count > rows.length)
        model.remove(rows.length, model.count - rows.length);
}

// Hyprland's IPC reports addresses as "0x55a3…", while Quickshell's
// HyprlandToplevel.address drops the prefix. Previews are keyed by this form.
function previewKey(address) {
    return String(address || "").replace(/^0x/i, "").toLowerCase();
}

// Windows behind a fullscreen or maximised window are faded out by Hyprland,
// and a capture of one comes back transparent.
function hiddenByFullscreen(clients) {
    var source = Array.isArray(clients) ? clients : [];
    var fullscreenWorkspaces = {};
    for (var i = 0; i < source.length; i++) {
        var client = source[i];
        if (!client || client.mapped === false || !(Number(client.fullscreen) > 0))
            continue;
        fullscreenWorkspaces[String((client.workspace || {}).id)] = true;
    }

    var hidden = {};
    for (var j = 0; j < source.length; j++) {
        var other = source[j];
        if (!other || other.mapped === false || Number(other.fullscreen) > 0 || other.pinned === true
            || other.allowedOverFullscreen === true)
            continue;
        if (fullscreenWorkspaces[String((other.workspace || {}).id)])
            hidden[previewKey(other.address)] = true;
    }
    return hidden;
}

// The set of windows to capture previews of, keyed by previewKey(): every
// mapped window that can be previewed, whatever the current view lists. Empty
// when previews are off or there are more such windows than the configured
// cap, in which case every card keeps its icon.
function previewSelection(clients, config, shownSpecials) {
    var source = Array.isArray(clients) ? clients : [];
    var settings = config && typeof config === "object" ? config : {};
    var selection = {};
    if (settings.livePreviews === false) return selection;

    var hidden = hiddenByFullscreen(source);
    var count = 0;
    for (var i = 0; i < source.length; i++) {
        var client = source[i];
        if (!client || client.mapped === false) continue;
        var address = String(client.address || "");
        if (!/^0x[0-9a-f]+$/i.test(address)) continue;
        var key = previewKey(address);
        if (selection[key] === true || hidden[key]) continue;
        if (!isPreviewableWorkspace((client.workspace || {}).name, shownSpecials))
            continue;
        selection[key] = true;
        count++;
    }
    var limit = Number(settings.maxLivePreviews);
    if (isFinite(limit) && count > limit) return {};
    return selection;
}

// Bytes a window's capture holds on to, keyed by previewKey(), for the windows
// in `selection`. A capture keeps two buffers of the window's size in pixels:
// its size as hyprctl reports it, times the scale of its monitor. `monitors`
// is a list of objects with an id and a scale: an array or a QML list.
function previewCosts(clients, selection, monitors) {
    var source = Array.isArray(clients) ? clients : [];
    var wanted = selection && typeof selection === "object" ? selection : {};
    var screens = monitors && typeof monitors === "object" ? monitors : [];
    var screenCount = Math.max(0, Math.floor(Number(screens.length) || 0));
    var scales = {};
    var largestScale = 1;
    for (var m = 0; m < screenCount; m++) {
        var scale = Number(screens[m] && screens[m].scale);
        if (!isFinite(scale) || scale <= 0) continue;
        scales[String(screens[m].id)] = scale;
        if (scale > largestScale) largestScale = scale;
    }

    var costs = {};
    for (var i = 0; i < source.length; i++) {
        var client = source[i];
        if (!client) continue;
        var key = previewKey(client.address);
        if (wanted[key] !== true) continue;
        var size = Array.isArray(client.size) ? client.size : [];
        // A window on a monitor that is not listed is counted at the largest
        // scale in use, so that it is never underestimated.
        var factor = scales[String(client.monitor)] || largestScale;
        var width = Math.max(1, Math.ceil((Number(size[0]) || 0) * factor));
        var height = Math.max(1, Math.ceil((Number(size[1]) || 0) * factor));
        costs[key] = width * height * 4 * 2;
    }
    return costs;
}

// The windows that may hold a capture, keyed by previewKey(): those of
// `wanted`, a list of keys in order of priority, for as long as their costs
// add up to no more than `limitBytes`. A window that no longer fits is passed
// over and smaller ones after it can still be granted. Windows without a
// known cost are not captured.
function previewGrants(wanted, costs, limitBytes) {
    var keys = Array.isArray(wanted) ? wanted : [];
    var known = costs && typeof costs === "object" ? costs : {};
    var limit = Number(limitBytes);
    var grants = {};
    if (!isFinite(limit) || limit <= 0) return grants;

    var total = 0;
    for (var i = 0; i < keys.length; i++) {
        var key = String(keys[i] || "");
        if (!key || grants[key] === true) continue;
        var cost = Number(known[key]);
        if (!isFinite(cost) || cost <= 0 || total + cost > limit) continue;
        grants[key] = true;
        total += cost;
    }
    return grants;
}

// The indices of the cards in the given rows of the grid, as [first, end).
function cardRange(count, perRow, firstRow, lastRow) {
    var total = Math.max(0, Math.floor(Number(count) || 0));
    var columns = Math.max(1, Math.floor(Number(perRow) || 1));
    var first = Math.max(0, Math.floor(Number(firstRow) || 0));
    var last = Math.max(first, Math.floor(Number(lastRow) || 0));
    return {
        first: Math.min(total, first * columns),
        end: Math.min(total, (last + 1) * columns),
    };
}

// Hyprland keeps some windows out of screen sharing (the no_screen_share
// window rule, as set for password managers) and hands out a blank capture
// of them. Which ones is only told per window: this is the hyprctl --batch
// request asking about the windows in `selection`, and `keys` lists them in
// the order of the answers.
function protectionQuery(selection) {
    var keys = [];
    var source = selection && typeof selection === "object" ? Object.keys(selection) : [];
    for (var i = 0; i < source.length; i++) {
        if (selection[source[i]] === true && /^[0-9a-f]+$/.test(source[i])) keys.push(source[i]);
    }
    keys.sort();
    var commands = [];
    for (var k = 0; k < keys.length; k++)
        commands.push("getprop address:0x" + keys[k] + " no_screen_share");
    return { keys: keys, request: commands.join(" ; ") };
}

// The protected windows among `keys`, keyed by previewKey(), from the output
// of `hyprctl -j --batch` for protectionQuery(): one answer per window,
// separated by blank lines. A window that is gone, or a Hyprland that does not
// know the property, answers in plain text and counts as unprotected. Null
// when the answers cannot be matched to the windows.
function protectedWindows(keys, output) {
    var asked = Array.isArray(keys) ? keys : [];
    var text = String(output || "").trim();
    var answers = text === "" ? [] : text.split(/\n\s*\n/);
    if (answers.length !== asked.length) return null;
    var found = {};
    for (var i = 0; i < asked.length; i++) {
        var answer = null;
        try { answer = JSON.parse(answers[i]); } catch (error) { answer = null; }
        if (answer && answer.no_screen_share === true) found[String(asked[i])] = true;
    }
    return found;
}

// A window's width over its height, from its size as hyprctl reports it, or 0.
function windowAspect(size) {
    var width = Array.isArray(size) ? Number(size[0]) : 0;
    var height = Array.isArray(size) ? Number(size[1]) : 0;
    if (!isFinite(width) || !isFinite(height) || width <= 0 || height <= 0) return 0;
    return width / height;
}

// Where the closed eye goes on the placeholder of a protected window: centred,
// or, where the app icon badge in the bottom-right corner is in the way,
// centred in the larger of the areas beside and above the badge. `badge` is
// the side of the badge including its margin. A size of 0 means no room.
function maskIconRect(width, height, badge) {
    var w = Math.max(0, Number(width) || 0);
    var h = Math.max(0, Number(height) || 0);
    var b = Math.max(0, Number(badge) || 0);
    var size = Math.min(w, h) * 0.5;
    var area = { x: 0, y: 0, width: w, height: h };
    var clearBeside = (w + size) / 2 <= w - b;
    var clearAbove = (h + size) / 2 <= h - b;
    if (b > 0 && !clearBeside && !clearAbove) {
        var beside = Math.max(0, w - b);
        var above = Math.max(0, h - b);
        if (beside * h >= w * above) area.width = beside;
        else area.height = above;
        size = Math.min(size, Math.min(area.width, area.height) * 0.8);
    }
    if (size < 6) return { x: 0, y: 0, size: 0 };
    return {
        x: Math.round(area.x + (area.width - size) / 2),
        y: Math.round(area.y + (area.height - size) / 2),
        size: Math.round(size)
    };
}

// A view whose capture failed has no frame and nothing signals the failure,
// so it keeps starting new captures for as long as it should have a frame.
function captureNeedsRetry(capturable, hasHandle, hasContent) {
    return capturable === true && hasHandle === true && hasContent !== true;
}

// How long a capture session gets to deliver its first frame before the next
// attempt, backing off from a first wait that covers a merely slow frame (they
// have been seen to take 150 ms) to a few seconds for a window that cannot be
// captured at all. While the switcher is open, attempts stay frequent:
// failures then mostly come from windows being resized and stop once the
// animation ends.
function captureRetryDelay(failedAttempts, opened) {
    var attempts = Math.max(0, Math.floor(Number(failedAttempts) || 0));
    var delay = 300 * Math.pow(2, Math.min(attempts, 10));
    return Math.min(delay, opened === true ? 600 : 5000);
}

// Milliseconds from `now` until the next attempt, counted from the start of
// the current session so that one still on its way to a frame is never cut
// short. A session that started long ago (its frame was dropped later) is
// retried at once.
function captureRetryWait(sessionStart, failedAttempts, opened, now) {
    var start = Number(sessionStart);
    if (!isFinite(start) || start <= 0) return 0;
    return Math.max(0, start + captureRetryDelay(failedAttempts, opened) - Number(now));
}

function sameKeys(left, right) {
    var leftKeys = Object.keys(left || {}).sort();
    var rightKeys = Object.keys(right || {}).sort();
    return leftKeys.join(",") === rightKeys.join(",");
}

// Special workspaces shown on each monitor, keyed by monitor name, from a
// `hyprctl -j monitors` snapshot.
function shownSpecialWorkspaces(monitors) {
    var source = Array.isArray(monitors) ? monitors : [];
    var shown = {};
    for (var i = 0; i < source.length; i++) {
        var monitor = source[i];
        var name = String((monitor && monitor.specialWorkspace || {}).name || "");
        if (monitor && monitor.name && name) shown[String(monitor.name)] = name;
    }
    return shown;
}

// Applies an `activespecial>>WORKSPACE,MONITOR` event. The workspace is empty
// when the monitor's special workspace was closed. Monitor names cannot hold
// commas, workspace names can.
function withActiveSpecial(shown, data) {
    var text = String(data || "");
    var comma = text.lastIndexOf(",");
    var next = {};
    var current = shown && typeof shown === "object" ? shown : {};
    for (var key in current) next[key] = current[key];
    if (comma === -1) return next;

    var workspace = text.slice(0, comma);
    var monitor = text.slice(comma + 1);
    if (workspace) next[monitor] = workspace;
    else delete next[monitor];
    return next;
}

// Hyprland captures a window with its workspace's fade applied, so windows on
// a special workspace that is not shown can come back (nearly) transparent.
// Only regular workspaces and special workspaces currently shown on a monitor
// are previewed.
function isPreviewableWorkspace(name, shownSpecials) {
    var workspace = String(name || "");
    if (!workspace) return false;
    if (workspace.indexOf("special:") !== 0) return true;
    var shown = shownSpecials && typeof shownSpecials === "object" ? shownSpecials : {};
    for (var monitor in shown) {
        if (shown[monitor] === workspace) return true;
    }
    return false;
}

function initialIndex(count, direction) {
    if (count <= 1) return 0;
    return direction === "previous" ? count - 1 : 1;
}

function nextGridIndex(current, direction, count, columns, wrap) {
    if (count <= 1) return 0;

    var index = Math.max(0, Math.min(count - 1, current));
    var perRow = Math.max(1, Math.floor(columns));
    var shouldWrap = wrap !== false;

    if (direction === "right")
        return index + 1 >= count ? (shouldWrap ? 0 : index) : index + 1;

    if (direction === "left")
        return index === 0 ? (shouldWrap ? count - 1 : index) : index - 1;

    if (direction === "down") {
        var down = index + perRow;
        if (down < count) return down;
        return count - 1;
    }

    if (direction === "up") {
        if (index >= perRow) return index - perRow;
        if (!shouldWrap) return index;

        // Wrap to the final populated cell in this column. In a short final row,
        // this may be the preceding row rather than a diagonal neighboring cell.
        var target = index % perRow;
        while (target + perRow < count) target += perRow;
        return target;
    }

    return index;
}
