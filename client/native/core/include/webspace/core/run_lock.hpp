#pragma once

#include <filesystem>

// An exclusive lock on a file that the OS lets go of when the process ends,
// however it ends: a clean exit, a crash or a kill (v0.3.1 M19.25). The
// crash reporter keeps one on its run marker, so a marker whose lock can be
// taken belongs to a run that is gone, and one whose lock is held belongs to
// another app instance that is still running.
//
// POSIX (Linux, Android, macOS, iOS): flock() on an open descriptor. Locks
// belong to the open file, so two RunLocks in one process also exclude each
// other. Windows: LockFileEx on a handle, released by the OS when the
// process ends.
namespace webspace::core {

class RunLock {
public:
    RunLock() = default;
    ~RunLock();
    RunLock(const RunLock&) = delete;
    RunLock& operator=(const RunLock&) = delete;
    RunLock(RunLock&& other) noexcept;
    RunLock& operator=(RunLock&& other) noexcept;

    // Opens `path` (creating it) and takes the lock without waiting. False
    // when someone else holds it or the file can't be opened. A lock this
    // object already holds is let go first.
    bool acquire(const std::filesystem::path& path);

    // Lets go of the lock and closes the file (the file stays).
    void release();

    bool held() const;

private:
#ifdef _WIN32
    void* handle_ = nullptr;
#else
    int fd_ = -1;
#endif
};

// True when another RunLock (in any process) holds the lock on `path` now.
// A missing file is not busy.
bool run_lock_busy(const std::filesystem::path& path);

}  // namespace webspace::core
