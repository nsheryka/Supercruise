import AppKit
@main struct MonitorTests {
    static func main() {
        for percent in 0...100 {
            let unplugged = Battery(percent: percent, onBattery: true)
            let plugged = Battery(percent: percent, onBattery: false)
            for level in [ProcessInfo.ThermalState.nominal, .fair, .serious, .critical] {
                let hot = level == .serious || level == .critical
                precondition(StopReason.safety(battery: unplugged, thermal: level) == (hot ? .heat : percent <= 15 ? .lowBattery : nil))
                precondition(StopReason.safety(battery: plugged, thermal: level) == (hot ? .heat : nil))
            }
        }
        precondition(StopReason.safety(battery: nil, thermal: .fair) == .batteryMissing)
        print("PASS battery percentage, power source, thermal states and lost readings")

        var lid = LidMonitor()
        func sample(_ closed: Bool, _ display: DisplayState, _ second: Double, _ expected: LidMonitor.Action) {
            let action = lid.sample(closed: closed, display: display, time: second)
            precondition(action == expected,"At \(second) expected \(expected), got \(action)")
        }
        sample(false,.awake,0,.none)
        sample(true,.awake,1,.sleepDisplay)
        sample(true,.awake,2,.none)
        sample(true,.asleep,3,.none)
        sample(true,.asleep,5,.none)
        sample(false,.awake,6,.none)
        precondition(lid.summary.contains("observed"))
        sample(true,.external,7,.none)
        sample(true,.external,9,.none)
        sample(true,.awake,10,.sleepDisplay)
        lid.observedSleep()
        lid.observedWake()
        sample(true,.awake,11,.none)
        sample(true,.awake,14,.sleepDisplay)
        sample(false,.awake,15,.none)
        sample(true,.asleep,16,.none)
        sample(false,.awake,17,.none)
        print("PASS close, status on reopen, external screen, wake while closed, repeat closures")
        sample(true,.unknown,18,.none)
        for n in 0...2 { sample(true,.awake,Double(20+n*4),.sleepDisplay) }
        sample(true,.awake,40,.none)
        precondition(lid.summary.contains("unconfirmed"))
        sample(false,.awake,41,.none)
        for n in 0...2 {
            sample(true,.awake,Double(42+n*4),.sleepDisplay)
            lid.requestFailed()
        }
        sample(true,.awake,51,.stop)
        sample(false,.awake,52,.none)
        sample(true,.noOnlineDisplays,53,.sleepDisplay)
        sample(true,.asleep,54,.none)
        sample(true,.noOnlineDisplays,55,.none)
        print("PASS empty display list during lid closure")
        print("PASS bounded retries, unconfirmed state and repeated failures")
    }
}
