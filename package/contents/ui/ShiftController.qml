pragma Singleton

import "./lib"
import "./lib/cycle.js" as Cycle
import QtQml
import QtQuick

// One Shift per session, shared by every Shift widget on every panel. Plasma runs all
// applets in one QML engine, so this singleton exists once, and a second widget on another
// screen shows the same cycle, the same stats and drives the same desk instead of keeping a
// count of its own and reminding twice.
//
// It knows nothing about Plasma: the panels' bridge hands it the settings as a plain object
// (`configuration`), counts the widgets attached (`panelCount`), reads the stored state into
// it with restore() and writes back whatever checkpoint() reports. With no widget attached it
// does nothing: no timers, no commands, no notifications.
Item {
    id: root

    // The settings, as a plain object keyed like main.xml. Assigned whole by the bridge, and
    // assigned a new object on every change, which is what makes the bindings below
    // re-evaluate. null until the first panel arrives.
    property var configuration: null
    // Widgets attached right now. Counted by register() / unregister().
    property int panelCount: 0
    readonly property bool active: panelCount > 0 && configuration !== null && configuration !== undefined

    // Reported on every save, and once more as the last widget leaves; the bridge writes
    // them to the stored config. cycleState is Cycle.serialize(), standHistory is JSON.
    signal checkpoint(string cycleState, string standHistory)

    readonly property var workHours: ({
        enabled: setting("work_hours_enabled", false),
        startMinutes: setting("work_start_minutes", 540),
        endMinutes: setting("work_end_minutes", 1020),
        weekdaysOnly: setting("work_weekdays_only", true)
    })
    readonly property bool offHours: !Cycle.inWorkHours(new Date(nowMs), workHours)
    readonly property var cfg: ({
        sitMinutes: setting("sit_minutes", 45),
        standMinutes: setting("stand_minutes", 15),
        offHours: offHours
    })
    readonly property bool deskEnabled: setting("desk_enabled", false)
    readonly property int goalMinutes: setting("daily_goal_minutes", 120)

    // The cycle and the standing history are plain objects from cycle.js. Each change
    // assigns a new object, which is what makes the bindings below re-evaluate.
    property var cycle: Cycle.fresh("sit")
    property var history: ({})
    property real nowMs: Date.now()
    property real lastTickMs: Date.now()
    // Standing time not yet written to config. Writing every second would rewrite the
    // applet's config file every second.
    property real unsavedStandMs: 0

    // Do Not Disturb, as the notification server reports it. Reminders wait while it is on.
    property bool dndActive: false
    // A reminder held back by Do Not Disturb, shown once it ends.
    property bool pendingRemind: false
    readonly property string dndCmd: "dbus-send --session --print-reply=literal --dest=org.freedesktop.Notifications /org/freedesktop/Notifications org.freedesktop.DBus.Properties.Get string:org.freedesktop.Notifications string:Inhibited"
    readonly property string lockCmd: "dbus-send --session --print-reply=literal --dest=org.freedesktop.ScreenSaver /ScreenSaver org.freedesktop.ScreenSaver.GetActive"

    readonly property string status: Cycle.status(cycle, nowMs, { offHours: offHours })
    // Not counting toward a switch: the panel drops the ring and dims the figure.
    readonly property bool idle: status === "away" || status === "paused" || status === "off"
    readonly property bool switchDue: status === "due"
    readonly property real remainingMs: Cycle.remainingMs(cycle, cfg)
    readonly property real progress: Cycle.progress(cycle, cfg)
    // Changes once a day, unlike nowMs, so what depends on the day alone - the streak,
    // the chart's days - is not recomputed every second.
    readonly property string todayKey: Cycle.dayKey(new Date(nowMs))
    readonly property real todayMinutes: Cycle.minutesOn(history, todayKey) + unsavedStandMs / 60000
    readonly property int streakDays: Cycle.streak(history, Cycle.parseDayKey(todayKey), goalMinutes)
    // The last week for the chart. Today's bar takes the live todayMinutes separately, so
    // the chart's delegates are not rebuilt every second.
    readonly property var weekDays: Cycle.lastDays(history, Cycle.parseDayKey(todayKey), 7)

    property real lastNotifiedMs: 0
    // When the last widget left, 0 while one is attached or after a restore().
    property real detachedAtMs: 0
    property bool activating: false
    // The settings changed since the last tick: a switch falling due before the next one
    // is down to them rather than to time spent at the desk.
    property bool settingsChanged: false
    // The switch due now may be announced but not acted on with the desk. Set for the
    // whole of one due switch - through a reminder held back by Do Not Disturb - and
    // cleared when it stops being due.
    property bool dueRemindOnly: false
    // While a switch is due and ignored, ask again this often.
    readonly property real renotifyMs: 10 * 60 * 1000

    readonly property string iconName: {
        if (status === "away")
            return "system-lock-screen";
        if (status === "paused" || status === "off")
            return "media-playback-pause";
        // Installed into the icon theme by `make install`; see the Makefile.
        return cycle.position === "stand" ? "com.dv.stand-stand" : "com.dv.stand-sit";
    }

    // The posture now. Once a switch is due, the panel shows where to go instead.
    readonly property url postureIcon: Qt.resolvedUrl(cycle.position === "stand" ? "../icons/person-stand.svg" : "../icons/person-sit.svg")
    readonly property url nextArrowIcon: Qt.resolvedUrl("../icons/arrow-next.svg")
    // A switch asked for while the desk was out of reach: the user has to make it with the
    // desk's own buttons, so the count carries on in the old position until they confirm.
    property string pendingPosition: ""
    readonly property bool deskOffline: deskEnabled && !sharedDesk.reachable
    readonly property bool showNextArrow: switchDue || status === "snoozed" || pendingPosition !== ""

    property alias desk: sharedDesk

    // A setting, or `fallback` before the bridge has handed any over. The fallbacks only
    // cover the moment before the first panel; the defaults that count are main.xml's.
    function setting(key, fallback) {
        var c = configuration;
        return c && c[key] !== undefined && c[key] !== null ? c[key] : fallback;
    }

    // This lives in the shell's shared engine rather than in an applet's context, so i18n()
    // may not be in scope here. Without it the string goes out untranslated, as it would
    // anyway: the widget has no translations yet.
    function i18nText(text, arg) {
        if (typeof i18n === "function")
            return arg === undefined ? i18n(text) : i18n(text, arg);
        return arg === undefined ? text : text.replace("%1", "" + arg);
    }

    // A widget arrives. Call restore() first when it is the only one (panelCount is 0), and
    // hand over `configuration` before this, or the controller stays inactive.
    function register() {
        panelCount += 1;
    }

    // A widget leaves. The last one out gets the final checkpoint, synchronously, from
    // inside this call.
    function unregister() {
        if (panelCount > 0)
            panelCount -= 1;
    }

    // Loads the stored state. Only while no widget is attached: a widget added next to a
    // running one must not reset the cycle the others are showing. Returns whether it
    // applied. Never moves the desk; a switch restored as due is announced once the first
    // widget is attached, by a notification.
    function restore(cycleState, standHistory) {
        if (panelCount > 0)
            return false;
        var now = Date.now();
        cycle = Cycle.restore(cycleState, now);
        history = Cycle.parseHistory(standHistory);
        unsavedStandMs = 0;
        nowMs = now;
        lastTickMs = now;
        lastNotifiedMs = 0;
        pendingRemind = false;
        dueRemindOnly = false;
        pendingPosition = "";
        detachedAtMs = 0;
        return true;
    }

    // The state as it would be stored, with the standing time counted so far included.
    function snapshot() {
        flushStanding();
        return {
            cycleState: Cycle.serialize(cycle, Date.now()),
            standHistory: JSON.stringify(history)
        };
    }

    function activate() {
        var now = Date.now();
        // A switch falling due while the state is brought up to date is not acted on in
        // onSwitchDueChanged: nothing the user did asked the desk to move.
        activating = true;
        // Back after every widget was gone, without a restore(): the cycle kept in memory
        // ages as a stored one would across a restart, so a count left hours ago does not
        // pick up where it stopped.
        if (detachedAtMs) {
            cycle = Cycle.restore(Cycle.serialize(cycle, detachedAtMs), now);
            detachedAtMs = 0;
        }
        nowMs = now;
        // The time with no widget attached was not spent at the desk, as far as anyone knows.
        lastTickMs = now;
        activating = false;
        // A switch due as the widget arrives, restored or snoozed past while none was
        // attached: the next tick reminds, by a notification only, and so does the end of
        // Do Not Disturb if that holds the reminder back.
        if (switchDue) {
            dueRemindOnly = true;
            lastNotifiedMs = now - renotifyMs;
        }
        if (deskEnabled)
            sharedDesk.readHeight();
    }

    function deactivate() {
        // No widget left to show a move, and none to stop it.
        sharedDesk.cancel();
        pendingRemind = false;
        dueRemindOnly = false;
        saveCycle();
        detachedAtMs = Date.now();
    }

    onActiveChanged: {
        if (active)
            activate();
        else
            deactivate();
    }

    // The user asked to be in `position`. With a desk, the desk moves and its height,
    // read back afterwards, moves the cycle. Without one, the click is the record.
    // A desk that does not answer cannot be the record, and neither can the request: the
    // switch waits for the user to say they made it.
    function goTo(position) {
        if (!active)
            return;
        if (!deskEnabled)
            setPosition(position);
        else if (sharedDesk.reachable)
            sharedDesk.moveTo(position);
        else
            awaitManualSwitch(position);
    }

    function awaitManualSwitch(position) {
        if (!active)
            return;
        if (position === cycle.position) {
            pendingPosition = "";
            return;
        }
        pendingPosition = position;
        if (!setting("notification_enabled", false))
            return;
        notifications.notifyActions(position === "stand"
            ? i18nText("The desk is not reachable. Raise it with its own buttons, then press Done.")
            : i18nText("The desk is not reachable. Lower it with its own buttons, then press Done."), [
            { label: i18nText("Done"), action: root.confirmPending },
            { label: i18nText("Cancel"), action: root.cancelPending }
        ], position === "stand" ? "go-up" : "go-down");
    }

    function confirmPending() {
        if (!active)
            return;
        if (pendingPosition)
            setPosition(pendingPosition);
        pendingPosition = "";
    }

    function cancelPending() {
        pendingPosition = "";
    }

    function setPosition(position) {
        if (!active)
            return;
        pendingPosition = "";
        if (position === cycle.position)
            return;
        flushStanding();
        cycle = Cycle.moveTo(cycle, position);
        lastNotifiedMs = 0;
        saveCycle();
    }

    function snooze() {
        if (!active)
            return;
        cycle = Cycle.snooze(cycle, Date.now(), setting("snooze_minutes", 10));
        saveCycle();
    }

    // minutes <= 0 pauses until resume().
    function pause(minutes) {
        if (!active)
            return;
        cycle = Cycle.pause(cycle, Date.now(), minutes);
        saveCycle();
    }

    function resume() {
        if (!active)
            return;
        cycle = Cycle.resume(cycle);
        saveCycle();
    }

    // Hands the cycle and the history to the bridge to store, with the standing time so
    // far counted in.
    function saveCycle() {
        var saved = snapshot();
        checkpoint(saved.cycleState, saved.standHistory);
    }

    // Moves the standing time counted so far into the history. Memory only: saveCycle()
    // is what reports it for storing.
    function flushStanding() {
        if (unsavedStandMs <= 0)
            return;
        // Credited to the day it is flushed on. Flushed every minute, so at most a
        // minute of a session spanning midnight lands on the wrong day.
        history = Cycle.addStanding(history, Cycle.dayKey(new Date()), unsavedStandMs, 90);
        unsavedStandMs = 0;
    }

    function tick() {
        var now = Date.now();
        var dt = now - lastTickMs;
        lastTickMs = now;
        var fromSettings = settingsChanged;
        settingsChanged = false;
        var wasDue = switchDue;
        if (Cycle.countsStanding(cycle, now, offHours) && dt > 0 && dt <= Cycle.MAX_TICK_MS)
            unsavedStandMs += dt;
        cycle = Cycle.advance(cycle, now, dt, cfg);
        nowMs = now;
        // Due on the first tick under new settings - a shorter sit or stand time. Set here,
        // before actOnDueSettled() runs a pass later.
        if (fromSettings && !wasDue && switchDue)
            dueRemindOnly = true;
        // Not while a switch is waiting for its Done: the user is already on it.
        if (switchDue && !pendingPosition && lastNotifiedMs && now - lastNotifiedMs >= renotifyMs)
            remind();
    }

    function remind() {
        if (!active)
            return;
        lastNotifiedMs = Date.now();
        if (dndActive) {
            pendingRemind = true;
            return;
        }
        var standing = cycle.position === "stand";
        var sound = setting("sfx_filepath", "");
        if (setting("sfx_enabled", false) && sound)
            sfx.play(sound, setting("sound_volume", 80) / 100);
        if (!setting("notification_enabled", false))
            return;
        var target = standing ? "sit" : "stand";
        notifications.notifyActions(standing ? i18nText("Time to sit down.") : i18nText("Time to stand up."), [
            { label: standing ? i18nText("Sit now") : i18nText("Stand now"), action: function() { root.goTo(target); } },
            { label: i18nText("Snooze %1 min", setting("snooze_minutes", 10)), action: root.snooze }
        ], standing ? "go-down" : "go-up");
    }

    onSwitchDueChanged: {
        if (!switchDue) {
            pendingRemind = false;
            dueRemindOnly = false;
            return;
        }
        // A due switch read back by restore() is handled in activate(), without the desk.
        if (active && !activating)
            Qt.callLater(root.actOnDueSettled);
    }

    // A pass after the switch fell due, once every handler of the change behind it has run:
    // the working day starting clears a due switch left from the evening in
    // onOffHoursChanged, and that must not move the desk on the way. A switch made due by
    // new settings - shorter sit or stand times, work hours turned off - is announced, not
    // acted on with the desk: the user is in the settings dialog, not expecting a move.
    function actOnDueSettled() {
        if (switchDue)
            actOnDue(settingsChanged);
    }

    // Lasts until the next tick, which turns it into dueRemindOnly if the switch falls due.
    onConfigurationChanged: settingsChanged = true

    onDndActiveChanged: {
        if (dndActive || !pendingRemind || !active)
            return;
        pendingRemind = false;
        if (switchDue)
            actOnDue();
    }

    // remindOnly: notify, never move the desk, for as long as this switch stays due.
    function actOnDue(remindOnly) {
        if (!active)
            return;
        if (remindOnly)
            dueRemindOnly = true;
        // A desk moving by itself mid-presentation is worse than a notification.
        if (dndActive) {
            pendingRemind = true;
            return;
        }
        // Counted as the reminder, so a move that fails or leaves the desk where it was
        // is followed by the usual nagging rather than a switch due forever in silence.
        if (!dueRemindOnly && deskEnabled && sharedDesk.reachable && setting("auto_move_enabled", false) && sharedDesk.moveTo(Cycle.opposite(cycle.position), true)) {
            lastNotifiedMs = Date.now();
            return;
        }
        remind();
    }

    // A desk that is off or out of range fails every poll, so a read failure notifies once
    // per run of failures, and only as a notification would: not with notifications off,
    // and not during Do Not Disturb. A failed move was asked for, so it always says so -
    // and when the switch is due, it is followed by the reminder the move stood in for.
    // A desk out of reach is shown on the panel and in the popup, not announced as an
    // error. A move the desk never got waits for the user to make it by hand and confirm.
    // What still notifies is a desk that answers but will not go: stopped short by
    // something in the way, or a command that does not exist.
    function reportDeskFailure(what, detail) {
        console.warn("Stand:", what, "failed:", detail);
        // A command finishing after the last widget left has no one to tell.
        if (what === "height" || !active)
            return;
        if (!sharedDesk.reachable) {
            awaitManualSwitch(sharedDesk.target);
            return;
        }
        if (setting("notification_enabled", false) && !dndActive)
            errorNotifications.notify(i18nText("Could not move the desk: %1", detail), "", null, "dialog-warning");
        if (switchDue)
            remind();
    }

    onOffHoursChanged: {
        if (!offHours && active) {
            cycle = Cycle.startDay(cycle);
            saveCycle();
        }
    }

    // Turning the desk off mid-move stops the retries, which would otherwise run with the
    // commands blanked below.
    onDeskEnabledChanged: {
        if (!deskEnabled)
            sharedDesk.cancel();
    }

    // Automatic moves turned off - from any panel's settings - while one is queued behind a
    // height read or between retries: it does not start, and does not try again. A command
    // already running finishes; idasen has no stop. A move the user asked for carries on.
    readonly property bool autoMoveEnabled: setting("auto_move_enabled", false)
    onAutoMoveEnabledChanged: {
        if (!autoMoveEnabled && sharedDesk.automatic)
            sharedDesk.cancel();
    }

    Timer {
        interval: 1000
        running: root.active
        repeat: true
        onTriggered: root.tick()
    }

    // Flushes the standing time and the cycle, so a crash or restart loses at most a minute.
    Timer {
        interval: 60 * 1000
        running: root.active
        repeat: true
        onTriggered: root.saveCycle()
    }

    // GetSessionIdleTime would be the better signal, but KDE's Wayland session answers it
    // with NotSupported, so the lock is what marks the user as gone. Plasma locks after
    // its own idle timeout, so in practice this follows idleness too.
    Timer {
        interval: 15 * 1000
        running: root.active && root.setting("away_on_lock_enabled", true)
        repeat: true
        triggeredOnStart: true
        onTriggered: executable.exec(root.lockCmd, function(cmd, exitCode, exitStatus, stdout) {
            // An answer arriving after the last widget left.
            if (exitCode !== 0 || !root.active)
                return;
            var locked = /true/.test(stdout);
            if (locked && !root.cycle.awaySinceMs) {
                root.flushStanding();
                root.cycle = Cycle.leave(root.cycle, Date.now());
            } else if (!locked && root.cycle.awaySinceMs) {
                root.cycle = Cycle.returnAt(root.cycle, Date.now());
                root.lastNotifiedMs = 0;
                if (root.deskEnabled)
                    sharedDesk.readHeight();
            }
        })
    }

    Timer {
        interval: 30 * 1000
        running: root.active
        repeat: true
        triggeredOnStart: true
        onTriggered: executable.exec(root.dndCmd, function(cmd, exitCode, exitStatus, stdout) {
            if (!root.active)
                return;
            // No notification server, or one without the property: nothing to wait for.
            root.dndActive = exitCode === 0 && /true/.test(stdout);
        })
    }

    onCycleChanged: {
        // Turning the lock check off mid-absence must not leave the cycle paused for good.
        if (cycle.awaySinceMs && !setting("away_on_lock_enabled", true))
            cycle = Cycle.returnAt(cycle, Date.now());
    }

    Timer {
        interval: root.setting("desk_poll_seconds", 60) * 1000
        running: root.active && root.deskEnabled && !root.cycle.awaySinceMs
        repeat: true
        onTriggered: sharedDesk.readHeight()
    }

    Desk {
        id: sharedDesk

        // Blank while the desk is off, so nothing can move or query a desk the user has
        // not set up, whoever calls.
        sitCmd: root.deskEnabled ? root.setting("desk_sit_cmd", "") : ""
        standCmd: root.deskEnabled ? root.setting("desk_stand_cmd", "") : ""
        heightCmd: root.deskEnabled ? root.setting("desk_height_cmd", "") : ""
        sitHeightCm: root.setting("sit_height_cm", 72)
        standHeightCm: root.setting("stand_height_cm", 110)
        // The height is the truth, so it settles any switch still waiting for a Done.
        onHeightRead: cm => root.setPosition(Cycle.positionFromHeight(cm, sitHeightCm, standHeightCm))
        onFailed: (what, detail) => root.reportDeskFailure(what, detail)
    }

    ExecUtil {
        id: executable
    }

    Sfx {
        id: sfx
    }

    NotificationManager {
        id: notifications
    }

    // Its own notification, so an error does not replace a reminder and take its
    // Stand now / Snooze buttons with it.
    NotificationManager {
        id: errorNotifications
    }
}
