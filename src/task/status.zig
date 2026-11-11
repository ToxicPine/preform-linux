//! PreForm::Task::I_Task::ReturnStatus, as delivered by a handle's returning signal.
//! TaskHandle releases its task before emitting; receivers retain the argument.
pub const ReturnStatus = enum(c_int) {
    succeeded = 0,
    failed = 1,
    canceled = 2,
    unfinished = 3,
    initial = 4,
    _,

    /// Succeeded, Failed or Canceled; a pending task is Unfinished or Initial.
    pub fn isTerminal(self: ReturnStatus) bool {
        return switch (self) {
            .succeeded, .failed, .canceled => true,
            else => false,
        };
    }
};
