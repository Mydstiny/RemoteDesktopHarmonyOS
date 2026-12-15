//! Catch unwinding Rust failures at native entry points. Callers still own
//! pointer validity and handle lifetime. Each entry supplies its own failure
//! result and, where relevant, clears the metadata that publishes outputs.

use std::panic::{catch_unwind, AssertUnwindSafe};

const PANIC_ERROR: &str = "RDERR|stage=ffi|code=internal_panic|attempt=0|detail=native operation failed";

pub(crate) fn guard<T>(failure: T, call: impl FnOnce() -> T) -> T {
    guard_with(|| failure, call)
}

pub(crate) fn guard_with<T>(failure: impl FnOnce() -> T, call: impl FnOnce() -> T) -> T {
    guard_isolated_with(
        || {
            // A panic payload can contain connection parameters or content.
            let _ = crate::THREAD_LAST_ERROR.try_with(|slot| {
                if let Ok(mut value) = slot.try_borrow_mut() {
                    value.clear();
                    value.push_str(PANIC_ERROR);
                }
            });
            let mut latest = crate::LAST_ERROR
                .lock()
                .unwrap_or_else(|poison| poison.into_inner());
            latest.clear();
            latest.push_str(PANIC_ERROR);
            drop(latest);
            failure()
        },
        call,
    )
}

pub(crate) fn guard_isolated<T>(failure: T, call: impl FnOnce() -> T) -> T {
    guard_isolated_with(|| failure, call)
}

// Channel APIs carry errors in a caller-owned buffer. The generic terminal
// ABI is also used by SSH. Neither may overwrite the RustDesk session error.
pub(crate) fn guard_isolated_with<T>(failure: impl FnOnce() -> T, call: impl FnOnce() -> T) -> T {
    match catch_unwind(AssertUnwindSafe(call)) {
        Ok(value) => value,
        Err(payload) => {
            if let Err(second) = catch_unwind(AssertUnwindSafe(|| drop(payload))) {
                // Even a custom panic payload's destructor cannot unwind through C.
                std::mem::forget(second);
            }
            failure()
        }
    }
}

/// `out` is an optional C scalar or C-layout snapshot of the advertised size.
/// The ABI reports failure separately. Zeroing stops stale metadata from
/// publishing a partially produced output.
pub(crate) unsafe fn clear<T>(out: *mut T) {
    if !out.is_null() {
        out.write_bytes(0, 1);
    }
}

/// C strings need only a NUL at the first byte on failure. A raw byte output
/// remains empty when its reported length is zero.
pub(crate) unsafe fn clear_buffer(buffer: *mut std::os::raw::c_char, capacity: usize) {
    if capacity > 0 {
        clear(buffer);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unwind_returns_the_requested_value_and_only_a_fixed_error() {
        const CANARY: &str = "test-only panic payload";
        extern "C" fn simulated_entry() -> i32 {
            guard(-1, || -> i32 { panic!("{}", CANARY) })
        }
        assert_eq!(simulated_entry(), -1);
        let mut output = [0 as std::os::raw::c_char; 128];
        let length = crate::rustdesk_last_error_for_thread(output.as_mut_ptr(), output.len());
        let text = unsafe { std::ffi::CStr::from_ptr(output.as_ptr()) }
            .to_str()
            .unwrap();
        assert_eq!(length, PANIC_ERROR.len());
        assert_eq!(text, PANIC_ERROR);
    }
}
