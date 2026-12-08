.pragma library

// The Plasma config dialog still uses main.xml and its cfg_ aliases. Only these
// preferences cross the bridge; Plasma's per-widget settings (e.g. shortcuts)
// and the old, per-widget timer/history checkpoint must not be copied.
var keys = [
    "sit_minutes", "stand_minutes", "daily_goal_minutes", "snooze_minutes",
    "notification_enabled", "sfx_enabled", "sfx_filepath", "sound_volume",
    "desk_enabled", "desk_sit_cmd", "desk_stand_cmd", "desk_height_cmd",
    "desk_save_cmd", "sit_height_cm", "stand_height_cm", "desk_poll_seconds",
    "auto_move_enabled", "away_on_lock_enabled", "work_hours_enabled",
    "work_start_minutes", "work_end_minutes", "work_weekdays_only"
];

function read(configuration) {
    var result = {};
    if (!configuration)
        return result;
    for (var key of keys)
        result[key] = configuration[key];
    return result;
}

function changes(before, after) {
    var result = {};
    for (var key of keys) {
        if (before[key] !== after[key])
            result[key] = after[key];
    }
    return result;
}

function merge(base, patch) {
    var result = {};
    for (var key of keys)
        result[key] = Object.prototype.hasOwnProperty.call(patch, key) ? patch[key] : base[key];
    return result;
}
