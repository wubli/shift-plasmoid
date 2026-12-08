import "./shiftSettings.js" as Preferences
import QtQml

// Plasma's Apply writes every cfg_ field on the page, including untouched ones.
// Refresh fields whose saved value changed while the page was open so an Apply
// on a different field cannot restore stale desk commands or re-enable movement.
QtObject {
    id: draft

    required property var configuration
    required property var page
    readonly property var observed: Preferences.read(configuration)
    property var baseline: null

    Component.onCompleted: baseline = observed
    onObservedChanged: {
        if (!baseline)
            return;
        var patch = Preferences.changes(baseline, observed);
        baseline = observed;
        for (var key of Object.keys(patch)) {
            var field = "cfg_" + key;
            if (page[field] !== undefined && page[field] !== patch[key])
                page[field] = patch[key];
        }
    }
}
