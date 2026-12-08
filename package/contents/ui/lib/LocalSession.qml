import "./shiftSettings.js" as Preferences
import QtCore
import QtQuick

// One checkpoint and one copy of the user's preferences. Panel maps are only
// adapters for Plasma's native settings dialog, not the source of truth.
QtObject {
    id: session

    required property url location
    property var controller: null
    property var settings: null
    property string cycleState: ""
    property string standHistory: "{}"

    property var storage: Settings {
        location: session.location
    }
    property Connections checkpointListener: Connections {
        target: session.controller
        function onCheckpoint(cycleState, standHistory) {
            session.cycleState = cycleState;
            session.standHistory = standHistory;
            session.save();
        }
    }

    function attach(engine, configuration) {
        if (!controller) {
            // Import the original applet's config once, including its legacy
            // stats. Don't overwrite the legacy checkpoint; it is useful for
            // rolling back. Subsequent panels cannot replace the shared data
            // with their empty or stale copies.
            var stored = storage.value("session", "");
            var saved = {};
            if (stored) {
                try {
                    saved = JSON.parse(stored) || {};
                } catch (error) {
                    console.warn("Shift: cannot read the shared session:", error);
                }
            }
            settings = Preferences.merge(Preferences.read(configuration), saved.settings || {});
            cycleState = typeof saved.cycleState === "string" ? saved.cycleState : configuration.cycle_state;
            standHistory = typeof saved.standHistory === "string" ? saved.standHistory : configuration.stand_history;
            engine.configuration = settings;
            engine.restore(cycleState, standHistory);
            controller = engine;
            save();
        }
        controller.register();
    }

    function detach() {
        if (controller)
            controller.unregister();
    }

    function update(patch) {
        if (!controller || Object.keys(patch).length === 0)
            return;
        settings = Preferences.merge(settings, patch);
        controller.configuration = settings;
        save();
    }

    function save() {
        storage.setValue("session", JSON.stringify({
            settings: settings,
            cycleState: cycleState,
            standHistory: standHistory
        }));
        storage.sync();
    }
}
