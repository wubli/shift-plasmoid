pragma Singleton
import QtCore
import QtQuick

LocalSession {
    // Keep plasmashell and standalone previews independent, even without an
    // isolated XDG_CONFIG_HOME (used by the screenshot runner).
    location: StandardPaths.writableLocation(StandardPaths.ConfigLocation)
        + "/com.dv.stand-" + Qt.application.name + ".ini"
}
