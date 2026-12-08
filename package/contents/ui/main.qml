import "." as Shift
import "./lib"
import "./lib/cycle.js" as Cycle
import QtQml
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.plasmoid

PlasmoidItem {
    id: root

    // The cycle, the stats, the desk and the reminders live in ShiftController, once for
    // every Shift widget in the session; this widget shows them and passes clicks on.
    readonly property var controller: Shift.ShiftController
    readonly property var desk: controller.desk

    readonly property var workHours: controller.workHours
    readonly property var cfg: controller.cfg
    readonly property bool deskEnabled: controller.deskEnabled
    readonly property int goalMinutes: controller.goalMinutes
    readonly property var cycle: controller.cycle
    readonly property real nowMs: controller.nowMs
    readonly property bool dndActive: controller.dndActive
    readonly property string status: controller.status
    readonly property bool idle: controller.idle
    readonly property bool switchDue: controller.switchDue
    readonly property real remainingMs: controller.remainingMs
    readonly property real todayMinutes: controller.todayMinutes
    readonly property int streakDays: controller.streakDays
    readonly property var weekDays: controller.weekDays
    readonly property string pendingPosition: controller.pendingPosition
    readonly property bool deskOffline: controller.deskOffline
    readonly property bool showNextArrow: controller.showNextArrow
    readonly property url postureIcon: controller.postureIcon
    readonly property url nextArrowIcon: controller.nextArrowIcon

    // Theme colours are read here and only here, then handed to the views; see
    // tests/theme_audit.py for why per-delegate reads are not allowed.
    property bool paletteReady: false
    readonly property color themeTextColor: paletteReady ? Kirigami.Theme.textColor : "transparent"
    readonly property color themeDimColor: paletteReady ? Kirigami.Theme.disabledTextColor : "transparent"
    readonly property color themeAccentColor: paletteReady ? Kirigami.Theme.highlightColor : "transparent"
    readonly property color themeDueColor: paletteReady ? Kirigami.Theme.neutralTextColor : "transparent"
    readonly property color themeBackgroundColor: paletteReady ? Kirigami.Theme.backgroundColor : "transparent"
    readonly property color themeTrackColor: Qt.alpha(themeTextColor, 0.25)
    readonly property color ringColor: switchDue ? themeDueColor : themeAccentColor
    // The panel is translucent, and the accent blue measured 1.18:1 against it, so the
    // panel ring is drawn in the text colour like the other panel icons.
    readonly property color panelRingColor: switchDue ? themeDueColor : themeTextColor

    function statusText() {
        switch (status) {
        case "away":
            return i18n("Away");
        case "paused":
            return i18n("Paused");
        case "off":
            return i18n("Outside working hours");
        case "due":
        case "snoozed":
            return cycle.position === "stand" ? i18n("Time to sit down") : i18n("Time to stand up");
        case "stand":
            return i18n("Standing");
        default:
            return i18n("Sitting");
        }
    }

    function countdownText() {
        if (status === "away")
            return i18n("Paused while the screen is locked");
        if (status === "paused")
            return cycle.pausedUntilMs === Cycle.UNTIL_RESUMED
                ? i18n("Until you resume")
                : i18n("Until %1", Qt.formatTime(new Date(cycle.pausedUntilMs), Locale.ShortFormat));
        if (status === "off")
            return i18n("Reminders start again at %1", formatClock(workHours.startMinutes));
        if (status === "snoozed")
            return i18n("Snoozed for %1", Cycle.formatMinutes(cycle.snoozeUntil - nowMs));
        if (cycle.dueSinceMs && dndActive)
            return i18n("Due for %1, reminder waits for Do Not Disturb to end", Cycle.formatMinutes(nowMs - cycle.dueSinceMs));
        if (cycle.dueSinceMs)
            return i18n("Due for %1", Cycle.formatMinutes(nowMs - cycle.dueSinceMs));
        return cycle.position === "stand"
            ? i18n("Sit down in %1", Cycle.formatMinutes(remainingMs))
            : i18n("Stand up in %1", Cycle.formatMinutes(remainingMs));
    }

    function formatClock(minutes) {
        return Qt.formatTime(new Date(2000, 0, 1, Math.floor(minutes / 60), minutes % 60), Locale.ShortFormat);
    }

    function todayText() {
        var stood = Cycle.formatMinutes(todayMinutes * 60000);
        if (goalMinutes <= 0)
            return i18n("Stood %1 today", stood);
        return i18n("Stood %1 of %2 today", stood, Cycle.formatMinutes(goalMinutes * 60000));
    }

    function heightText() {
        return isNaN(desk.heightCm) ? i18n("Desk height unknown") : i18n("Desk at %1 cm", Math.round(desk.heightCm));
    }

    switchWidth: Kirigami.Units.gridUnit * 10
    switchHeight: Kirigami.Units.gridUnit * 10
    Plasmoid.icon: controller.iconName
    toolTipMainText: statusText()
    toolTipSubText: countdownText() + "\n" + todayText()
        + (pendingPosition ? "\n" + (pendingPosition === "stand"
            ? i18n("Waiting for you to confirm you are standing")
            : i18n("Waiting for you to confirm you are sitting")) : "")
        + (deskOffline ? "\n" + i18n("Desk not reachable") : "")

    Component.onCompleted: {
        // A pass later, so nothing reads the theme while the shell is still attaching
        // the representations.
        Qt.callLater(function() {
            root.paletteReady = true;
        });
    }

    // Attaches this widget to the shared session: the settings it was configured with,
    // the stored state, and the count of widgets that keeps the controller running.
    PanelSettings {
        configuration: Plasmoid.configuration
        session: ShiftSession
        controller: root.controller
    }

    compactRepresentation: MouseArea {
        id: compact

        // Even, so the ring's centre lands on a pixel boundary and both sides are as sharp.
        readonly property real size: Math.floor(Math.min(width, height) / 2) * 2

        clip: true
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        // Middle click switches to the other position without opening the popup: the desk
        // moves, or without one the switch is recorded.
        onClicked: mouse => {
            if (mouse.button === Qt.MiddleButton) {
                // With a switch waiting for its Done, a second middle click is the Done.
                if (root.pendingPosition)
                    root.controller.confirmPending();
                else if (!root.desk.moving)
                    root.controller.goTo(Cycle.opposite(root.cycle.position));
                return;
            }
            root.expanded = !root.expanded;
        }

        ProgressCircle {
            anchors.centerIn: parent
            size: compact.size
            // Whole pixels, so the ring stays sharp at panel sizes (~22px gives 2px).
            lineWidth: Math.max(2, Math.round(size / 10))
            arcBegin: 0
            arcEnd: 360 * Cycle.progress(root.cycle, root.cfg)
            showBackground: true
            colorCircle: root.panelRingColor
            colorBackground: root.themeTrackColor
            // The tool reports nothing until the desk stops, so the ring says "moving"
            // rather than how far.
            indeterminate: root.desk.moving
            visible: !root.idle
        }

        Kirigami.Icon {
            anchors.centerIn: parent
            // Leaves a gap inside the ring, so the figure does not touch the arc. Even, like
            // the ring, so centring lands on whole pixels instead of blurring by half of one.
            width: Math.round(compact.size * 0.3) * 2
            height: width
            // A switch due swaps the figure for the way to go, at full size: a corner badge on
            // a 22px icon was a few pixels of arrow, and covered half the figure besides.
            source: root.showNextArrow ? root.nextArrowIcon : root.postureIcon
            rotation: root.showNextArrow && root.cycle.position === "stand" ? 180 : 0
            isMask: true
            color: root.themeTextColor
            opacity: root.idle ? 0.5 : 1
            active: compact.containsMouse
        }

        // The desk is out of reach: Sit and Stand only record, and switches wait for a Done.
        // Breeze's unplugged plug, the one disconnect icon that still reads this small (the
        // Bluetooth ones are drawn faded on purpose), in the ring's bottom corner. It overlaps
        // the figure, so a 1px outline in the background colour cuts it out: a drop shadow
        // at this size was a smudge that did not separate the two.
        Item {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: (compact.width - compact.size) / 2
            anchors.bottomMargin: (compact.height - compact.size) / 2
            width: Math.max(10, Math.round(compact.size * 0.3) * 2)
            height: width
            visible: root.deskOffline

            Repeater {
                model: [[-1, -1], [0, -1], [1, -1], [-1, 0], [1, 0], [-1, 1], [0, 1], [1, 1]]

                Kirigami.Icon {
                    required property var modelData

                    x: modelData[0]
                    y: modelData[1]
                    width: parent.width
                    height: parent.height
                    source: "network-disconnect-symbolic"
                    isMask: true
                    color: root.themeBackgroundColor
                }
            }

            Kirigami.Icon {
                anchors.fill: parent
                source: "network-disconnect-symbolic"
            }
        }
    }

    fullRepresentation: Item {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 16
        Layout.preferredWidth: Kirigami.Units.gridUnit * 18
        // As tall as the content. Given more - a resized popup, a tiling window manager
        // around plasmawindowed - the rows stay together at the top instead of spreading.
        Layout.minimumHeight: content.implicitHeight + 2 * content.anchors.margins
        Layout.preferredHeight: content.implicitHeight + 2 * content.anchors.margins
        // Also the most: Plasma reopens a popup at the size it last had, and one saved while
        // the rows were spread out would come back with empty space below them.
        Layout.maximumHeight: content.implicitHeight + 2 * content.anchors.margins

        ColumnLayout {
            id: content

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            // Room for the buttons' focus rings, which the popup edge would otherwise clip.
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.largeSpacing

            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.largeSpacing

                ProgressCircle {
                    size: Kirigami.Units.gridUnit * 4
                    lineWidth: Kirigami.Units.smallSpacing * 1.5
                    arcBegin: 0
                    arcEnd: 360 * Cycle.progress(root.cycle, root.cfg)
                    showBackground: true
                    colorCircle: root.ringColor
                    colorBackground: root.themeTrackColor
                    indeterminate: root.desk.moving

                    Kirigami.Icon {
                        anchors.centerIn: parent
                        width: parent.width * 0.5
                        height: width
                        source: root.postureIcon
                        isMask: true
                        color: root.themeTextColor
                        opacity: root.idle ? 0.5 : 1
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing

                    Kirigami.Heading {
                        Layout.fillWidth: true
                        level: 3
                        text: root.statusText()
                        wrapMode: Text.Wrap
                    }

                    PlasmaComponents.Label {
                        Layout.fillWidth: true
                        text: root.countdownText()
                        color: root.themeDimColor
                        wrapMode: Text.Wrap
                    }
                }
            }

            Kirigami.InlineMessage {
                Layout.fillWidth: true
                visible: root.pendingPosition !== ""
                type: Kirigami.MessageType.Information
                text: root.pendingPosition === "stand"
                    ? i18n("The desk is not reachable. Raise it with its own buttons, then confirm.")
                    : i18n("The desk is not reachable. Lower it with its own buttons, then confirm.")
                actions: [
                    Kirigami.Action {
                        text: i18n("Done")
                        icon.name: "dialog-ok"
                        onTriggered: root.controller.confirmPending()
                    },
                    Kirigami.Action {
                        text: i18n("Cancel")
                        icon.name: "dialog-cancel"
                        onTriggered: root.controller.cancelPending()
                    }
                ]
            }

            RowLayout {
                Layout.fillWidth: true

                // Offline, these say where the user is rather than ask the desk to go there,
                // so a click on one is its own confirmation.
                PlasmaComponents.Button {
                    Layout.fillWidth: true
                    icon.source: Qt.resolvedUrl("../icons/person-sit.svg")
                    icon.color: root.themeTextColor
                    text: root.deskOffline ? i18n("I'm sitting") : i18n("Sit")
                    highlighted: root.cycle.position === "sit"
                    enabled: !root.desk.moving
                    onClicked: root.deskOffline ? root.controller.setPosition("sit") : root.controller.goTo("sit")
                }

                PlasmaComponents.Button {
                    Layout.fillWidth: true
                    icon.source: Qt.resolvedUrl("../icons/person-stand.svg")
                    icon.color: root.themeTextColor
                    text: root.deskOffline ? i18n("I'm standing") : i18n("Stand")
                    highlighted: root.cycle.position === "stand"
                    enabled: !root.desk.moving
                    onClicked: root.deskOffline ? root.controller.setPosition("stand") : root.controller.goTo("stand")
                }
            }

            RowLayout {
                Layout.fillWidth: true

                PlasmaComponents.Button {
                    Layout.fillWidth: true
                    visible: root.switchDue
                    icon.name: "chronometer-pause"
                    text: i18n("Snooze %1 min", root.controller.setting("snooze_minutes", 10))
                    onClicked: root.controller.snooze()
                }

                PlasmaComponents.Button {
                    Layout.fillWidth: true
                    visible: root.status === "paused"
                    icon.name: "media-playback-start"
                    text: i18n("Resume")
                    onClicked: root.controller.resume()
                }

                PlasmaComponents.Button {
                    id: pauseButton

                    Layout.fillWidth: true
                    visible: root.status !== "paused"
                    icon.name: "media-playback-pause"
                    text: i18n("Pause…")
                    onClicked: pauseMenu.open()

                    PlasmaComponents.Menu {
                        id: pauseMenu

                        y: pauseButton.height

                        PlasmaComponents.MenuItem {
                            text: i18n("For 30 minutes")
                            onTriggered: root.controller.pause(30)
                        }

                        PlasmaComponents.MenuItem {
                            text: i18n("For 1 hour")
                            onTriggered: root.controller.pause(60)
                        }

                        PlasmaComponents.MenuItem {
                            text: i18n("For 2 hours")
                            onTriggered: root.controller.pause(120)
                        }

                        PlasmaComponents.MenuItem {
                            text: i18n("Until I resume")
                            onTriggered: root.controller.pause(0)
                        }
                    }
                }
            }

            Kirigami.Heading {
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing
                level: 5
                text: i18n("Today")
                color: root.themeDimColor
            }

            PlasmaComponents.Label {
                Layout.fillWidth: true
                text: root.todayText()
                wrapMode: Text.Wrap
            }

            PlasmaComponents.ProgressBar {
                Layout.fillWidth: true
                visible: root.goalMinutes > 0
                from: 0
                to: root.goalMinutes
                value: Math.min(root.todayMinutes, root.goalMinutes)
            }

            PlasmaComponents.Label {
                Layout.fillWidth: true
                visible: root.goalMinutes > 0
                text: i18np("Goal met %1 day in a row", "Goal met %1 days in a row", root.streakDays)
                color: root.themeDimColor
            }

            WeekChart {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                Layout.topMargin: Kirigami.Units.smallSpacing
                days: root.weekDays
                todayMinutes: root.todayMinutes
                goalMinutes: root.goalMinutes
                barColor: root.themeAccentColor
                trackColor: root.themeTrackColor
                lineColor: root.themeDimColor
                labelColor: root.themeDimColor
            }

            Kirigami.Heading {
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing
                visible: root.deskEnabled
                level: 5
                text: i18n("Desk")
                color: root.themeDimColor
            }

            RowLayout {
                Layout.fillWidth: true
                visible: root.deskEnabled

                PlasmaComponents.Label {
                    Layout.fillWidth: true
                    text: !root.desk.moving && !root.desk.reachable ? i18n("Desk not reachable. Switches wait for you to confirm them.")
                        : !root.desk.moving ? root.heightText()
                        : root.desk.attempt > 1 ? i18n("Desk stopped short, trying again (%1 of %2)…", root.desk.attempt, root.desk.maxAttempts)
                        : isNaN(root.desk.startCm) ? i18n("Desk moving…")
                        : i18n("Moving %1 → %2 cm…", Math.round(root.desk.startCm), Math.round(root.desk.targetCm))
                    wrapMode: Text.Wrap
                }

                PlasmaComponents.Button {
                    visible: !root.desk.reachable && !root.desk.moving
                    enabled: !root.desk.reading
                    icon.name: "view-refresh"
                    text: i18n("Try again")
                    onClicked: root.desk.readHeight()
                }

                PlasmaComponents.Button {
                    visible: root.desk.moving && root.desk.attempt > 1
                    icon.name: "process-stop"
                    text: i18n("Stop retrying")
                    onClicked: root.desk.cancel()
                }
            }
        }
    }
}
