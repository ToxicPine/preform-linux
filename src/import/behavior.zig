//! Desktop import decisions shared by normal, headless, scan and reload flows.
pub const RepairDecision = enum { prompt, repair, skip };
pub const DiagnosticDecision = enum { prompt, abort, ignore };

pub const ImportBehavior = struct {
    scan: bool = false,
    headless: bool = false,
    grouping: bool = false,
    reload: bool = false,
    silent_reload: bool = false,
    force_split: bool = false,

    pub fn skipSizePrompts(self: ImportBehavior) bool {
        return self.reload or self.headless;
    }

    pub fn repairDecision(self: ImportBehavior) RepairDecision {
        if (self.reload) return .prompt;
        if (self.headless) return .repair;
        return if (self.scan) .skip else .prompt;
    }

    pub fn diagnosticDecision(self: ImportBehavior) DiagnosticDecision {
        if (self.reload) return if (self.silent_reload) .ignore else .prompt;
        if (self.headless) return .abort;
        return if (self.scan) .ignore else .prompt;
    }

    pub fn needsMetadata(self: ImportBehavior, source_needs_metadata: bool) bool {
        return source_needs_metadata and self.diagnosticDecision() != .ignore;
    }
};
