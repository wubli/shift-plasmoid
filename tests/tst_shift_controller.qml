import "../package/contents/ui" as Shift
import QtTest

TestCase {
    name: "SharedShiftController"

    function test_secondPanelDoesNotRestoreOrStopTheCycle() {
        const controller = Shift.ShiftController;
        controller.configuration = ({
            away_on_lock_enabled: false,
            desk_enabled: false,
            notification_enabled: false,
            sfx_enabled: false
        });
        verify(controller.restore("", "{}"));
        controller.register();
        try {
            controller.goTo("stand");
            verify(!controller.restore("", "{}"));
            controller.register();
            try {
                compare(controller.panelCount, 2);
                compare(controller.cycle.position, "stand");
                controller.lastTickMs = Date.now() - 4000;
                controller.tick();
                verify(controller.todayMinutes >= 4 / 60);
                verify(controller.todayMinutes < 5 / 60);
            } finally {
                controller.unregister();
            }
            verify(controller.active);
            compare(controller.cycle.position, "stand");
            controller.pause(0);
            compare(controller.status, "paused");
            controller.resume();
            compare(controller.status, "stand");
        } finally {
            controller.unregister();
        }
        verify(!controller.active);
        compare(controller.panelCount, 0);
        verify(controller.todayMinutes >= 4 / 60);
    }
}
