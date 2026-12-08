import "../package/contents/ui/lib"
import QtQuick
import QtTest

TestCase {
    id: test
    name: "LocalSession"

    Component {
        id: configType
        QtObject {
            property int sit_minutes: 45
            property int stand_minutes: 15
            property bool desk_enabled: false
            property string cycle_state: ""
            property string stand_history: "{}"
        }
    }

    Component {
        id: engineType
        QtObject {
            property var configuration
            property int panelCount: 0
            property int restores: 0
            property int flushes: 0
            property string restoredCycle: ""
            property string restoredHistory: ""
            signal checkpoint(string cycleState, string standHistory)
            function restore(cycleState, standHistory) {
                restores += 1;
                restoredCycle = cycleState;
                restoredHistory = standHistory;
            }
            function register() { panelCount += 1; }
            function unregister() {
                panelCount -= 1;
                if (!panelCount) {
                    flushes += 1;
                    checkpoint("current cycle", "current stats");
                }
            }
        }
    }

    Component {
        id: sessionType
        LocalSession {
            location: "file:///unused"
            storage: QtObject {
                property string payload: ""
                property int writes: 0
                function value(key, defaultValue) { return payload || defaultValue; }
                function setValue(key, value) { payload = value; }
                function sync() { writes += 1; }
            }
        }
    }

    Component {
        id: panelType
        PanelSettings {}
    }

    Component {
        id: draftType
        SettingsDraft {}
    }

    Component {
        id: configPageType
        QtObject {
            property int cfg_sit_minutes: 45
            property bool cfg_desk_enabled: true
        }
    }

    function test_openDialogDoesNotRestoreStaleDeskSettings() {
        const configuration = createTemporaryObject(configType, test, { desk_enabled: true });
        const page = createTemporaryObject(configPageType, test);
        const draft = createTemporaryObject(draftType, test, {configuration: configuration, page: page});
        verify(draft !== null);
        page.cfg_sit_minutes = 35;
        configuration.desk_enabled = false; // Saved from the other panel.
        compare(page.cfg_sit_minutes, 35);
        compare(page.cfg_desk_enabled, false);
        // Plasma writes both fields on Apply, not only the edited duration.
        configuration.sit_minutes = page.cfg_sit_minutes;
        configuration.desk_enabled = page.cfg_desk_enabled;
        compare(configuration.sit_minutes, 35);
        compare(configuration.desk_enabled, false);
    }

    function test_panelsSharePreferencesAndLifecycle() {
        const engine = createTemporaryObject(engineType, test);
        const session = createTemporaryObject(sessionType, test);
        const primary = createTemporaryObject(configType, test, {
            sit_minutes: 37, desk_enabled: true, cycle_state: "legacy cycle", stand_history: "legacy stats"
        });
        const secondary = createTemporaryObject(configType, test);
        const first = createTemporaryObject(panelType, test, {
            controller: engine, session: session, configuration: primary
        });
        const second = createTemporaryObject(panelType, test, {
            controller: engine, session: session, configuration: secondary
        });
        compare(engine.panelCount, 2);
        compare(engine.restores, 1);
        compare(engine.restoredCycle, "legacy cycle");
        compare(engine.restoredHistory, "legacy stats");
        compare(secondary.sit_minutes, 37);
        compare(secondary.desk_enabled, true);

        const writes = session.storage.writes;
        secondary.sit_minutes = 31;
        secondary.stand_minutes = 12;
        tryCompare(primary, "sit_minutes", 31);
        compare(primary.stand_minutes, 12);
        compare(engine.configuration.sit_minutes, 31);
        compare(session.storage.writes, writes + 1);
        primary.stand_minutes = 19;
        tryCompare(secondary, "stand_minutes", 19);
        // Applying on one panel must not mirror over another panel's changes
        // queued in the same event-loop turn, especially a desk opt-out.
        primary.stand_minutes = 20;
        secondary.desk_enabled = false;
        tryCompare(secondary, "stand_minutes", 20);
        tryCompare(primary, "desk_enabled", false);
        compare(engine.configuration.desk_enabled, false);
        compare(primary.cycle_state, "legacy cycle");
        compare(secondary.cycle_state, "");

        first.destroy();
        tryCompare(engine, "panelCount", 1);
        compare(engine.flushes, 0);
        engine.checkpoint("shared cycle", "shared stats");
        compare(JSON.parse(session.storage.payload).standHistory, "shared stats");
        second.destroy();
        tryCompare(engine, "panelCount", 0);
        compare(engine.flushes, 1);

        const restored = createTemporaryObject(sessionType, test);
        const newEngine = createTemporaryObject(engineType, test);
        restored.storage.payload = session.storage.payload;
        restored.attach(newEngine, secondary);
        compare(newEngine.restores, 1);
        compare(newEngine.restoredCycle, "current cycle");
        compare(newEngine.restoredHistory, "current stats");
        compare(newEngine.configuration.sit_minutes, 31);
        compare(newEngine.configuration.stand_minutes, 20);
    }
}
