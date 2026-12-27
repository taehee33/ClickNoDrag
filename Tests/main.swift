import Foundation
import CoreGraphics
func check(_ ok: Bool, _ name: String) { print(ok ? "ok   \(name)" : "FAIL \(name)"); if !ok { failed = true } }
var failed = false
let o = CGPoint(x: 100, y: 100)
func at(_ dx: Double) -> CGPoint { CGPoint(x: 100 + dx, y: 100) }
var f = ClickFilter()

f.down(button: 0, at: o, time: 0, threshold: 3)
check(f.up(button: 0, at: o, time: 0.1)?.kind == .click, "움직임 없는 클릭은 그대로")
f.down(button: 0, at: o, time: 0, threshold: 3)
check(f.shouldDropDrag(button: 0, at: at(1.5)), "1.5px 드래그는 버림")
let fixed = f.up(button: 0, at: at(1.5), time: 0.1)
check(fixed?.kind == .corrected && fixed?.start == o && fixed?.distance == 1.5, "누른 위치에서 뗀 클릭으로 보정")
f.down(button: 0, at: o, time: 0, threshold: 3)
check(f.shouldDropDrag(button: 0, at: at(2)), "드래그 시작 2px는 버림")
check(!f.shouldDropDrag(button: 0, at: at(40)), "40px는 통과")
check(!f.shouldDropDrag(button: 0, at: at(1)), "되돌아와도 계속 드래그")
check(f.up(button: 0, at: at(1), time: 1)?.kind == .drag, "실제 드래그는 보정 안 함")
f.down(button: 0, at: o, time: 0, threshold: 3)
check(!f.shouldDropDrag(button: 0, at: at(3)), "정확히 3px는 통과")
check(f.up(button: 0, at: at(4.7), time: 0.1)?.kind == .missed, "4.7px 짧은 이동은 놓침으로 집계")
f.down(button: 0, at: o, time: 0, threshold: 0)
check(!f.shouldDropDrag(button: 0, at: at(1)) && f.up(button: 0, at: at(1), time: 0.1) == nil, "꺼짐이면 손대지 않음")
f.down(button: 0, at: o, time: 0, threshold: 3); f.down(button: 3, at: o, time: 0, threshold: 3)
_ = f.shouldDropDrag(button: 3, at: at(50))
check(f.shouldDropDrag(button: 0, at: at(1)), "버튼끼리 섞이지 않음")
f.reset()
check(f.up(button: 0, at: at(1), time: 0.1) == nil, "초기화 뒤 up은 그대로")

// 버튼별 기준
let suite = "clicknodrag-test-\(getpid())"
let ud = UserDefaults(suiteName: suite)!
let st = Settings(defaults: ud)
check(st.thresholds == [3, 3, 0, 0, 0, 3], "기본값: 휠 클릭·뒤로·앞으로는 보정 안 함, 나머지는 3px")
check(st.notLoggedNote?.contains("휠 클릭, 뒤로, 앞으로") == true, "로그에 안 남는 버튼 안내")
var notified = 0; st.onChange = { notified += 1 }
st.thresholds[3] = 8
check(notified == 1 && Settings(defaults: ud).thresholds == [3, 3, 0, 8, 0, 3], "버튼 하나만 바꿔 저장")
check(Settings.slot(0) == 0 && Settings.slot(4) == 4 && Settings.slot(9) == 5, "5번부터는 그 밖의 버튼")

// 로그인 시 실행
let later = Date().addingTimeInterval(3600)
check(!LoginLaunch.shouldRun(ud, launchAtLogin: false, session: "A"), "꺼짐: 로그인 때문에 켜지면 끝냄")
LoginLaunch.markManual(ud)
check(LoginLaunch.shouldRun(ud, launchAtLogin: false, session: "A"), "꺼짐: 직접 열면 실행")
check(LoginLaunch.shouldRun(ud, launchAtLogin: false, session: "A", now: later), "꺼짐: 같은 세션의 재실행은 유지")
check(!LoginLaunch.shouldRun(ud, launchAtLogin: false, session: "B", now: later), "꺼짐: 다음 로그인 때는 끝냄")
check(LoginLaunch.shouldRun(ud, launchAtLogin: true, session: "B", now: later), "켜짐: 로그인 때 실행")
check(LoginLaunch.quitTitle(launchAtLogin: true, registered: true).contains("다시 켜짐"), "종료 메뉴: 로그인 때 켜질 때만 안내")
check(LoginLaunch.quitTitle(launchAtLogin: true, registered: false) == "종료"
      && LoginLaunch.quitTitle(launchAtLogin: false, registered: true) == "종료", "종료 메뉴: 로그인 항목이나 설정이 꺼져 있으면 종료만")
check(LoginLaunch.currentSession() == LoginLaunch.currentSession() && LoginLaunch.currentSession().count > 30, "세션 값이 안정적")
UserDefaults.standard.removePersistentDomain(forName: suite)
f.down(button: 0, at: o, time: 0, threshold: 3); f.down(button: 3, at: o, time: 0, threshold: 8)
check(!f.shouldDropDrag(button: 0, at: at(7)) && f.shouldDropDrag(button: 3, at: at(7)), "7px: 왼쪽(3)은 통과, 뒤로(8)는 보정")

// 업데이트
check(Updater.isNewer("1.10", than: "1.9") && Updater.isNewer("2.0", than: "1.99.9") && !Updater.isNewer("1.7", than: "1.7.0") && !Updater.isNewer("1.6", than: "1.7"), "버전을 숫자로 비교")
let json = Data(#"{"tag_name":"v1.8","html_url":"https://example.com/x","body":null,"draft":false,"prerelease":false}"#.utf8)
let rel = try? Updater.parse(status: 200, data: json)
check(rel?.version == "1.8" && rel?.page == Updater.releasesURL, "릴리스 해석, 다른 주소는 열지 않음")
check((try? Updater.parse(status: 404, data: Data())) == .some(nil), "저장소·릴리스가 없으면 오류가 아니라 없음")
check((try? Updater.parse(status: 500, data: json)) == nil, "서버 오류는 실패로 처리")

// 로그
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clicknodrag-test-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: dir) }
let log = LogStore(directory: dir)
let now = Date()
func ago(_ d: Int) -> Date { Calendar.current.date(byAdding: .day, value: -d, to: now)! }
let hit = ClickFilter.Outcome(kind: .corrected, start: o, distance: 1.5, duration: 0.097)
check(log.measuredBytesPerDay(now: now) == nil && log.days().isEmpty, "빈 로그")
for d in [40, 30, 29, 6, 1, 0] { log.append(button: 0, outcome: hit, date: ago(d)) }
log.append(button: 3, outcome: hit, date: now)
let e = log.entries(day: LogStore.day(now))
check(e.count == 2 && e[0].button == 3 && e[1].kind == .corrected && e[1].distance == 1.5 && e[1].milliseconds == 97, "저장한 로그를 최신순으로 읽음")
let row = log.size(day: LogStore.day(ago(1)))
check(log.measuredBytesPerDay(now: now) == row && log.totalSize == row * 7, "하루 평균은 오늘을 빼고, 전체 용량은 모두 합산")
check(log.expired(keep: 0, now: now).isEmpty, "계속 보관이면 지울 것 없음")
check(log.expired(keep: 30, now: now) == [30, 40].map { LogStore.day(ago($0)) }, "30일 보관이면 오늘 포함 30일을 남김")
try! Data("x".utf8).write(to: dir.appendingPathComponent("메모.csv"))
log.prune(keep: 7, now: now)
check(log.days() == [0, 1, 6].map { LogStore.day(ago($0)) }, "7일 보관 정리")
log.removeAll(); log.append(button: 0, outcome: hit, date: now)
check(log.entries(day: LogStore.day(now)).count == 1, "모두 지운 뒤에도 이어서 기록")
check(FileManager.default.fileExists(atPath: dir.appendingPathComponent("메모.csv").path), "로그가 아닌 파일은 지우지 않음")
if failed { fatalError("테스트 실패") }
