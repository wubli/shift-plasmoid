import "../package/contents/ui" as Shift
import "../package/contents/ui/lib/cycle.js" as Cycle
import QtTest

// A switch that may only be announced - due under new settings, or due as the widget
// arrives - stays announce-only through a reminder held back by Do Not Disturb: the end
// of Do Not Disturb must not move the desk in its place.
TestCase {
    name: "ShiftDndAutoMove"

    readonly property var controller: Shift.ShiftController

    function settings(extra) {
        var result = {
            sit_minutes: 45,
            stand_minutes: 15,
            desk_enabled: true,
            auto_move_enabled: true,
            // Harmless stand-ins: a move that does start runs `true`, and nothing is read
            // on activation, so no height comes back to change the position.
            desk_sit_cmd: "true",
            desk_stand_cmd: "true",
            desk_height_cmd: "",
            notification_enabled: false,
            sfx_enabled: false,
            away_on_lock_enabled: false,
            work_hours_enabled: false
        };
        for (var key in extra)
            result[key] = extra[key];
        return result;
    }

    function sitting(elapsedMs) {
        var cycle = Cycle.fresh("sit");
        cycle.elapsedMs = elapsedMs;
        return cycle;
    }

    function tickOneSecond() {
        controller.lastTickMs = Date.now() - 1000;
        controller.tick();
    }

    // Attached, with the flag from handing over the settings used up by a quiet tick.
    function attach() {
        controller.configuration = settings({});
        verify(controller.restore("", "{}"));
        controller.register();
        controller.dndActive = false;
        tickOneSecond();
        verify(!controller.settingsChanged);
        verify(!controller.switchDue);
        verify(controller.desk.reachable);
    }

    SignalSpy {
        id: attemptSpy

        target: controller.desk
        signalName: "attemptChanged"
    }

    function cleanup() {
        while (controller.panelCount > 0)
            controller.unregister();
        // A move the control test started finishes on its own; idasen has no stop.
        tryCompare(controller.desk, "moving", false, 10000);
        tryCompare(controller.desk, "reading", false, 10000);
        // Its read-back has no height command and marks the desk unreachable, which would
        // keep the next test from ever trying a move.
        controller.desk.reachable = true;
    }

    function test_settingsDueStaysReminderOnlyThroughDnd() {
        attach();
        controller.cycle = sitting(20 * 60 * 1000);
        controller.dndActive = true;
        // Apply: 45 minutes down to 10, already sat 20.
        controller.configuration = settings({ sit_minutes: 10 });
        tickOneSecond();
        verify(controller.switchDue);
        verify(controller.dueRemindOnly);
        controller.actOnDueSettled();
        verify(controller.pendingRemind);
        verify(!controller.desk.moving);

        controller.dndActive = false;
        verify(!controller.pendingRemind);
        verify(controller.lastNotifiedMs > 0);
        verify(!controller.desk.moving);
        // Whoever acts on it next, this switch is still announce-only.
        controller.actOnDue();
        verify(!controller.desk.moving);
    }

    function test_dueOnArrivalStaysReminderOnlyThroughDnd() {
        controller.configuration = settings({});
        var now = Date.now();
        var saved = sitting(50 * 60 * 1000);
        saved.dueSinceMs = now - 60 * 1000;
        verify(controller.restore(Cycle.serialize(saved, now), "{}"));
        verify(controller.switchDue);
        verify(controller.desk.reachable);
        controller.dndActive = true;
        controller.register();
        verify(controller.dueRemindOnly);
        tickOneSecond();
        verify(controller.pendingRemind);
        verify(!controller.desk.moving);

        controller.dndActive = false;
        verify(!controller.pendingRemind);
        verify(!controller.desk.moving);
    }

    // The control: due by time spent sitting, held back by Do Not Disturb, still moves
    // the desk when Do Not Disturb ends, as before. Shows the checks above can fail.
    function test_timeDueMovesAfterDnd() {
        attach();
        controller.cycle = sitting(45 * 60 * 1000 - 500);
        controller.dndActive = true;
        tickOneSecond();
        verify(controller.switchDue);
        verify(!controller.dueRemindOnly);
        controller.actOnDueSettled();
        verify(controller.pendingRemind);
        verify(!controller.desk.moving);

        controller.dndActive = false;
        verify(controller.desk.moving);
        compare(controller.desk.target, "stand");
    }

    // A slow height read, so a move asked for meanwhile is queued behind it.
    readonly property var slowRead: ({ desk_height_cmd: "sleep 0.5; echo 72", desk_stand_cmd: "true" })

    function withAutoMove(extra, enabled) {
        var result = { auto_move_enabled: enabled };
        for (var key in extra)
            result[key] = extra[key];
        return settings(result);
    }

    // Another panel turns automatic moves off while one waits for a height read: it never
    // starts.
    function test_optOutCancelsQueuedAutomaticMove() {
        attach();
        controller.configuration = withAutoMove(slowRead, true);
        controller.desk.readHeight();
        verify(controller.desk.reading);
        controller.dndActive = false;
        controller.actOnDue();
        compare(controller.desk.queuedPosition, "stand");
        verify(controller.desk.automatic);
        verify(controller.desk.moving);

        attemptSpy.clear();
        controller.configuration = withAutoMove(slowRead, false);
        compare(controller.desk.queuedPosition, "");
        verify(!controller.desk.moving);
        tryCompare(controller.desk, "reading", false, 5000);
        wait(100);
        verify(!controller.desk.moving);
        compare(attemptSpy.count, 0);
    }

    // Turned off while the automatic move's command runs: that command finishes, but no
    // retry follows, though the desk stopped short of the standing height.
    function test_optOutStopsAutomaticRetries() {
        attach();
        var extra = { desk_height_cmd: "echo 72", desk_stand_cmd: "sleep 0.3", stand_height_cm: 110 };
        controller.configuration = withAutoMove(extra, true);
        verify(!controller.desk.reading);
        attemptSpy.clear();
        controller.dndActive = false;
        controller.actOnDue();
        compare(controller.desk.attempt, 1);
        verify(controller.desk.automatic);

        controller.configuration = withAutoMove(extra, false);
        // Already running: nothing can stop it.
        verify(controller.desk.moving);
        tryCompare(controller.desk, "moving", false, 5000);
        wait(800);
        // 0 -> 1 for the move, 1 -> 0 when it finished; a retry would have been 1 -> 2.
        compare(attemptSpy.count, 2);
        verify(!controller.desk.moving);
    }

    // The same opt-out leaves a move the user asked for alone.
    function test_optOutKeepsQueuedManualMove() {
        attach();
        controller.configuration = withAutoMove(slowRead, true);
        controller.desk.readHeight();
        verify(controller.desk.reading);
        controller.goTo("stand");
        compare(controller.desk.queuedPosition, "stand");
        verify(!controller.desk.automatic);

        attemptSpy.clear();
        controller.configuration = withAutoMove(slowRead, false);
        compare(controller.desk.queuedPosition, "stand");
        verify(controller.desk.moving);
        tryVerify(function() { return attemptSpy.count > 0; }, 5000);
        compare(controller.desk.target, "stand");
    }
}
