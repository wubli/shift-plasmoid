import "./shiftSettings.js" as Preferences
import QtQml

QtObject {
    id: panel

    required property var configuration
    required property var session
    required property var controller

    readonly property var observed: Preferences.read(configuration)
    property var baseline: null
    property var pending: ({})
    property bool mirroring: false

    Component.onCompleted: {
        session.attach(controller, configuration);
        mirror();
    }
    Component.onDestruction: {
        if (baseline && session)
            session.detach();
    }

    // Apply/OK sets individual cfg_ fields in sequence. Publish them as one
    // update so the controller never acts on half of a desk configuration.
    onObservedChanged: {
        if (baseline && !mirroring) {
            // Capture before the next panel's publish can mirror over this map.
            pending = Object.assign(pending, Preferences.changes(baseline, observed));
            baseline = observed;
            Qt.callLater(panel.publish);
        }
    }

    property Connections sessionChanges: Connections {
        target: panel.session
        function onSettingsChanged() {
            if (panel.baseline)
                panel.mirror();
        }
    }

    function mirror() {
        mirroring = true;
        var current = Preferences.read(configuration);
        var target = Object.assign({}, session.settings, pending);
        var patch = Preferences.changes(current, target);
        for (var key of Object.keys(patch))
            configuration[key] = patch[key];
        baseline = Preferences.read(configuration);
        mirroring = false;
    }

    function publish() {
        var patch = pending;
        pending = {};
        session.update(patch);
    }
}
