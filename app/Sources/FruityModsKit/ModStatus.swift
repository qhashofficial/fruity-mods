// The state the app shows for each installed mod.
import Foundation

/// What the app shows for one installed mod: the gate on disk, and while a modded FL runs, what that FL did.
public struct ModStatus: Equatable, Identifiable {
    /// on: it loads (or loaded), off: turned off, needsRestart: changed while FL runs, refused: the gate says no,
    /// failed: the running FL tried and it failed.
    public enum State: String { case on, off, needsRestart = "needs_restart", refused, failed }
    public let manifest: Manifest
    public let enabled: Bool
    public let state: State
    /// The gate's or FL's reason; empty when there is none.
    public let reason: String
    public var id: String { manifest.id }

    /// Each installed mod's status, checked against what `running` did when a modded FL runs.
    public static func of(_ installed: [InstalledMod], running: RunState?) -> [ModStatus] {
        installed.map { mod in
            let gate = mod.refusal
            func status(_ s: State, _ reason: String = "") -> ModStatus { ModStatus(manifest: mod.manifest, enabled: mod.enabled, state: s, reason: reason) }
            guard let running else {
                if gate == nil { return status(.on) }
                return gate == "turned off" ? status(.off, "turned off") : status(.refused, gate!)
            }
            let live = running.mods.first { $0.id == mod.manifest.id }
            switch (live?.state, gate) {
            case ("loaded", nil): return status(.on)
            case ("loaded", _): return status(.needsRestart, "FL Studio turns it off at its next start")
            case (_, nil): return status(live?.state == "failed" ? .failed : .needsRestart,
                                         live?.state == "failed" ? live!.reason : "FL Studio loads it at its next start")
            case (_, "turned off"): return status(.off, "turned off")
            default: return status(.refused, gate!)
            }
        }
    }
}
