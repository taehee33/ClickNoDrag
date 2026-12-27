import Foundation
import Security

/// '로그인 시 실행'이 꺼져 있어도 launchd 등록은 유지한다.
/// (등록을 해제하면 실행 중인 앱까지 꺼지고, 비정상 종료 때 다시 켜지지도 않는다.)
/// 대신 로그인 때문에 켜진 것이면 바로 끝낸다.
enum LoginLaunch {
    private static let manualKey = "manualStart", sessionKey = "lastSession"

    /// 직접 연 것임을 표시. launchd에 실행을 넘기기 전에 부른다.
    static func markManual(_ d: UserDefaults, now: Date = Date()) { d.set(now.timeIntervalSince1970, forKey: manualKey) }

    /// 이번 실행을 계속할지. 같은 로그인 세션에서 이미 켜졌던 적이 있으면 비정상 종료 뒤 재실행으로 본다.
    static func shouldRun(_ d: UserDefaults, launchAtLogin: Bool, session: String = currentSession(), now: Date = Date()) -> Bool {
        let manual = abs(now.timeIntervalSince1970 - d.double(forKey: manualKey)) < 30
        let restarted = d.string(forKey: sessionKey) == session
        d.removeObject(forKey: manualKey)
        guard launchAtLogin || manual || restarted else { return false }
        d.set(session, forKey: sessionKey)
        return true
    }

    /// 종료 메뉴 이름. 시스템 설정의 로그인 항목에서 꺼 두면 설정이 켜져 있어도 로그인 때 켜지지 않는다.
    static func quitTitle(launchAtLogin: Bool, registered: Bool) -> String {
        launchAtLogin && registered ? "종료 (다음 로그인 때 다시 켜짐)" : "종료"
    }

    /// 재시동과 로그인마다 달라지는 값
    static func currentSession() -> String {
        var size = 0
        sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0)
        var id = SecuritySessionId(), attributes = SessionAttributeBits()
        SessionGetInfo(callerSecuritySession, &id, &attributes)
        return "\(String(cString: buffer))-\(id)"
    }
}
