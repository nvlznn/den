import Foundation

struct SystemTimerPresence: TimerPresence {
    func show(_ session: ActiveSession, tagName: String?, displayCharacterID: String?) {
        LiveActivityController.start(for: session, tagName: tagName, displayCharacterID: displayCharacterID)
    }

    func update(_ session: ActiveSession, tagName: String?) {
        LiveActivityController.update(for: session, tagName: tagName)
    }

    func hide() {
        LiveActivityController.end()
    }

    func syncAlerts(_ session: ActiveSession?) {
        CountdownAlerts.sync(session)
    }

    func turnOffAlarmModeIfRevoked() -> Bool {
        guard UserDefaults.standard.bool(forKey: DenAlarm.modeKey), !DenAlarm.isAuthorized else { return false }
        UserDefaults.standard.set(false, forKey: DenAlarm.modeKey)
        return true
    }
}
